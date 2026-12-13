extends RefCounted
## A paid card is a short, verified prefix, never a speculative solver result.
## State includes ship cursors. Changing the app release does not change this key.
const Rules = preload("res://core/rules.gd")
const Solver = preload("res://core/solver.gd")
const MECHANICS := "r1"
var _solver: Solver
var start := ""
var level_id := 0
var status := "idle"
var steps: Array = []
var _rules: Rules
var _candidate := []

static func key(id: int, state: String) -> String:
	return "%s/%d/%s"%[MECHANICS,id,state]


static func unlocked(progress, id: int, rules: Rules, state: String) -> Array:
	# The steps following a rotation are included in the price. Replay only
	# short saved prefixes in this level, even after a process restart.
	var prefix := key(id,"")
	var exact := prefix+state
	if progress.cards.has(exact):
		return progress.cards[exact].duplicate()
	for record in progress.cards:
		if not record.begins_with(prefix):
			continue
		var cursor: String = record.substr(prefix.length())
		var path: Array = progress.cards[record]
		for j in range(1,path.size()):
			var change := rules.apply(cursor,path[j-1])
			if not change.ok or not change.deliveries.is_empty():
				break
			cursor = change.state
			if cursor==state:
				return path.slice(j)
	return []


func begin(id: int, rules: Rules, state: String, budget:=24000, candidate: Array=[]) -> void:
	cancel()
	_rules = rules
	level_id = id
	start = state
	status = "searching"
	_solver = Solver.new(rules,state,budget)
	_candidate = candidate


func cancel() -> void:
	status = "cancelled"
	_candidate = []
	_solver = null
	steps = []
	start = ""
	level_id = 0


func advance(id: int, state: String, slice_us:=1000) -> String:
	if status!="searching":
		return status
	if id!=level_id or start!=state:
		cancel()
		return status
	# Fast path only when *this full state* appears in an authored witness.
	# Validate its suffix again. A deviation always uses the live solver.
	if _solver.status=="searching" and not _candidate.is_empty():
		var cursor := _rules.initial
		for j in _candidate.size():
			if cursor==start:
				steps = verified_group(_rules,start,_candidate.slice(j))
				break
			var next := _rules.apply(cursor,_candidate[j])
			if not next.ok:
				break
			cursor = next.state
		_candidate = []
		if not steps.is_empty():
			_solver = null
			status = "ready"
		return status
	var outcome := _solver.step(slice_us)
	if outcome=="solved":
		steps = verified_group(_rules,start,_solver.solution)
		status = "ready" if not steps.is_empty() else "unknown"
	elif outcome!="searching":
		status = outcome
	if status!="searching":
		_solver = null
	return status


func commit(progress, id: int, state: String) -> bool:
	if status!="ready" or steps.is_empty() or id!=level_id or start!=state:
		cancel()
		return false
	var saved := unlocked(progress,id,_rules,state)
	if not saved.is_empty():
		steps = saved
		status = "shown"
		return true
	if not progress.store_card(key(id,state),steps):
		status = "failed"
		return false
	status = "shown"
	return true


static func verified_group(rules: Rules, state: String, path: Array) -> Array:
	# Erase cycles by the complete logical state, including order progress.
	var seen := {state:0}
	var stack := [state]
	var actions := []
	var cursor := state
	for step in path:
		var move := rules.apply(cursor,step)
		if not move.ok:
			return []
		cursor = move.state
		if seen.has(cursor):
			var offset: int = seen[cursor]
			while actions.size()>offset:
				actions.pop_back()
				seen.erase(stack.pop_back())
		else:
			actions.append(step)
			seen[cursor] = actions.size()
			stack.append(cursor)
	if not rules.won(cursor):
		return []
	# Before the first transfer/delivery, rotations on distinct platforms
	# commute. Postpone unrelated rotations to avoid making the player do
	# busywork. Revalidate the resulting continuation all the way to a win.
	var rotations := {}
	cursor = state
	for i in actions.size():
		var step: String = actions[i]
		var move := rules.apply(cursor,step)
		var idx := int(step.substr(1))
		if step.begins_with("T") or not move.deliveries.is_empty():
			var required := [idx]
			if step.begins_with("T"):
				required = [idx>>2,rules.bridge_target(idx)>>2]
			var group := []
			var later := []
			for platform in rotations:
				var target := group if required.has(platform) else later
				for n in int(rotations[platform])%4:
					target.append("R%d"%platform)
			group.append(step)
			cursor = state
			var replay := group+later+actions.slice(i+1)
			for j in replay.size():
				var check := rules.apply(cursor,replay[j])
				if not check.ok:
					return []
				if j<group.size()-1 and not check.deliveries.is_empty():
					return []
				if j==group.size()-1 and not step.begins_with("T") and check.deliveries.is_empty():
					return []
				cursor = check.state
			return group if rules.won(cursor) else []
		rotations[idx] = rotations.get(idx,0)+1
		cursor = move.state
	return []
