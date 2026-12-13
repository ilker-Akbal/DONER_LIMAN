extends SceneTree
## Run with --headless --path . --script res://tests/hint_paths.gd
## Analyze cards independently of currency. The endpoint must still admit
## a winning continuation, replayed via the shared state machine.
const Rules = preload("res://core/rules.gd")
const Solver = preload("res://core/solver.gd")
const Hints = preload("res://core/hints.gd")
const DATA := "res://levels/levels.json"
const OUTPUT := "res://build/qa/v0.6.0/hint-paths.json"
const SLICE := 1000
const MID := {24:1, 91:5, 127:7, 149:1, 156:4, 159:2, 161:7, 162:10}
const DETOURS := [133,142,144,162]
var failures := []
var cases := []
var durations: Array[int] = []
var group_sizes := {}
var max_slice_us := 0


func _check(value: bool, reason: String) -> bool:
	if not value:
		failures.append(reason)
		printerr("FAIL "+reason)
	return value


func _apply(r: Rules, s: String, path: Array) -> String:
	for a in path:
		if not _check(not r.won(s) and r.actions(s).has(a),s+" invalid "+a):
			return ""
		var ch := r.apply(s,a)
		if not _check(ch.ok and r.consistent(ch.state),s+" inconsistent "+a):
			return ""
		s = ch.state
	return s


func _case(level: Dictionary, mode: String, prefix: Array) -> void:
	var r := Rules.new(level)
	var id := int(level.id)
	var context := "%d %s"%[id,mode]
	var start := _apply(r,r.initial,prefix)
	if not _check(not start.is_empty() and not r.won(start),context+" sample"):
		return
	var hint := Hints.new()
	var begin := Time.get_ticks_usec()
	hint.begin(id,r,start,24000,level.solution)
	var worst := 0
	var count := 0
	while hint.status=="searching":
		var before := Time.get_ticks_usec()
		hint.advance(id,start,SLICE)
		worst = maxi(worst, Time.get_ticks_usec()-before)
		count += 1
	var elapsed := Time.get_ticks_usec()-begin
	durations.append(elapsed)
	max_slice_us = maxi(max_slice_us,worst)
	if not _check(hint.status=="ready" and hint.steps.size()>0,context+" search "+hint.status):
		return
	var current := start
	var seen := {start:true}
	var card := hint.steps
	for j in card.size():
		var step: String = card[j]
		if not _check(r.actions(current).has(step) and not r.won(current),context+" illegal "+step):
			return
		var ch := r.apply(current,step)
		if not _check(ch.ok and r.consistent(ch.state) and not seen.has(ch.state),context+" invalid/cyclic"):
			return
		var advances: bool = step.begins_with("T") or not ch.deliveries.is_empty()
		_check(advances==(j==card.size()-1),context+" card must stop at first crossing or delivery")
		current = ch.state
		seen[current] = true
	var witness := Solver.new(r,current,24000)
	while witness.step(SLICE)=="searching":
		pass
	if not _check(witness.status=="solved" and r.won(_apply(r,current,witness.solution)),context+" winning suffix"):
		return
	group_sizes[card.size()] = group_sizes.get(card.size(),0)+1
	cases.append({"id":id, "mode":mode, "prefix":prefix, "start":start, "key":Hints.key(id,start),
		"steps":card, "target":current, "continuation":witness.solution, "replayed_to_win":true,
		"generator_us":elapsed, "generator_slices":count, "longest_slice_us":worst})


func _edges(levels: Array) -> void:
	var r := Rules.new(levels[2])
	var loop := ["R0","R0","R0","R0"]
	_check(Hints.verified_group(r,r.initial,loop+["T1","R1"])==["T1"],"cycle before crossing")
	_check(Hints.verified_group(r,r.initial,["T1"]).is_empty(),"reject incomplete plan")
	_check(Hints.verified_group(r,r.initial,["T7","R1"]).is_empty(),"reject illegal plan")
	var split := Rules.new({"platforms":[[0,0],[1,0],[0,1]],"start":"AABC--------",
		"bridges":[[1,7],[2,8]],"goals":[[5,"AB"],[9,"AC"]]})
	var a := _apply(split,split.initial,["T1","R1","R1"])
	var b := _apply(split,split.initial,["R0","T2","R2","R0","R0","R0"])
	_check(a.left(split.slot_count)==b.left(split.slot_count) and a!=b and Hints.key(999,a)!=Hints.key(999,b),"order cursors in keys")
	var hint := Hints.new()
	hint.begin(3,r,r.initial,0)
	_check(hint.advance(3,r.initial,SLICE)=="unknown" and hint.steps.is_empty(),"no budget")
	var trap: Dictionary = levels[109]
	r = Rules.new(trap)
	var state := _apply(r,r.initial,trap.decision.prefix+[trap.decision.bad])
	hint.begin(110,r,state)
	while hint.advance(110,state,SLICE)=="searching":
		pass
	_check(hint.status=="impossible" and hint.steps.is_empty(),"terminal blocked with no order available")
	r = Rules.new(levels[148])
	hint.begin(149,r,r.initial)
	hint.advance(149,r.initial,SLICE)
	var changed := _apply(r,r.initial,["T8"])
	_check(hint.advance(149,changed,SLICE)=="cancelled" and hint.steps.is_empty(),"state changed before answer")


func _initialize() -> void:
	var levels: Array = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	if not _check(levels.size()==162,"expected 162 levels"):
		quit(1)
		return
	_edges(levels)
	for level in levels:
		_case(level,"initial",[])
	for id in MID:
		var level: Dictionary = levels[id-1]
		_case(level,"mid",level.solution.slice(0,MID[id]))
	for id in DETOURS:
		var level: Dictionary = levels[id-1]
		_case(level,"detour",level.decision.prefix+[level.decision.bad])
	var expected := 162 + MID.size() + DETOURS.size()
	_check(cases.size()==expected,"missing evidence")
	durations.sort()
	var report := {"engine":Engine.get_version_info().string,"levels_sha256":FileAccess.get_sha256(DATA),
		"source_sha256":FileAccess.get_sha256("res://core/hints.gd"),"passed":failures.is_empty(),
		"method":"Synchronous headless wall time for begin plus all advances, without frame waits. Winner checks excluded. No UI or player save.",
		"errors":failures, "slice_target_us":SLICE, "longest_slice_us":max_slice_us,
		"generator_p50_us":durations[ceili(durations.size()*.5)-1], "generator_p95_us":durations[ceili(durations.size()*.95)-1],
		"generator_max_us":durations[-1],"cases":cases,"step_counts":group_sizes}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUTPUT.get_base_dir()))
	var file := FileAccess.open(OUTPUT,FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"  "))
	file.close()
	print("Hint paths ",cases.size(),"/",expected,", step counts ",group_sizes,", errors ",failures.size())
	quit(0 if failures.is_empty() else 1)
