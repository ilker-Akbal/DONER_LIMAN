extends SceneTree
## GPU integration. Uses engine frame buffers and synthetic viewport touches only.
## Run without --headless, e.g. --resolution 360x640 --script res://tests/visual.gd
const Art = preload("res://ui/art.gd")
const Progress = preload("res://core/progress.gd")
const Locale = preload("res://core/locale.gd")
var game
var folder: String
var failed := 0
var pixel_ratio: float


func _initialize() -> void:
	_run.call_deferred()


func _check(test: bool, note: String) -> void:
	if not test:
		failed += 1
		printerr("FAIL ", note)


func _frame(id: String) -> Image:
	await process_frame
	await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_texture().get_image()
	_check(img.get_size()==root.size,"viewport size")
	_check(img.save_png(folder+"/"+id+".png")==OK,"frame output")
	return img


func _world(p: Vector2) -> Vector2:
	return game.board.get_global_transform()*p


func _tap(pos: Vector2) -> void:
	for down in [true,false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.position = pos
		event.pressed = down
		root.push_input(event,true)


func _wait_for_move() -> void:
	var until := Time.get_ticks_msec()+4500
	while game.busy and Time.get_ticks_msec()<until:
		await process_frame
	_check(not game.busy,"move timeout")


func _contains(img: Image, pos: Vector2, r: float, color: Color) -> bool:
	var span := ceili(r*pixel_ratio)
	var center := Vector2i(pos*pixel_ratio)
	var count := 0
	for y in range(center.y-span,center.y+span):
		for x in range(center.x-span,center.x+span):
			if x<0 or x>=img.get_width() or y<0 or y>=img.get_height():
				continue
			var px := img.get_pixel(x,y)
			if absf(px.r-color.r)+absf(px.g-color.g)+absf(px.b-color.b)<.13:
				count += 1
				if count>6:
					return true
	return false


func _crop(img: Image) -> PackedByteArray:
	var rect: Rect2 = game.board.get_global_rect()
	return img.get_region(Rect2i(rect.position*pixel_ratio,rect.size*pixel_ratio)).get_data()


func _has_caption(img: Image, position: Vector2, width: float, tint: Color) -> bool:
	# Scan only the real caption band, including the first and last letters.
	# Edge pixels are blended with the dark panel by font antialiasing.
	var center := Vector2i(position*pixel_ratio)
	var half_width := ceili(.5*width*pixel_ratio)
	var half_height := ceili(8*pixel_ratio)
	var hits := 0
	for y in range(center.y-half_height,center.y+half_height):
		for x in range(center.x-half_width,center.x+half_width):
			var pixel := img.get_pixel(x,y)
			var alpha := (pixel.r-Art.INK.r)/(tint.r-Art.INK.r)
			if alpha<.6:
				continue
			var mixed := Art.INK.lerp(tint,alpha)
			if absf(mixed.g-pixel.g)+absf(mixed.b-pixel.b)<.12:
				hits+=1
	return hits>=30


func _orders(img: Image, id: int) -> void:
	var m = game.manifest
	if m==null:
		_check(id<=18,"missing order panel %d"%id)
		return
	for i in m.slots.size():
		var k: int = m.slots[i]
		var seq: String = game.rules.goals[k]
		var filled: int = game.rules.progress(game.state,k)
		_check(m.displayed==game.state,"correct visible ship states")
		_check(_contains(img,_world(game.board.ship_number(k)),game.board.number_radius(),Art.INK),"ship number %d"%id)
		for j in seq.length():
			var local: Vector2 = m.get_global_transform()*m.point(i,j)
			var expected: Color = m.DONE if j<filled else Art.PALETTE[seq[j]]
			_check(_contains(img,local,m.radius(i),expected),"drawn queue %d ship %d item %d"%[id,i,j])
			if j==filled:
				_check(_contains(img,local,m.radius(i)+3,Art.GOLD),"current order ring %d:%d"%[id,i])
		if filled==seq.length():
			_check(_contains(img,_world(game.board.ship(k)),game.board.unit*.08,Color("#11845f")),"ship complete %d"%id)
		var msg: String = m.message(game.rules,game.state,k)
		if msg!="" and filled<seq.length():
			var tint: Color = m.EARLY if msg==Locale.text("SHIP_WAIT") else m.WRONG
			var label: Vector2 = m.get_global_transform()*m.label_position(i)
			var width: float = m.card(i).size.x*.44 if m.slots.size()==1 else m.card(i).size.x-8
			_check(_has_caption(img,label,width,tint),"drawn warning %d:%s"%[id,msg])


func _run() -> void:
	if DisplayServer.get_name()=="headless":
		printerr("Rendered viewport required.")
		quit(2)
		return
	await process_frame
	pixel_ratio = root.size.x/root.get_visible_rect().size.x
	folder = "res://build/qa/v0.6.0/visual-%dx%d" % [root.size.x,root.size.y]
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))
	game = load("res://main.tscn").instantiate()
	game.save_path = "user://visual-%s-%s.cfg" % [OS.get_process_id(),Time.get_ticks_usec()]
	root.add_child(game)
	game.set_language("tr")
	game._sounds.enabled = false
	var menu := await _frame("menu")
	var play = game.find_child("Play",true,false)
	_check(_contains(menu,play.get_global_rect().get_center(),28,Art.GOLD),"menu play button")
	game.show_settings()
	await _frame("settings")
	game.show_levels()
	await _frame("levels")
	for page in range(1,6):
		game._pick_page(page)
		await _frame("levels-%d"%(page+1))
	_check(game.levels.size()==162,"expected 162 levels")
	for n in game.levels.size():
		game.start_level(n)
		var img := await _frame("level-%02d"%(n+1))
		var b = game.board
		for p in game.rules.platform_count:
			_check(_contains(img,_world(b.center(p)),b.unit*.094,Color("#147dac")),"hub %d:%d"%[n+1,p])
		for slot in game.rules.goals:
			var hue: Color = Art.PALETTE[game.rules.current(game.state,slot)]
			_check(_contains(img,_world(b.ship(slot)),b.unit*.082,hue),"ship %d:%d"%[n+1,slot])
		_orders(img,n+1)
		for slot in game.rules.slot_count:
			var symbol: String = game.state[slot]
			if symbol!="-":
				_check(_contains(img,_world(b.slot(slot)),b.unit*.09,Art.PALETTE[symbol]),"cargo %d:%d"%[n+1,slot])
		for edge in game.levels[n].bridges:
			var m: Vector2 = b.slot(int(edge[0])).lerp(b.slot(int(edge[1])),.5)
			_check(_contains(img,_world(m),b.unit*.04,Art.INK),"arrow %d:%s"%[n+1,str(edge)])
	game.start_level(2)
	var original := _crop(await _frame("bridge"))
	_tap(_world(game.board.slot(1)))
	_check(game.busy,"touch started a transfer")
	_tap(_world(game.board.center(1)))
	await _wait_for_move()
	var crossed := await _frame("crossed")
	_check(game.moves==1 and _crop(crossed)!=original,"single visible transfer")
	_check(_contains(crossed,_world(game.board.slot(7)),game.board.unit*.09,Art.PALETTE.A),"cargo reached receiver")
	game.undo()
	while game.board._return_slot>=0:
		await process_frame
	_check(_crop(await _frame("undo"))==original,"undo restores all pixels of board")
	_tap(_world(game.board.center(0)))
	await _wait_for_move()
	_check(_crop(await _frame("turned"))!=original,"turn changes board")
	game.restart()
	_check(_crop(await _frame("restart"))==original,"restart restores all pixels of board")
	game.start_level(3)
	var occupied := _crop(await _frame("blocked"))
	_tap(_world(game.board.slot(2)))
	_check(_crop(await _frame("feedback"))!=occupied and game.moves==0,"visible rejection without a move")
	game.start_level(6)
	_tap(_world(game.board.slot(2)))
	await _wait_for_move()
	await _frame("dead-end")
	game.start_level(18)
	_tap(_world(game.board.slot(1)))
	var wait_frame := await _frame("order-wait")
	_check(game._lesson.text.contains(Locale.text("SHIP_WAIT")),"early arrival notice")
	_orders(wait_frame,19)
	_tap(_world(game.board.center(0)))
	await _wait_for_move()
	_orders(await _frame("order-advanced"),19)
	game.start_level(23)
	var dual_start := await _frame("orders-start")
	_tap(_world(game.board.slot(6)))
	var rejected := await _frame("wrong-ship")
	_check(game._lesson.text.contains(Locale.text("SHIP_WRONG")) and _crop(rejected)!=_crop(dual_start),"wrong ship notice")
	_tap(_world(game.board.center(1)))
	await _wait_for_move()
	var first_pair := await _frame("orders-both")
	_orders(first_pair,24)
	_tap(_world(game.board.center(1)))
	await _wait_for_move()
	_orders(await _frame("orders-one-complete"),24)
	game.undo()
	while game.board._return_slot>=0:
		await process_frame
	var restored := await _frame("orders-undo")
	_orders(restored,24)
	_check(_crop(first_pair)==_crop(restored),"two deliveries undone on board")
	game.restart()
	var restarted := await _frame("orders-restart")
	_orders(restarted,24)
	_check(_crop(dual_start)==_crop(restarted),"two queues restarted")
	game.start_level(28)
	_tap(_world(game.board.slot(5)))
	await _wait_for_move()
	var sink := await _frame("orders-full")
	_orders(sink,29)
	_check(game._lesson.text.contains("Çıkmaz"),"full destination feedback")
	game.start_level(0)
	_tap(_world(game.board.center(0)))
	await _wait_for_move()
	await _frame("result")
	_check(game.screen=="result","result visible")
	_check(Progress.erase_profile(game.save_path)==OK,"visual profile cleanup")
	print("GPU ", root.size, " | ",game.levels.size()," levels | ", failed, " failures | ",folder)
	quit(1 if failed else 0)
