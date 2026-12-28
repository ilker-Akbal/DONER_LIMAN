extends SceneTree
## Real renderer, no input or app activation until after the cold image.
var g
var base := "res://build/qa/7k/"
var path := "user://cold-launch-9.cfg"
var issues := []


func _initialize():
	run.call_deferred()


func shot(tag: String):
	await process_frame
	await RenderingServer.frame_post_draw
	var frame := root.get_texture().get_image()
	frame.save_png(base+tag+".png")
	print("shot ",tag," ",frame.get_size()," ",g.screen)
	for item in g._page.get_children():
		if item is BaseButton or item is Label:
			if not item.is_visible_in_tree():
				continue
			if not g._area.grow(2).encloses(item.get_global_rect()):
				issues.append(tag+" "+item.name+" unsafe")
			if item is Label and item.get_line_count()>item.get_visible_line_count():
				issues.append(tag+" "+item.name+" clipped")


func run():
	g = load("res://main.tscn").instantiate()
	g.save_path = path
	root.add_child(g)
	var existing: bool = g.progress.language=="en"
	for i in 45:
		await process_frame
		if g.first_frame:
			break
	if not g.first_frame:
		printerr("No initial frame")
		quit(1)
		return
	await shot("cold-existing" if existing else "cold-new")
	if existing:
		g.Progress.erase_profile(path)
	else:
		g.set_language("tr")
		g.progress.large = true
		g.progress.contrast = true
		g.market.open()
		for i in 7:
			g.market._select(i)
			await shot("tab-"+str(i))
		g.market._preview("lagoon")
		g.start_level(148)
		g._move("T8")
		while g.busy:
			await process_frame
		g.show_hint()
		g._request_hint()
		while g.hints.status=="searching":
			await process_frame
		await shot("rotation")
		g._move("R4")
		while g.busy:
			await process_frame
		await shot("transfer")
		g.start_level(6)
		g._move("T2")
		while g.busy or not g._lost:
			await process_frame
		await shot("loss")
		g.market.boost("undo")
		await shot("boost")
		g.show_port()
		await shot("port")
		g.set_language("en")
		g.show_menu()
		g.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
		g.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
		await shot("after")
	print("LAYOUT ",issues)
	quit(int(not issues.is_empty()))
