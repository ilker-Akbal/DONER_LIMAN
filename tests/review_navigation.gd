extends SceneTree
## Offline navigation only. No native purchase or synthetic transaction.
## This script and the .storekit fixture are excluded from distribution.
const Progress = preload("res://core/progress.gd")
const Locale = preload("res://core/locale.gd")
const ROUTES = {
	1: ["diamonds20","diamonds60","diamonds150","diamonds400"],
	2: ["gold500","gold1500","gold4000"],
	5: ["removeads"],
}
var game
var visited := 0
var errors := 0


func _initialize():
	run.call_deferred()


func check(ok: bool, tag: String) -> bool:
	if not ok:
		errors += 1
		printerr("FAIL ",root.size," ",Locale.lang," ",tag)
	return ok


func tap(id: String) -> bool:
	var node = game._page.get_node_or_null(id)
	if not check(node is BaseButton and node.is_visible_in_tree() and not node.disabled,"button "+id):
		return false
	node.pressed.emit()
	await process_frame
	await process_frame
	return true


func layout(sku: String):
	var rects: Array[Rect2] = []
	for node in game._page.get_children():
		if not node.is_visible_in_tree() or not (node is Label or node is BaseButton):
			continue
		var rect: Rect2 = node.get_global_rect()
		check(game._area.grow(1).encloses(rect),sku+" bounds "+node.name)
		if node is Label:
			check(node.get_line_count()<=node.get_visible_line_count(),sku+" clipped "+node.name)
		else:
			for other in rects:
				check(not rect.intersects(other),sku+" overlapping actions "+node.name)
			rects.append(rect)


func tour(lang: String, prices: Dictionary):
	game.set_language(lang)
	await process_frame
	if not await tap("Market"):
		return
	var original: Dictionary = game.progress.wallet.duplicate(true)
	for tab in ROUTES:
		if not await tap("Tab%d"%tab):
			return
		for i in ROUTES[tab].size():
			var sku: String = ROUTES[tab][i]
			if i==2 and not await tap("Page1"):
				return
			layout(sku)
			var id := "OfferBuy%d"%(i%2)
			var offer = game._page.get_node_or_null(id)
			if not check(offer and offer.caption==prices[sku],sku+" price"):
				return
			if not await tap(id):
				return
			if not check(game.screen=="confirm" and game.market.product==sku,sku+" confirmation"):
				return
			layout(sku)
			check(game._page.get_node("Summary").text.ends_with(" · "+prices[sku]),sku+" quote")
			check(not game._page.get_node("Pay").disabled,sku+" pay available")
			if not await tap("Cancel"):
				return
			check(game.screen=="market" and game.commerce.buying=="",sku+" cancelled")
			check(game.progress.wallet==original,sku+" unchanged wallet")
			visited += 1
	check(not game._page.get_node("Restore").disabled,"restore available")
	await tap("Back")
	check(game.screen=="menu" and Locale.lang==lang and Locale.missing.is_empty(),"menu and language")


func run():
	var catalog = JSON.parse_string(FileAccess.get_file_as_string("res://ci/ios/DLProducts.storekit"))
	var prices := {}
	for product in catalog.products:
		var sku: String = product.productID.trim_prefix("com.donerliman.oyun.")
		prices[sku] = "₺"+product.displayPrice.replace(".",",")
	check(prices.size()==8,"eight products")
	for resolution in [Vector2i(1206,2622), Vector2i(2064,2752)]:
		root.size = resolution
		await process_frame
		game = load("res://main.tscn").instantiate()
		var path := "user://review-%d-%d.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
		game.save_path = path
		root.add_child(game)
		await process_frame
		game.commerce.receive({"event":"online","value":true})
		game.commerce.receive({"event":"prices","prices":prices})
		await process_frame
		for lang in ["tr","en"]:
			await tour(lang,prices)
		check(game.progress.finish_write(),"completed settings save")
		await create_timer(.85).timeout
		game.queue_free()
		await process_frame
		await process_frame
		Progress.erase_profile(path)
	check(visited==32,"all eight products in two languages on both screens")
	print("Review paths ",visited," / 32, ",errors," failed (local catalog only)")
	quit(int(errors!=0))
