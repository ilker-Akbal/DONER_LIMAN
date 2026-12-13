extends RefCounted
## Incremental best-first search. Its first solution need not be optimal.
## Only infeasible remaining destinations or exhaustion of the reachable
## graph proves impossibility. Time slice and search budget are independent.

const Rules = preload("res://core/rules.gd")

var status := "searching"
var solution: Array[String] = []
var explored := 0
var proof := ""
var sealed_platform := -1
var rejected_exits: Array = []
var _rules: Rules
var _limit: int
var _parent := {}
var _frontier := {} # Heuristic score -> stack of pending states
var _best := 0
var _steps := {}
var _transfers := {}
var _targets := {} # Cursor suffix -> symbol -> all remaining goal slots.
var _shared := false
var _matching_cache := {}


func _init(rules: Rules, state: String, max_states := 20000) -> void:
	_rules = rules
	_limit = max_states
	if not rules.validate().is_empty() or not rules.consistent(state):
		status = "unknown"
		proof = "invalid"
		return
	var prior := ""
	for slot in rules.goals:
		_steps[slot] = _distances(slot, false)
		_transfers[slot] = _distances(slot, true)
		for symbol in rules.goals[slot]:
			if prior.contains(symbol):
				_shared = true
		prior += rules.goals[slot]
	if rules.won(state):
		status = "solved"
		proof = "path"
	elif _limit<=0:
		status = "unknown"
		proof = "budget"
	elif transfer_floor(state) < 0:
		status = "impossible"
		proof = "unreachable"
	else:
		sealed_platform = _sealed_platform(state)
		if sealed_platform>=0:
			status = "impossible"
			proof = "full_sink" if rejected_exits.is_empty() else "forced_exit_impossible"
		else:
			_enqueue(state, "", "")


## A full platform with no local head in its cargo set can only make space
## by first sending out one of those cargo. Enumerate every cargo/exit pair,
## even with receivers blocked. A real solution would also give a relaxed
## assignment from the original origins, except for the cargo just evicted:
## all *other* cargo can be traced from their original positions to their
## eventual ships regardless of which ones moved before that mandatory exit.
func _sealed_platform(state: String) -> int:
	for p in _rules.platform_count:
		var cargo := state.substr(4*p,4)
		if cargo.contains("-"):
			continue
		var locked := true
		for slot in range(4*p,4*p+4):
			if _rules.goals.has(slot):
				var head := _rules.current(state,slot)
				if not head.is_empty() and cargo.contains(head):
					locked = false
					break
		if not locked:
			continue
		var impossible := []
		for source in range(4*p,4*p+4):
			var receiver := _rules.bridge_target(source)
			if receiver<0:
				continue
			for origin in range(4*p,4*p+4):
				if transfer_floor(state, origin, receiver>>2)>=0:
					locked = false
					break
				impossible.append([origin,source,receiver])
			if not locked:
				break
		if locked:
			rejected_exits = impossible
			return p
	return -1


## Reverse BFS without blockers. Collapsing four slots into one vertex per
## platform makes rotations free and gives an exact *relaxed* transfer count.
## With individual slots, distances rank search nodes but never prune them.
func _distances(ship: int, collapse: bool) -> Array[int]:
	var distances: Array[int] = []
	distances.resize(_rules.platform_count if collapse else _rules.slot_count)
	distances.fill(-1)
	var goal := ship >> 2 if collapse else ship
	var queue: Array[int] = [goal]
	distances[goal] = 0
	var head := 0
	while head < queue.size():
		var current := queue[head]
		head += 1
		var previous: Array[int] = []
		if collapse:
			for side in 4:
				var source := _rules.bridge_source(current * 4 + side)
				if source >= 0:
					previous.append(source >> 2)
		else:
			previous.append((current & ~3) + (current + 3) % 4)
			var source := _rules.bridge_source(current)
			if source >= 0:
				previous.append(source)
		for vertex in previous:
			if distances[vertex] == -1:
				distances[vertex] = distances[current] + 1
				queue.append(vertex)
	return distances


func _pending(state: String) -> Dictionary:
	var key := state.substr(_rules.slot_count)
	if _targets.has(key):
		return _targets[key]
	var targets := {}
	for slot in _rules.goals:
		# On a legacy board the only possible target of a present symbol is
		# fixed. Its absence from the board already proves that it was served.
		var order: String = _rules.goals[slot] if key.is_empty() else _rules.remaining(state,slot)
		for symbol in order:
			if not targets.has(symbol):
				targets[symbol] = []
			targets[symbol].append(slot)
	_targets[key] = targets
	return targets


## For identical cargo, allow every bijection with the remaining requests.
## Rotations and occupancy are free. Minimum total distance in this relaxed
## problem is a lower bound on real transfers. No perfect matching means that
## even ignoring the order and all blockers leaves at least one missing cargo.
func _matching(ships: Array, platforms: Array, row: int, mask: int, memo: Dictionary) -> int:
	if row == platforms.size():
		return 0
	if memo.has(mask):
		return memo[mask]
	var best := -1
	for i in ships.size():
		if mask & (1 << i):
			continue
		var d: int = _transfers[ships[i]][platforms[row]]
		if d < 0:
			continue
		var suffix := _matching(ships, platforms, row+1, mask | (1 << i), memo)
		if suffix >= 0 and (best < 0 or d+suffix < best):
			best = d+suffix
	memo[mask] = best
	return best


func _group_distance(ships: Array, platforms: Array) -> int:
	if ships.size() != platforms.size():
		return -1
	# Avoid exponential work on out-of-scope large custom boards. Relax
	# destination capacity too, never substituting a guessed cost.
	if ships.size()>8:
		var total := 0
		for p in platforms:
			var nearest := -1
			for target in ships:
				var d: int = _transfers[target][p]
				if d>=0 and (nearest<0 or d<nearest):
					nearest = d
			if nearest<0:
				return -1
			total += nearest
		return total
	var key := str(ships) + str(platforms)
	if not _matching_cache.has(key):
		_matching_cache[key] = _matching(ships, platforms, 0, 0, {})
	return _matching_cache[key]


## Every transfer moves exactly one crate over one directed edge.
## -1 means the relaxed assignment is impossible even without blockers.
func transfer_floor(state: String, relocated_slot := -1, destination := -1) -> int:
	var targets := _pending(state)
	var total := 0
	var groups := {}
	for slot in _rules.slot_count:
		var symbol := state[slot]
		if symbol == "-":
			continue
		# Optional hypothetical move used by the proof tool. No duplication
		# of game rules: distances still ignore blockers and free rotations.
		var platform := destination if slot==relocated_slot else slot >> 2
		var ships: Array = targets[symbol]
		if ships.size()==1:
			var d: int = _transfers[ships[0]][platform]
			if d<0:
				return -1
			total += d
		else:
			if not groups.has(symbol):
				groups[symbol] = []
			groups[symbol].append(platform)
	for symbol in groups:
		var matching := _group_distance(targets[symbol], groups[symbol])
		if matching < 0:
			return -1
		total += matching
	return total


func _enqueue(state: String, parent: String, action: String) -> void:
	if _shared and transfer_floor(state)<0:
		return
	var targets := _pending(state)
	var score := 0
	for slot in _rules.slot_count:
		var symbol := state[slot]
		if symbol != "-":
			var best := -1
			for ship in targets[symbol]:
				var dist: int = _steps[ship][slot]
				if dist<0:
					continue
				# Remaining, not-yet-current requests stay feasible. Only
				# visitation order favors serving active requests first.
				var priority := _dest_priority(ship, symbol, state, dist)
				if best<0 or priority<best:
					best = priority
			if best<0:
				return
			score += best
	_parent[state] = [parent, action]
	if _frontier.is_empty() or score < _best:
		_best = score
	if not _frontier.has(score):
		_frontier[score] = []
	_frontier[score].append(state)


func _dest_priority(ship: int, symbol: String, state: String, distance: int) -> int:
	if _rules.goals[ship].length()==1 or _rules.current(state,ship)==symbol:
		return 2*distance+1
	return distance+4


func _finish(state: String, action: String) -> void:
	solution.append(action)
	while _parent[state][0] != "":
		solution.append(_parent[state][1])
		state = _parent[state][0]
	solution.reverse()
	status = "solved"
	proof = "path"


func step(usec := 1500) -> String:
	var until := Time.get_ticks_usec() + usec
	while status == "searching":
		if explored >= _limit:
			status = "unknown"
			proof = "budget"
			break
		if _frontier.is_empty():
			status = "impossible"
			proof = "exhausted"
			break
		var state: String = _frontier[_best].pop_back()
		if _frontier[_best].is_empty():
			_frontier.erase(_best)
			if not _frontier.is_empty():
				_best = _frontier.keys().min()
		explored += 1
		for action in _rules.actions(state):
			var next: String = _rules.apply(state, action).state
			if _parent.has(next):
				continue
			if _rules.won(next):
				_finish(state, action)
				break
			_enqueue(next, state, action)
		if Time.get_ticks_usec() >= until:
			break
	return status
