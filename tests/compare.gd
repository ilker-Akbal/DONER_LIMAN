extends SceneTree
## Driven by tests/compare.ps1. Same external script and unmodified packed
## game data for both releases. No imports from the current source project.
## All timestamps in this file are engine monotonic microseconds.
const SEQUENCE := ["R1","T9","R3","R5","R0","R0","T23","R4","T10","R4","R2","T1"]
const FRAME_TARGET_US := 20000
var _game
var _profile := ""
var _destination := ""
var _v4 := false
var _probe := false
var _screen := ""
var _draw_count := 0
var _last_end := 0
var _last_pre := 0
var _first_end := 0
var _settled_at := 0
var _done := false
var _errors: Array[String] = []
var _results := {
	"engine":Engine.get_version_info().string, "os":OS.get_name(),
	"clock":"Time.get_ticks_usec", "frame_source":"RenderingServer.frame_post_draw delta. Includes pacing. No physical display presentation or finger latency measured.",
	"cache":"First/repeat process in this batch. No cache clearing. Driver, engine shader and OS caches may preexist or be shared.",
	"startup":{}, "frames":{}, "transitions":[], "actions":[], "repair":{},
	"method":"Normal speed, synthetic viewport presses. Nine restored objects after the final purchase. Percentiles use nearest rank, never an average of percentile estimates.",
	"design_target_p95_us":FRAME_TARGET_US
}


func _initialize() -> void:
	_results.startup.tree_init_us = Time.get_ticks_usec()
	RenderingServer.frame_pre_draw.connect(_pre)
	RenderingServer.frame_post_draw.connect(_drawn)
	process_frame.connect(_watchdog)
	_run.call_deferred()


func _pre() -> void:
	_last_pre = Time.get_ticks_usec()


func _drawn() -> void:
	var now := Time.get_ticks_usec()
	if _screen!="" and _last_end>0:
		var segment: Dictionary = _results.frames[_screen]
		segment.intervals_us.append(now-_last_end)
		if _last_pre>=_last_end:
			segment.pre_to_post_us.append(now-_last_pre)
	if _first_end==0 and _game!=null and _game.is_inside_tree():
		_first_end = now
	_last_end = now
	_draw_count += 1


func _watchdog() -> void:
	if _done:
		return
	var now := Time.get_ticks_usec()
	if (_last_end>0 and now-_last_end>5000000) or now>90000000:
		_errors.append("Render stalled or run timed out")
		_finish()


func _check(ok: bool, label: String) -> bool:
	if not ok:
		_errors.append(label)
		printerr("FAIL ",label)
	return ok


func _stats(items: Array) -> Dictionary:
	if items.is_empty():
		return {}
	var sorted := items.duplicate()
	sorted.sort()
	var result := {"samples":sorted.size(), "max_us":sorted[-1]}
	for p in [50,95,99]:
		result["p%d_us"%p] = sorted[ceili(p*.01*sorted.size())-1]
	return result


func _begin(category: String) -> void:
	if not _results.frames.has(category):
		_results.frames[category] = {"intervals_us":[],"pre_to_post_us":[]}
	_screen = category


func _button(pos: Vector2) -> int:
	var e := InputEventScreenTouch.new()
	e.index = 0
	e.pressed = true
	e.position = pos
	root.push_input(e,true)
	var end := Time.get_ticks_usec()
	e = InputEventScreenTouch.new()
	e.index = 0
	e.pressed = false
	e.position = pos
	root.push_input(e,true)
	return end


func _wait_draws(count: int) -> void:
	for i in count:
		await RenderingServer.frame_post_draw


func _transition(target: String) -> void:
	await process_frame
	var prior: String = _game.screen
	_begin("transitions")
	var t := Time.get_ticks_usec()
	match target:
		"game": _game.start_level(107)
		"menu": _game.show_menu()
		"port": _game.show_port()
	var t1 := Time.get_ticks_usec()
	await RenderingServer.frame_post_draw
	var first := _last_end
	_check(_game.screen==target and _game._page.is_visible_in_tree(),"Open "+target)
	_results.transitions.append({"from":prior,"to":target,"start_us":t,"sync_us":t1-t,
		"first_post_draw_us":first-t})
	await _wait_draws(3 if _probe else 23)
	_screen=""


func _settled() -> void:
	_settled_at=Time.get_ticks_usec()


func _move(action: String) -> void:
	await process_frame
	var id := int(action.substr(1))
	var board = _game.board
	var pos: Vector2 = board.center(id) if action[0]=="R" else board.slot(id)
	pos = board.get_global_transform()*pos
	var expected: Dictionary = _game.rules.apply(_game.state,action)
	var count: int = _game.moves
	_settled_at=0
	_begin("dense_108")
	var sent := Time.get_ticks_usec()
	var returned := _button(pos)
	# Viewport dispatch is synchronous. A successful return is an upper
	# bound on commit latency, not the exact commit timestamp.
	if not _check(expected.ok and _game.busy and _game.state==expected.state and _game.moves==count+1,"Action "+action):
		_screen=""
		return
	await RenderingServer.frame_post_draw
	var first := _last_end
	while _game.busy and Time.get_ticks_usec()-sent<4000000:
		await RenderingServer.frame_post_draw
	_check(not _game.busy and _settled_at>=returned,"Settle "+action)
	_results.actions.append({"action":action,"dispatch_us":sent,"press_return_us":returned-sent,
		"first_post_draw_us":first-sent,"until_settled_us":_settled_at-sent,
		"settled_post_draw_us":_last_end-sent,"deliveries":expected.deliveries,"state":_game.state})
	_screen=""


func _buy() -> void:
	await process_frame
	var repair = _game.find_child("Repair",true,false)
	if not _check(repair!=null and not repair.disabled,"Ninth purchase available"):
		return
	var pos: Vector2=repair.get_global_rect().get_center()
	_begin("repair_9")
	var t := Time.get_ticks_usec()
	_button(pos)
	var t1 := Time.get_ticks_usec()
	await RenderingServer.frame_post_draw
	_results.repair = {"start_us":t,"sync_with_release_us":t1-t,"first_post_draw_us":_last_end-t}
	# Fixed window includes the full 550 ms animation at normal speed.
	await _wait_draws(44)
	_screen=""
	_check(_game.progress.bought()==9 and _game.progress.balance()==0 and _game._port.stage==9,"Fully restored scene")
	_begin("complete_port")
	await _wait_draws(8 if _probe else 120)
	_screen=""


func _segments(marks: Array) -> Dictionary:
	var intervals := {}
	for pair in [["input","state"],["state","animation"],["animation","settled"],
			["ui_start","ui_end"],["save_start","save_end"],["solver_start","solver_end"],
			["service_start","service_end"],["hint_start","hint_end"],["audio_start","audio_end"],["ready_start","ready_end"]]:
		var spans := []
		var pending := []
		for m in marks:
			if m.event==pair[0]:
				pending.append(m.us)
			elif m.event==pair[1] and not pending.is_empty():
				spans.append(int(m.us)-int(pending.pop_back()))
		if not spans.is_empty():
			intervals[pair[0]+"_to_"+pair[1]] = _stats(spans)
	return intervals


func _finish() -> void:
	if _done:
		return
	_done = true
	_screen = ""
	var all_intervals := []
	for key in _results.frames:
		var row: Dictionary = _results.frames[key]
		row.summary = _stats(row.intervals_us)
		row.render_phase = _stats(row.pre_to_post_us)
		all_intervals.append_array(row.intervals_us)
	_results.overall = _stats(all_intervals)
	_results.observed = {}
	for key in ["press_return_us","first_post_draw_us","until_settled_us","settled_post_draw_us"]:
		var times := []
		for action in _results.actions:
			times.append(action[key])
		_results.observed[key] = _stats(times)
	if _v4 and _game!=null:
		if _game._sounds.has_method("stats"):
			_results.audio = _game._sounds.stats()
			_results.audio.volume = _game.progress.volume
			var calls: Dictionary = _results.audio.sounded
			_check(_game.progress.volume>0 and not calls.is_empty() if _results.series=="sound" else calls.is_empty(),"Sound request count")
		_results.events = _game.timing.events.duplicate(true)
		_results.instrumented_slices = _segments(_results.events)
		var spans := {}
		for action in _results.actions:
			for m in _results.events:
				var relative: int = m.us-action.dispatch_us
				if relative>=0 and relative<=action.press_return_us and m.event in ["input","state","animation"]:
					action[m.event+"_us"]=relative
					if not spans.has(m.event):
						spans[m.event]=[]
					spans[m.event].append(relative)
		_results.dispatch_to = {}
		for key in spans:
			_results.dispatch_to[key]=_stats(spans[key])
	_results.errors = _errors
	_results.passed = _errors.is_empty()
	var out := FileAccess.open(_destination,FileAccess.WRITE)
	if not out:
		printerr("No benchmark output")
		quit(2)
		return
	out.store_string(JSON.stringify(_results,"  "))
	out.close()
	print("PERF ",_results.app," ",_results.run," ",_results.passed)
	quit(0 if _errors.is_empty() else 1)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size()!=6 or DisplayServer.get_name()=="headless":
		printerr("Use tests/compare.ps1 with real rendering and an isolated profile.")
		quit(2)
		return
	_profile = args[0].replace("\\","/")
	_destination = args[1].replace("\\","/")
	if not _profile.get_file().begins_with("perf-profile-") or not FileAccess.file_exists(_profile):
		quit(2)
		return
	_results.app = ProjectSettings.get_setting("application/config/version")
	_results.run = args[2].to_int()
	_results.series = args[3]
	_results.launch_in_batch = args[4].to_int()
	_results.pck_sha256 = args[5]
	_results.time_scale = Engine.time_scale
	_results.display = {"cpu":OS.get_processor_name(),"gpu":RenderingServer.get_video_adapter_name(),
		"gl":RenderingServer.get_video_adapter_api_version(),"renderer":RenderingServer.get_current_rendering_method(),
		"window":str(root.size),"fps_limit":Engine.max_fps,"vsync":DisplayServer.window_get_vsync_mode(),
		"audio":AudioServer.get_driver_name()}
	_v4 = _results.app in ["0.4.0","0.5.0"]
	_probe = _results.series=="probe"
	_results.startup.scene_load_start_us = Time.get_ticks_usec()
	_game = load("res://main.tscn").instantiate()
	_game.save_path=_profile
	if _v4:
		_game.timing.enabled=true
	_results.startup.scene_add_start_us = Time.get_ticks_usec()
	root.add_child(_game)
	_results.startup.ready_return_us=Time.get_ticks_usec()
	await RenderingServer.frame_post_draw
	_results.startup.first_menu_post_draw_us = _first_end
	_check(_game.screen=="menu" and _game._page.has_node("Play"),"Initial menu")
	_check(_game.levels.size()==(162 if _results.app=="0.5.0" else 108) and _game.progress.bought()==8 and _game.progress.balance()==18,"Isolated profile")
	_check(_game._sounds.enabled==(_results.series=="sound") and not _game.progress.fast,"Expected sound and speed")
	if _v4:
		_check(_game.progress.language=="tr" and not _game.progress.reduced and not _game.progress.large,"Presentation settings")
	_check(Engine.time_scale==1.0 and Engine.max_fps==60 and root.size==Vector2i(360,800)
		and DisplayServer.window_get_vsync_mode()==DisplayServer.VSYNC_DISABLED
		and RenderingServer.get_current_rendering_method()=="gl_compatibility","Comparable graphics settings")
	if _errors:
		_finish()
		return
	await _wait_draws(3 if _probe else 24)
	await _transition("game")
	_game.board.settled.connect(_settled)
	for action in SEQUENCE.slice(0,2 if _probe else SEQUENCE.size()):
		await _move(action)
		if not _errors.is_empty():
			_finish()
			return
	await _transition("menu")
	await _transition("port")
	await _buy()
	await _transition("menu")
	await _transition("port")
	_check(_game.progress.bought()==9,"Restored port after transitions")
	if _results.app=="0.5.0":
		# Separate from the matched scenarios. Exercise a real off-route
		# search in 162 after the recoverable first transfer T9.
		_game.start_level(161)
		await _wait_draws(5)
		_game._move("T9")
		while _game.busy:
			await RenderingServer.frame_post_draw
		_game.show_hint()
		await _wait_draws(5)
		var start := Time.get_ticks_usec()
		_begin("hint_detour")
		_game._request_hint()
		while _game.hints.status=="searching" and Time.get_ticks_usec()-start<5000000:
			await RenderingServer.frame_post_draw
		await RenderingServer.frame_post_draw
		_screen = ""
		_results.hint = {"elapsed_with_ui_and_save_us":_last_end-start, "steps":_game._steps.duplicate()}
		_check(_game._hint_visible and _game.progress.cards.size()==1,"one verified hint")
	_finish()
