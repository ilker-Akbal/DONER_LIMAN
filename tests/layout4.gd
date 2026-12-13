extends SceneTree
## Render separately at 360x640, 360x800 and 600x800. Only the smaller
## large-text case reserves simulated system insets, in window pixels.
const Locale = preload("res://core/locale.gd")
const Progress = preload("res://core/progress.gd")
const Art = preload("res://ui/art.gd")
const Pill = preload("res://ui/pill.gd")
const QA := "res://build/qa/v0.6.0"
var game
var canvas: Rect2
var ratio: float
var destination: String
var scenario: String
var current: String
var errors := []
var frames := []
var shortest_primary := INF
var shortest_button := INF
var closest_targets := INF
var bounds: Rect2
var profile: String
var finals := {}


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, issue: String) -> void:
	if not ok:
		var item := current+" "+issue
		if item not in errors:
			errors.append(item)
			printerr("FAIL ",item)


func _tap(position: Vector2) -> void:
	for down in [true,false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.position = position
		event.pressed = down
		root.push_input(event,true)


func _press(key: String) -> void:
	var b = game.find_child(key,true,false)
	_check(b!=null,"missing button "+key)
	if b:
		_tap(b.get_global_rect().get_center())
	await process_frame
	await process_frame


func _rect(r: Rect2) -> Array:
	return [r.position.x,r.position.y,r.size.x,r.size.y]


func _button(n: Pill, r: Rect2, row: Dictionary) -> void:
	var span := minf(r.size.x,r.size.y)*ratio
	shortest_button = minf(shortest_button,span)
	_check(span>=43,"%s touch %.1f px"%[n.name,span])
	if n.name in ["Back","Settings","Play","Levels","Port","Help","PortPlay","Repair","Preview","Undo","Restart","Next"]:
		shortest_primary = minf(shortest_primary,span)
		_check(span>=47.5,"%s primary touch %.1f px"%[n.name,span])
	if not n.caption.is_empty():
		var size := Art.BLACK.get_string_size(n.caption,HORIZONTAL_ALIGNMENT_LEFT,-1,n.fs)
		var needed: float = size.x+(n.fs*1.48+6 if not n.glyph.is_empty() else 0)
		_check(needed<=r.size.x-6 and size.y<=r.size.y-5,"button caption %s %s"%[n.name,n.caption])
		_check(not n.caption.contains("{") and not n.caption.contains("DL_"),"raw caption "+n.caption)
	row.buttons[n.name] = {"xywh":_rect(r),"font_px":n.fs,"text":n.caption}


func _text(n: Label, rect: Rect2, row: Dictionary) -> Rect2:
	var fs := n.get_theme_font_size("font_size")
	var f := n.get_theme_font("font")
	var count := n.get_line_count()
	_check(count<=n.get_visible_line_count(),"%s cut lines %d/%d"%[n.name,n.get_visible_line_count(),count])
	_check(not n.text.contains("{") and not n.text.contains("DL_"),"raw text "+n.text)
	var height := n.get_theme_constant("line_spacing")*maxi(count-1,0)
	for i in count:
		height += n.get_line_height(i)
	_check(height<=rect.size.y+1.1,"%s text height %d > %.1f"%( [n.name,height,rect.size.y] ))
	if n.autowrap_mode==TextServer.AUTOWRAP_OFF:
		_check(f.get_string_size(n.text,HORIZONTAL_ALIGNMENT_LEFT,-1,fs).x<=rect.size.x+1,"text width "+n.name)
	var run := Rect2()
	for i in n.text.length():
		var glyph := n.get_character_bounds(i)
		if glyph.has_area():
			run = run.merge(glyph) if run.has_area() else glyph
	run.position += rect.position
	if run.has_area():
		_check(rect.grow(1.5).encloses(run),"glyph bounds %s %s in %s"%[n.name,run,rect])
	row.labels[n.name] = {"xywh":_rect(rect),"glyph_box":_rect(run),"lines":count,
		"line_height_px":height,"font_px":fs,"text":n.text}
	# Godot reports full line boxes, including blank ascent and descent.
	# Record the unmodified boxes above and test overlapping text cores.
	return run.grow_individual(0,-fs*.18,0,-fs*.15) if run.has_area() else rect


func _board(row: Dictionary) -> void:
	var b = game.board
	var targets := {}
	var local := Rect2(Vector2.ZERO,b.size)
	for i in game.rules.platform_count:
		targets["R%d"%i] = b.center(i)
		for side in 4:
			var slot: int = i*4+side
			targets["T%d"%slot] = b.slot(slot)
	for key in targets:
		var p: Vector2 = targets[key]
		for other in targets:
			if key!=other:
				closest_targets = minf(closest_targets,p.distance_to(targets[other])*ratio)
		_check(b.hit_at(p)==key,"board target "+key)
		for k in 8:
			var probe := p+Vector2.RIGHT.rotated(k*PI/4)*10/ratio
			_check(local.has_point(probe) and b.hit_at(probe)==key,"tap margin "+key)
	for slot in game.rules.goals:
		var extent := Vector2(.18,.125) if slot%2==0 else Vector2(.125,.18)
		extent *= b.unit
		var hull := Rect2(b.ship(slot)-extent,extent*2)
		if game.manifest:
			var radius: Vector2 = Vector2.ONE*b.number_radius()
			hull = hull.merge(Rect2(b.ship_number(slot)-radius,radius*2))
		_check(local.grow(1).encloses(hull),"ship outside board %d"%slot)
	if game.manifest:
		var m = game.manifest
		row.orders = []
		for i in m.slots.size():
			var card: Rect2 = m.card(i)
			var one: bool = m.slots.size()==1
			var fs := (21 if one else 18) if m.big else (17 if one else 14)
			var width := card.size.x*.44 if one else card.size.x-10
			var msg: String = m.caption(i)
			while Art.BOLD.get_string_size(msg,HORIZONTAL_ALIGNMENT_LEFT,-1,fs).x>width and fs>11:
				fs -= 1
			var s := Art.BOLD.get_string_size(msg,HORIZONTAL_ALIGNMENT_LEFT,-1,fs)
			var box := Rect2(m.label_position(i)-s*.5,s)
			_check(card.grow(1).encloses(box),"order label "+msg)
			var icons := []
			for j in game.rules.goals[m.slots[i]].length():
				var radius: Vector2 = Vector2.ONE*(m.radius(i)+3)
				var icon := Rect2(m.point(i,j)-radius,radius*2)
				_check(card.grow(1).encloses(icon) and not box.intersects(icon),"order overlap "+msg)
				for other in icons:
					_check(not icon.intersects(other),"order icon overlap "+msg)
				icons.append(icon)
			row.orders.append({"caption":msg,"font_px":fs,"xywh":_rect(box)})


func _layout(tag: String) -> void:
	var row := {"file":current+".png","safe":_rect(bounds),"labels":{},"buttons":{}}
	var regions := {}
	for n in game._page.get_children():
		if not n is Control or not n.is_visible_in_tree():
			continue
		var rect: Rect2 = n.get_global_rect()
		if not rect.has_area():
			continue
		_check(bounds.grow(1.5).encloses(rect),"safe area %s %s"%[n.name,rect])
		if n is Pill:
			_button(n,rect,row)
			regions[n.name] = rect
		elif n is Label:
			regions[n.name] = _text(n,rect,row)
		elif n.name in ["Board","Manifest","Seafront"]:
			regions[n.name] = rect
	for a in regions:
		for b in regions:
			if str(a)<str(b):
				var intersection: Rect2 = regions[a].intersection(regions[b])
				_check(minf(intersection.size.x,intersection.size.y)<1.0,"overlap %s %s"%[a,b])
	if game.screen=="game":
		_board(row)
	frames.append(row)


func _capture(tag: String) -> void:
	current = scenario+"-"+tag
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	_layout(tag)
	var image := root.get_texture().get_image()
	_check(image.get_size()==root.size,"resolution")
	_check(image.save_png(destination+"/"+current+".png")==OK,"save image")
	if root.size==Vector2i(360,800):
		var picks := {"tr-normal-menu":"menu","tr-normal-dense":"dense-tr","en-normal-dense":"dense-en",
			"tr-normal-wait":"wait","tr-normal-port-start":"port-start","tr-normal-port-done":"port-done",
			"tr-large-settings":"settings-large","tr-normal-hint":"hint","tr-normal-hint-play":"hint-play",
			"tr-normal-supporter":"supporter","en-large-evening":"evening","tr-normal-main-port":"main-port"}
		if picks.has(current):
			finals[current] = picks[current]


func _longest(suffix: String, font: Font, fs: int) -> int:
	var best := 0.0
	var at := -1
	for id in range(1,163):
		var value := Locale.text("LEVEL_%03d_%s"%[id,suffix])
		var extent := font.get_string_size(value,HORIZONTAL_ALIGNMENT_LEFT,-1,fs).x
		if extent>best:
			at = id-1
			best = extent
	return at


func _inspect(code: String, large: bool) -> void:
	scenario = code+("-large" if large else "-normal")
	current = scenario
	profile = "user://layout4-%d-%d.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
	var p := Progress.new(profile)
	p.language = code
	p.large = large
	p.contrast = large
	p.sound = false
	_check(p.save(),"fixture")
	game = load("res://main.tscn").instantiate()
	game.save_path = profile
	bounds = canvas
	if large and root.size==Vector2i(360,640):
		bounds = canvas.grow_individual(-6/ratio,-27/ratio,-6/ratio,-22/ratio)
		game.safe_rect = bounds
	root.add_child(game)
	_check(Locale.lang==code and game.progress.large==large and game.progress.contrast==large,"profile settings")
	await _capture("menu")
	await _press("Settings")
	_check(game.screen=="settings","settings")
	await _capture("settings")
	await _press("Supporter")
	await _capture("supporter")
	await _press("Back")
	await _press("Privacy")
	await _capture("privacy")
	await _press("Back")
	await _press("Help")
	_check(game.screen=="guide","guide")
	await _capture("guide")
	await _press("Back")
	_check(game.screen=="settings","guide return")
	await _press("Back")
	await _press("Levels")
	await _press("Page9")
	_check(game.screen=="levels" and game._level_page==8,"level picker")
	await _capture("picker")
	game.start_level(_longest("NAME",Art.BLACK,28))
	await _capture("long-title")
	game.start_level(_longest("LESSON",Art.BOLD,20))
	await _capture("long-lesson")
	game.start_level(161)
	await _capture("dense")
	await _press("Hint")
	await _capture("hint")
	await _press("Request")
	var ttl := Time.get_ticks_msec()+9000
	while game.hints.status=="searching" and Time.get_ticks_msec()<ttl:
		await process_frame
	_check(game._hint_visible,"visible paid hint")
	await _capture("hint-play")
	game.progress.grant_supporter("layout".sha256_text())
	game.progress.evening = true
	game._configure()
	await _capture("evening")
	game.progress.evening = false
	game._configure()
	game.start_level(23)
	await process_frame
	_tap(game.board.get_global_transform()*game.board.slot(4))
	await _capture("wait")
	_check(game._lesson.text.contains(Locale.text("SHIP_WAIT")),"early arrival")
	_tap(game.board.get_global_transform()*game.board.slot(6))
	await _capture("wrong")
	_check(game._lesson.text.contains(Locale.text("SHIP_WRONG")),"wrong ship")
	game.start_level(0)
	await process_frame
	_tap(game.board.get_global_transform()*game.board.center(0))
	var deadline := Time.get_ticks_msec()+4000
	while game.busy and Time.get_ticks_msec()<deadline:
		await process_frame
	_check(game.screen=="result","result")
	await _capture("result")
	await _press("Port")
	await _capture("port-start")
	for i in game.levels.size():
		game.progress.completed[str(i+1)] = game.levels[i].solution.size()
	_check(game.progress.save(),"full score fixture")
	for id in range(1,13):
		_check(game.progress.buy(id),"repair %d"%id)
		if id==9:
			game.show_port()
			await _capture("main-port")
		if id==3:
			game.show_port()
			await _capture("port-long")
			await _press("Preview")
			await _capture("port-preview")
	game.show_port()
	await _capture("port-done")
	game.queue_free()
	await process_frame
	_check(Progress.erase_profile(profile)==OK,"cleanup")


func _run() -> void:
	if DisplayServer.get_name()=="headless":
		quit(2)
		return
	await process_frame
	canvas = root.get_visible_rect()
	ratio = root.size.x/canvas.size.x
	destination = QA+"/layout-%dx%d"%[root.size.x,root.size.y]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(destination))
	for large in [false,true]:
		for code in ["tr","en"]:
			await _inspect(code,large)
	_check(Locale.missing.is_empty(),"unresolved translation")
	if errors.is_empty():
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(QA+"/final"))
		for key in finals:
			var source := ProjectSettings.globalize_path(destination+"/"+key+".png")
			var target := ProjectSettings.globalize_path(QA+"/final/"+finals[key]+".png")
			_check(DirAccess.copy_absolute(source,target)==OK,"copy final "+key)
	var report := {"passed":errors.is_empty(),"errors":errors,"frames":frames,"canvas":_rect(canvas),
		"window_px":str(root.size),"pixel_ratio":ratio,"min_primary_button_px":shortest_primary,
		"min_button_px":shortest_button,"min_action_spacing_px":closest_targets,"sampled_px_from_center":10,
		"large_profile":"125% requested + high contrast. Simulated insets on 360x640: left/right 6, top 27, bottom 22 px."}
	var file := FileAccess.open(destination+"/audit.json",FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"  "))
	file.close()
	print(root.size," | ",frames.size()," frames | min primary button %.1f px, board spacing %.1f px | "%[shortest_primary,closest_targets],errors.size()," failures")
	quit(0 if errors.is_empty() else 1)
