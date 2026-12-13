extends RefCounted
## Offline certificates. Every edge is executed by the same Rules as the board.
## A path is only an upper bound. Lower bounds are independent of solver order.
const Rules = preload("res://core/rules.gd")
const Solver = preload("res://core/solver.gd")
const MAX_EXPANDED := 100000


static func transfers(path: Array) -> int:
	var count := 0
	for action in path:
		if action.begins_with("T"):
			count += 1
	return count


static func trace(rules: Rules, initial: String, path: Array) -> Dictionary:
	var state := initial
	var states := [state]
	var deliveries := []
	for action in path:
		if rules.won(state) or not action is String:
			return {}
		var move := rules.apply(state,action)
		if not move.ok:
			return {}
		state = move.state
		states.append(state)
		deliveries.append(move.deliveries)
	return {"actions":path, "states":states, "deliveries":deliveries, "transfers":transfers(path),
		"won":rules.won(state)}


static func search(rules: Rules, state: String) -> Solver:
	var solver := Solver.new(rules,state,MAX_EXPANDED)
	while solver.step(50000)=="searching":
		pass
	return solver


## Independent graph check using Rules.apply. No search heuristic, assignment
## distance, or full-sink shortcut. A terminal orphan is the sole prune: goods
## on a platform with zero exits can only serve remaining orders there.
static func _exhaust(rules: Rules, start: String) -> Dictionary:
	var sinks := []
	for p in rules.platform_count:
		var sink := true
		for k in range(4*p,4*p+4):
			if rules.bridge_target(k)>=0:
				sink = false
		if sink:
			sinks.append(p)
	var seen := {}
	seen[start] = true
	var stack: Array[String] = [start]
	var count := 0
	var edges := 0
	var pruned := 0
	while not stack.is_empty():
		if count>=MAX_EXPANDED:
			return {"result":"unknown", "explored":count}
		var state: String = stack.pop_back()
		if rules.won(state):
			return {"result":"solved", "explored":count}
		count += 1
		if _terminal_orphan(rules,state,sinks):
			pruned += 1
			continue
		for action in rules.actions(state):
			var next: String = rules.apply(state,action).state
			edges += 1
			if not seen.has(next):
				seen[next] = true
				stack.append(next)
	var states := seen.keys()
	states.sort()
	return {"result":"exhausted", "states":count, "edges":edges, "terminal_orphans":pruned,
		"pruning":"none" if pruned==0 else "zero_outgoing_edges_and_symbol_absent_from_all_local_pending_orders",
		"sorted_states_sha256":JSON.stringify(states).sha256_text()}


static func _terminal_orphan(rules: Rules, state: String, sinks: Array) -> bool:
	for p in sinks:
		var pending := ""
		for slot in rules.goals:
			if (slot>>2)==p:
				pending += rules.remaining(state,slot)
		for symbol in state.substr(4*p,4):
			if symbol!="-" and not pending.contains(symbol):
				return true
	return false


## If every berth on a platform is occupied and none of those cargo can meet
## a local CURRENT order, the first change to its cargo set must be an exit.
## Enumerate even infeasible choices of exit, ignoring receiver occupancy.
## For each, charge 1 for that forced edge plus minimum relaxed assignment of
## all the original cargo with ONLY that one origin displaced. Relabeling
## identical cargo in the real solution still gives one such assignment.
## We maximize across blocked platforms, never sum overlapping lower bounds.
static func _eviction(rules: Rules, relaxed: Solver, state: String, floor_cost: int) -> Dictionary:
	var proof := {"method":"assignment", "after_first":floor_cost}
	for platform in rules.platform_count:
		var first := 4*platform
		var crates := state.substr(first,4)
		if crates.contains("-"):
			continue
		var can_accept := false
		for slot in rules.goals:
			if (slot >> 2) == platform:
				var head := rules.current(state,slot)
				if not head.is_empty() and crates.contains(head):
					can_accept = true
					break
		if can_accept:
			continue
		var least := -1
		var cases := []
		for source in range(first,first+4):
			var receiver := rules.bridge_target(source)
			if receiver < 0:
				continue
			for cargo in range(first,first+4):
				var after := relaxed.transfer_floor(state,cargo,receiver>>2)
				cases.append({"moved_origin":cargo,"edge":[source,receiver],"assignment_after_exit":after})
				if after>=0 and (least<0 or after+1<least):
					least = after+1
		if least>proof.after_first:
			proof = {"method":"forced_exit", "platform":platform, "after_first":least, "cases":cases}
	return proof


## Explore all plans with at most cap transfers. A state key includes every
## cursor; only a previously reached equal key with no greater cost dominates.
## Terminating at the budget is explicitly unknown, never a certificate.
static func _bounded(rules: Rules, start: String, cap: int) -> Dictionary:
	var relaxed := Solver.new(rules,start)
	var best := {}
	var stack := [[start,0,[]]]
	var explored := 0
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var state: String = item[0]
		var paid: int = item[1]
		if best.has(state) and best[state]<=paid:
			continue
		best[state] = paid
		if rules.won(state):
			return {"result":"path", "path":item[2], "explored":explored}
		var lower := relaxed.transfer_floor(state)
		if lower<0 or paid+lower>cap:
			continue
		if explored>=MAX_EXPANDED:
			return {"result":"unknown", "explored":explored}
		explored += 1
		for action in rules.actions(state):
			var cost := paid + int(action[0]=="T")
			if cost<=cap:
				var next: String = rules.apply(state,action).state
				if not best.has(next) or best[next]>cost:
					stack.append([next,cost,item[2]+[action]])
	return {"result":"exhausted", "explored":explored, "cap":cap}


static func _permutations(order: String) -> Array:
	if order.length()<2:
		return [order]
	var result := []
	for i in order.length():
		for tail in _permutations(order.erase(i,1)):
			var candidate: String = order[i]+tail
			if not result.has(candidate):
				result.append(candidate)
	return result


static func _alternates(data: Dictionary) -> Array:
	if data.decision.has("alt"):
		return [data.decision.alt]
	var combinations := [[]]
	for goal in data.goals:
		var next := []
		for order in _permutations(goal[1]):
			for base in combinations:
				next.append(base+[order])
		combinations = next
	return combinations


## Change only the order of the REMAINING requests. Require the very same
## pre-decision trace and the very same post-transfer state, including cursors.
## Then replay a winning alternative which removes the proven penalty.
static func _counterfactual(data: Dictionary, rules: Rules, report: Dictionary) -> Dictionary:
	var d: Dictionary = data.decision
	for orders in _alternates(data):
		if not orders is Array or orders.size()!=data.goals.size():
			continue
		var edited := data.duplicate(true)
		var valid := true
		for i in orders.size():
			var old: String = data.goals[i][1]
			var consumed := rules.progress(report.state,int(data.goals[i][0]))
			if not orders[i] is String or not _permutations(old).has(orders[i]) \
					or old.left(consumed)!=orders[i].left(consumed):
				valid = false
				break
			edited.goals[i][1] = orders[i]
		if not valid or edited.goals==data.goals:
			continue
		var alt := Rules.new(edited)
		if not alt.validate().is_empty():
			continue
		var prefix := trace(alt,alt.initial,d.prefix)
		if prefix.is_empty() or prefix.states!=report.prefix.states:
			continue
		var first := alt.apply(report.state,d.bad)
		if not first.ok or first.state!=report.bad.states[1]:
			continue
		var route: Array = d.get("alt_path",[])
		if route.is_empty():
			var solver := search(alt,first.state)
			if solver.status!="solved":
				continue
			route = [d.bad]+solver.solution
		if route[0]!=d.bad:
			continue
		if d.has("extra") and transfers(route)>report.good.transfers:
			var bounded := _bounded(alt,first.state,report.good.transfers-1)
			if bounded.result!="path":
				continue
			route = [d.bad]+bounded.path
		var replay := trace(alt,report.state,route)
		if not replay.is_empty() and replay.won:
			return {"goals":edited.goals, "prefix":prefix, "same_bad_transfer":replay}
	return {}


static func verify(data: Dictionary, rules: Rules) -> Dictionary:
	var d = data.decision
	if not d is Dictionary or not d.get("prefix") is Array or not d.get("good") is String \
			or not d.get("bad") is String:
		return {"error":"Karar kaydı geçersiz."}
	var n: int = d.prefix.size()
	if data.solution.size()<=n or data.solution.slice(0,n)!=d.prefix or data.solution[n]!=d.good:
		return {"error":"Karar çözüm yolunda değil."}
	var prefix := trace(rules,rules.initial,d.prefix)
	if prefix.is_empty():
		return {"error":"Öncül hamleler geçersiz."}
	var state: String = prefix.states[-1]
	var legal := rules.actions(state)
	if d.good==d.bad or not d.good.begins_with("T") or not d.bad.begins_with("T") \
			or not legal.has(d.good) or not legal.has(d.bad):
		return {"error":"İki farklı yasal aktarım yok."}
	var good := trace(rules,state,data.solution.slice(n))
	if good.is_empty() or not good.won:
		return {"error":"İyi kolun çözümü oynatılamadı."}
	var other: String = rules.apply(state,d.bad).state
	var solver := search(rules,other)
	var report := {"id":int(data.id),"goals":data.goals, "slot_count":rules.slot_count,
		"state":state,"prefix":prefix,"good":good,"bad":trace(rules,state,[d.bad]+solver.solution),
		"status":solver.status,"expanded":solver.explored,"order_causal":false}
	if not d.has("extra"):
		if solver.status!="impossible":
			return {"error":"Çıkmaz kanıtlanamadı: "+solver.status}
		report.proof = {"method":solver.proof}
		if solver.sealed_platform>=0:
			report.proof.platform = solver.sealed_platform
			report.proof.impossible_origin_source_receiver = solver.rejected_exits
		if d.get("order",false):
			var exhaustive := _exhaust(rules,other)
			if exhaustive.result!="exhausted":
				return {"error":"Sıralı çıkmazın tam araması: "+exhaustive.result}
			report.proof.independent_graph = exhaustive
	else:
		if solver.status!="solved" or report.bad.is_empty() or not report.bad.won:
			return {"error":"Uzun kol için çözüm yok veya arama belirsiz."}
		if d.extra<2 or int(d.extra)!=d.extra:
			return {"error":"En az iki tam aktarım gerekli."}
		# Good upper bound includes d.good. Add d.bad once to the lower bound.
		var upper: int = good.transfers
		var floor_cost := solver.transfer_floor(other)
		var proof := _eviction(rules,solver,other,floor_cost)
		if 1+proof.after_first-upper<d.extra:
			var bounded := _bounded(rules,other,upper+int(d.extra)-2)
			if bounded.result!="exhausted":
				return {"error":"Eşik altında arama: "+bounded.result}
			proof = {"method":"bounded_exhaustion", "search":bounded,"after_first":bounded.cap+1}
		var lower: int = 1 + proof.after_first
		if lower>report.bad.transfers:
			return {"error":"Alt sınır gerçek yolu aşıyor."}
		report.proof = proof
		report.good_upper = upper
		report.bad_lower = lower
		report.extra_at_least = lower-upper
	if d.get("order",false):
		var alt := _counterfactual(data,rules,report)
		if alt.is_empty():
			return {"error":"Yalnız sıra değişince kötü kolun iyileştiği kanıtlanamadı."}
		report.order_causal = true
		report.counterfactual = alt
	return report
