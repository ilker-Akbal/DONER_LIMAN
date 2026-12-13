extends SceneTree
## Run with a rendering driver and --resolution 360x640 or 360x800.
## Only synthetic events enter the viewport. The actual player's file is never opened.
const Progress = preload("res://core/progress.gd")
const Locale = preload("res://core/locale.gd")
const ROOT := "res://build/qa/v0.6.0"
# Per-repair illustration footprints in ui/port.gd coordinates. The footer,
# currency text, focus effects and unrelated decorations never enter the comparison.
const AREAS := [
	Rect2(56,264,228,35), Rect2(125,238,160,26), Rect2(149,304,122,27),
	Rect2(32,173,119,48), Rect2(32,145,115,45), Rect2(19,97,137,47),
	Rect2(231,163,100,37), Rect2(248,81,66,76), Rect2(240,42,85,37),
	Rect2(158,204,78,34), Rect2(24,194,129,33), Rect2(299,229,48,69)]
const COSTS := [3,6,9,12,12,15,15,18,18,18,18,18]
var game
var folder: String
var failed: Array = []
var evidence: Array = []
var scale_factor: float
var profile: String


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, msg: String) -> void:
	if not ok:
		failed.append(msg)
		printerr("FAIL ",msg)


func _node(key: String):
	return game.find_child(key,true,false)


func _bounds() -> void:
	var buttons := []
	for n in game._page.get_children():
		if not n.visible:
			continue
		var rect: Rect2 = n.get_global_rect()
		_check(root.get_visible_rect().grow(1).encloses(rect),"outside "+n.name)
		if n is BaseButton:
			for other in buttons:
				_check(not rect.intersects(other),"overlap "+n.name)
			buttons.append(rect)
			_check(rect.size.y*scale_factor>=35,"short button "+n.name)
			var width: float = preload("res://ui/art.gd").BLACK.get_string_size(n.caption,HORIZONTAL_ALIGNMENT_LEFT,-1,n.fs).x
			_check(width+(n.fs*1.3 if n.glyph else 0)<n.size.x-5,"caption "+n.name)
		if n is Label and n.name=="RepairName":
			_check(n.get_line_count()<=2 and n.size.y<=58,"title overflow "+n.text)


func _capture(tag: String) -> Image:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	_bounds()
	var image := root.get_texture().get_image()
	_check(image.save_png(folder+"/"+tag+".png")==OK,tag)
	return image


func _tap(pos: Vector2) -> void:
	for down in [true,false]:
		var e := InputEventScreenTouch.new()
		e.index = 0
		e.pressed = down
		e.position = pos
		root.push_input(e,true)


func _press(key: String) -> void:
	var button = _node(key)
	_check(button!=null,key)
	if button:
		_tap(button.get_global_rect().get_center())
	await process_frame
	await process_frame


func _win() -> void:
	var pos: Vector2 = game.board.get_global_transform()*game.board.center(0)
	_tap(pos)
	_tap(pos)
	var until := Time.get_ticks_msec()+3600
	while game.busy and Time.get_ticks_msec()<until:
		await process_frame
	_check(game.screen=="result" and game.moves==1,"rapid win delivered once")
	game._settled()
	await process_frame


func _area(r: Rect2) -> Rect2i:
	var port: Rect2 = game._port.get_global_rect()
	var sx := (port.size.x-10)/360
	var sy := minf(sx*1.1,(port.size.y-10)/350)
	var origin := port.position+Vector2(5,(port.size.y-350*sy)*.5)
	return Rect2i((origin+r.position*Vector2(sx,sy))*scale_factor,r.size*Vector2(sx,sy)*scale_factor)


func _changes(a: Image, b: Image, rect: Rect2i) -> int:
	var diff := 0
	for y in range(rect.position.y,rect.end.y):
		for x in range(rect.position.x,rect.end.x):
			var c := a.get_pixel(x,y)-b.get_pixel(x,y)
			if absf(c.r)+absf(c.g)+absf(c.b)>.18:
				diff += 1
	return diff


func _cosmetic(before: Image, stage: int) -> void:
	# Isolate the illustration from the store UI and actual ownership.
	var coins: int = game.progress.balance()
	var path_before := FileAccess.get_sha256(profile)
	game._port.evening = true
	var sunset := await _capture("evening-illustration-%d"%stage)
	var flag := _area(Rect2(198,104,32,28))
	_check(_changes(before,sunset,flag)>flag.get_area()*.25,"evening pennant %d"%stage)
	for i in stage:
		var rect := _area(AREAS[i])
		_check(_changes(before,sunset,rect)<rect.get_area()*.8,"restored feature still visible %d"%(i+1))
	_check(game._port.stage==stage and game.progress.bought()==stage and game.progress.balance()==coins and
		FileAccess.get_sha256(profile)==path_before,"cosmetic alone never changes save")
	game._port.evening = false


func _run() -> void:
	if DisplayServer.get_name()=="headless":
		quit(2)
		return
	folder = ROOT+"/port-%dx%d" % [root.size.x,root.size.y]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	scale_factor = root.size.x/root.get_visible_rect().size.x
	profile = "user://port-%d-%d.cfg" % [OS.get_process_id(),Time.get_ticks_usec()]
	game = load("res://main.tscn").instantiate()
	game.save_path = profile
	root.add_child(game)
	game.set_language("tr")
	game._sounds.enabled = false
	await _capture("menu")
	await _press("Play")
	await _win()
	await _capture("first")
	_check(game.progress.balance()==1 and _node("Reward").text==Locale.text("REWARD"),"one new part")
	_check(_node("Remaining").text==Locale.text("REMAINING",{"n":2}) and
		_node("Balance").text==Locale.text("BALANCE_ONE",{"n":1}),"first target")
	game._relayout()
	_check(game.progress.balance()==1,"no duplicate on relayout")
	await _press("Undo")
	_check(game.screen=="game" and game.moves==0 and game.progress.balance()==1,"permanent reward after undo")
	await _win()
	await _capture("repeat")
	_check(game.progress.balance()==1 and _node("Reward").text==Locale.text("ALREADY"),"replay no reward")
	await _press("Restart")
	_check(game.screen=="game" and game.moves==0 and game.progress.balance()==1,"free reset")
	await _win()
	await _press("Port")
	await _capture("missing")
	_check(game.screen=="port" and _node("Repair").disabled and _node("Repair").caption==Locale.text("SHORT",{"n":2}),"disabled")
	_check(_node("Deficit").text==Locale.text("TO_EARN",{"n":2}),"required levels")
	await _press("Repair")
	_check(game.progress.bought()==0 and game.progress.balance()==1,"disabled purchase")
	await _press("PortPlay")
	_check(game.screen=="game" and game._index==1,"next uncompleted from port")
	await _press("Back")
	await _press("Back")
	await _press("Port")
	_check(game.screen=="port","port from menu")
	# Isolated fixture for a rapid second tap with ample balance.
	for id in range(2,163):
		game.progress.completed[str(id)] = 20
	_check(game.progress.save(),"save fixture")
	game.show_port()
	var before: Image = await _capture("stage-0")
	await _cosmetic(before,0)
	var balance := 162
	for i in 12:
		var name := Locale.text("REPAIR_%d_NAME"%(i+1))
		_check(_node("RepairName").text==name and _node("Balance").text==Locale.text("COST",{"cost":COSTS[i],"n":balance}),"name, balance, cost %d"%i)
		_check(not _node("Repair").disabled and _node("Deficit").text==Locale.text("READY"),"affordable")
		var rect := _area(AREAS[i])
		await _press("Preview")
		var preview: Image = await _capture("preview-%d"%(i+1))
		_check(game.progress.bought()==i and game.progress.balance()==balance,"preview free")
		await _press("Preview")
		_check(game._port.stage==i,"preview reversible")
		await _press("Repair")
		if i<11:
			await _press("Repair")
		balance -= COSTS[i]
		_check(game.progress.bought()==i+1 and game.progress.balance()==balance,"double tap protection %d"%i)
		await create_timer(.63).timeout
		var after: Image = await _capture("stage-%d"%(i+1))
		var count := _changes(before,after,rect)
		var preview_delta := _changes(preview,after,rect)
		_check(count>rect.get_area()*.07 and preview_delta==0,"area %d, changed %d, preview mismatch %d"%[i+1,count,preview_delta])
		if i==8:
			_check(balance==54 and _node("Repair") and _node("RepairName").text==Locale.text("REPAIR_10_NAME"),
				"Optional upgrades follow the completed main harbor")
			await _cosmetic(after,9)
		if i>=9:
			_check(_changes(before,after,_area(AREAS[8]))==0,"lighthouse remains lit %d"%(i+1))
		evidence.append({"id":i+1,"name":name,"cost":COSTS[i],"balance_after":balance,
			"xywh_px":[rect.position.x,rect.position.y,rect.size.x,rect.size.y],"changed":count,
			"compared":rect.get_area(),"preview_mismatch":preview_delta})
		before = after
	await _cosmetic(before,12)
	_check(_node("Repair")==null and _node("RepairName").text==Locale.text("DONE_PORT"),"final port")
	var reopen := Progress.new(profile)
	_check(reopen.bought()==12 and reopen.balance()==0 and reopen.compasses()==57,"reopened full port")
	game.start_level(0)
	await _win()
	_check(_node("Remaining").text==Locale.text("HARBOR_DONE"),"final reward target")
	await _capture("restored")
	game.queue_free()
	await process_frame
	_check(Progress.erase_profile(profile)==OK,"cleanup")
	var file := FileAccess.open(folder+"/audit.json",FileAccess.WRITE)
	file.store_string(JSON.stringify({"resolution":str(root.size),"repairs":evidence,"errors":failed,"passed":failed.is_empty()},"  "))
	file.close()
	print("Port and result ", root.size,": ",evidence.size()," repairs, ",failed.size()," failures")
	quit(0 if failed.is_empty() else 1)
