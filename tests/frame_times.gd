extends SceneTree
## Rendered microbenchmark. No desktop input, disk capture or image readback
## inside the timed loops. Use --resolution 360x800 --disable-vsync --max-fps 120.
var game
var failure := false
var last_draw := 0
var log_name := ""
const COUNT := 60


func _initialize() -> void:
	RenderingServer.frame_post_draw.connect(_drawn)
	process_frame.connect(_check_drawing)
	_run.call_deferred()


func _drawn() -> void:
	last_draw = Time.get_ticks_msec()


func _check_drawing() -> void:
	if last_draw and Time.get_ticks_msec()-last_draw>2500:
		printerr("No rendered frame in 2500 ms. Drawable ",DisplayServer.window_can_draw())
		_cleanup()
		quit(2)


func _cleanup() -> void:
	if not log_name.is_empty() and FileAccess.file_exists(log_name):
		preload("res://core/progress.gd").erase_profile(log_name)


func _stats(times: Array) -> Dictionary:
	if times.is_empty():
		return {}
	times.sort()
	return {"samples":times.size(),"p50_us":times[times.size()>>1],
		"p95_us":times[ceili(times.size()*.95)-1],"max_us":times[-1]}


func _sample(redraw: bool) -> Dictionary:
	var times := []
	for i in COUNT+5:
		var start := Time.get_ticks_usec()
		if redraw and game.manifest:
			game.manifest.queue_redraw()
		await RenderingServer.frame_post_draw
		if i>=5:
			times.append(Time.get_ticks_usec()-start)
	return _stats(times)


# Both datasets are parsed from memory, alternating order. Disk caching and
# unrelated rendering are excluded. These timings are not cold-start latency.
func _parse_data() -> Array:
	var files := ["res://build/qa/v0.3.0/original-54.json","res://levels/levels.json"]
	var sources := []
	var times := [[],[]]
	var report := []
	for source in files:
		sources.append(FileAccess.get_file_as_string(source))
	for i in 32:
		for j in 2:
			var k := (i+j)%2
			var t := Time.get_ticks_usec()
			var parsed = JSON.parse_string(sources[k])
			var elapsed := Time.get_ticks_usec()-t
			if not parsed is Array or parsed.size()!=54*(k+1):
				failure = true
			if i>=2:
				times[k].append(elapsed)
	for k in 2:
		report.append({"file":files[k],"bytes":sources[k].to_utf8_buffer().size(),"parse":_stats(times[k])})
	return report


func _port_samples() -> Array:
	var results := []
	for i in 108:
		game.progress.completed[str(i+1)] = 35
	game.show_port()
	for n in 10:
		await process_frame
		await RenderingServer.frame_post_draw
		var row := {"completed":n,"idle":await _sample(false)}
		if n<9:
			var t := Time.get_ticks_usec()
			game._buy_repair(n+1)
			row.commit_and_layout_us = Time.get_ticks_usec()-t
			var frames := []
			while Time.get_ticks_usec()-t<570000:
				var start := Time.get_ticks_usec()
				await RenderingServer.frame_post_draw
				frames.append(Time.get_ticks_usec()-start)
			row.repair_frames = _stats(frames)
			if game.progress.bought()!=n+1:
				failure = true
		results.append(row)
	return results


func _run() -> void:
	if DisplayServer.get_name()=="headless":
		quit(2)
		return
	var data := {"version":Engine.get_version_info().string,"os":OS.get_name(),
		"cpu":OS.get_processor_name(),"gpu":RenderingServer.get_video_adapter_name(),
		"renderer":RenderingServer.get_current_rendering_method(),"size":str(root.size),
		"vsync":DisplayServer.window_get_vsync_mode(),"fps_limit":Engine.max_fps,"levels":[]}
	game = load("res://main.tscn").instantiate()
	log_name = "user://frame-times-%s-%s.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
	game.save_path = log_name
	root.add_child(game)
	game._sounds.enabled = false
	data.parse_levels = _parse_data()
	data.conditions = "Windows, 120 fps cap, vsync off, dummy audio. Durations in us. Two warmups + 30 paired in-memory parses, 60 idle frame intervals, first 570 ms after each purchase. First five actions per board."
	data.port = await _port_samples()
	print("Completed harbor samples ",data.port.size())
	for id in [54,55,78,90,102,108]:
		await process_frame
		print("Sampling level ", id)
		game.start_level(id-1)
		await process_frame
		await RenderingServer.frame_post_draw
		var sample := {"id":id}
		sample.idle = await _sample(false)
		if game.manifest:
			sample.orders_redrawn = await _sample(true)
		var times := []
		var moves := []
		for action in game.levels[id-1].solution.slice(0,5):
			if game.screen!="game" or not game.rules.apply(game.state,action).ok:
				failure = true
				break
			var begin := Time.get_ticks_usec()
			game._move(action)
			if not game.busy:
				failure = true
				break
			while game.busy and Time.get_ticks_usec()-begin<5000000:
				var tick := Time.get_ticks_usec()
				await RenderingServer.frame_post_draw
				times.append(Time.get_ticks_usec()-tick)
			if game.busy:
				failure=true
				break
			moves.append({"action":action,"elapsed_us":Time.get_ticks_usec()-begin})
		sample.animation = _stats(times)
		sample.moves = moves
		print("Frames ",id," ",sample.animation)
		data.levels.append(sample)
	_cleanup()
	var folder := "res://build/qa/v0.4.0"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	data.passed = not failure
	var output := FileAccess.open(folder+"/frame-times.json",FileAccess.WRITE)
	output.store_string(JSON.stringify(data,"  "))
	output.close()
	quit(1 if failure else 0)
