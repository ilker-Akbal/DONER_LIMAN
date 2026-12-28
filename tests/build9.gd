extends SceneTree
## CLI only. The synthetic messages below cannot ship in any export.
const P = preload("res://core/progress.gd")
const C = preload("res://core/commerce.gd")
const E = preload("res://core/economy.gd")
const R = preload("res://core/rules.gd")
const S = preload("res://core/solver.gd")
var game
var failures := []
var passed := []
var path := "user://b9-%s-"%Time.get_ticks_usec()


class Limited extends "res://core/progress.gd":
	var full := false
	func _available_for_save(_dir: String) -> int:
		return 1 if full else -1


func _initialize():
	run.call_deferred()


func verify(value: bool, label: String):
	if value:
		passed.append(label)
	else:
		failures.append(label)
		printerr("FAIL ",label)


func replay():
	var total := 0
	var cleared := 0
	for data in game.levels:
		var model := R.new(data)
		var state := model.initial
		for action in data.solution:
			var move := model.apply(state,action)
			if not move.ok or not model.consistent(move.state):
				break
			total += 1
			state = move.state
		if model.won(state):
			cleared += 1
	verify(cleared==162 and game.progress.repairs.size()==12,"162 levels played through Rules.apply and 12 repairs")
	print("Replay ",cleared," / ",total," valid moves")


func migrate():
	var file := path+"migration"
	var cfg := ConfigFile.new()
	cfg.set_value("save","schema",4)
	for i in range(1,163):
		cfg.set_value("completed",str(i),i)
	for item in game.progress.repairs:
		cfg.set_value("repairs",str(item.id),item.cost)
	cfg.set_value("preferences","large",true)
	cfg.set_value("preferences","contrast",true)
	cfg.set_value("preferences","language","en")
	cfg.set_value("preferences","sound",false)
	cfg.set_value("preferences","volume",30)
	cfg.set_value("compass","initial",3)
	cfg.set_value("compass","earned",54)
	cfg.set_value("compass","spent",1)
	cfg.set_value("compass","ads",{"paid".sha256_text():true})
	cfg.set_value("compass","cards",{"card":["T1"]})
	var raw := cfg.encode_to_text()
	var f := FileAccess.open(file,FileAccess.WRITE)
	f.store_string(P.HEADER+raw.sha256_text()+"\n"+raw)
	f.close()
	for n in 2:
		var p := P.new(file)
		verify(p.wallet.gold==3340 and p.wallet.gems==21 and p.wallet.undo==3 and p.wallet.wins==0,"schema 4 retroactive once "+str(n))
		verify(p.completed.size()==162 and p.completed["162"]==162 and p.bought()==12 and p.balance()==0 and p.compasses()==57 and p.cards.size()==1,"Build 8 balance, scores, cards, repairs "+str(n))
		verify(p.language=="en" and p.large and not p.sound and p.contrast and p.volume==30,"preferences "+str(n))
	P.erase_profile(file)


func test_economy():
	var file := path+"economy"
	var p := Limited.new(file)
	verify(p.wallet.gems==5 and p.wallet.gold==100 and p.wallet.undo==3 and p.compasses()==3,"starting economy")
	verify(not p.boost("undo") and not p.sea("lagoon"),"insufficient funds")
	for i in range(20):
		var id := 162-i
		verify(p.finish(id,4) and not p.finish(id,3) and p.completed[str(id)]==3 and p.wallet.gems==5+floori((i+1)/10.0) and p.wallet.gold==100+(i+1)*20 and p.balance()==i+1,"unordered first wins and replay "+str(id))
	verify(p.compasses()==9 and p.wallet.wins==40,"cadence counts replays but compass does not")
	verify(p.sea("lagoon") and p.sea("home") and p.sea("lagoon") and p.wallet.gold==300 and P.new(file).wallet.sea=="lagoon","permanent sea and default re-equip")
	verify(p.deliver("1234","diamonds20") and p.boost("undo") and p.boost("compass") and p.wallet.gems==7 and p.wallet.undo==4 and p.compasses()==10,"both boosts cost 10 each")
	p.full = true
	var snapshot := p.wallet.duplicate(true)
	verify(not p.spend_undo() and not p.finish(2,1) and not p.deliver("919","gold500") and not p.earn("gems","a",123) and p.wallet==snapshot,"disk full rolls back all new grants")
	var service := C.new()
	service.setup(p)
	service.receive({"event":"verified","sku":"gold500","id":"919"})
	verify(not service._owed.is_empty() and p.wallet.gold==300,"disk full leaves StoreKit delivery unfinished")
	p.full = false
	service.retry()
	verify(service._owed.is_empty() and P.new(file).wallet.gold==800 and P.new(file).deliver("919","gold500") and P.new(file).wallet.gold==800,"retry and duplicate after process restart")
	verify(not p.deliver("919","diamonds150"),"ID cannot change product")
	service.free()
	P.erase_profile(file)


func test_services():
	var file := path+"shop"
	var p := Limited.new(file)
	var service := C.new()
	service.setup(p)
	service.receive({"event":"online","value":true})
	verify(not service.purchasable("gold500") and not service.automatic(),"no price and entitlement still resolving")
	service.receive({"event":"prices","prices":{"gold500":"test quote","removeads":"test quote","foo":"test","diamonds20":""}})
	verify(service.purchasable("gold500") and not service.purchasable("diamonds20") and not service.purchasable("foo"),"localized quote allow list")
	service.purchase("gold500","expired")
	verify(service.buying=="","stale price refused")
	for reason in ["STORE_CANCELED","STORE_ERROR","INVALID_ORDER","ASK_PENDING"]:
		service.purchase("gold500","test quote")
		verify(service.buying=="gold500" and not service.purchasable("gold500"),"single transaction in flight "+reason)
		service.receive({"event":"purchase","sku":"gold500","value":reason})
		verify(p.wallet.gold==100 and service.buying=="" and service.notice==reason,"no unverified grants "+reason)
	verify(not service.purchasable("gold500"),"pending cannot pay twice")
	for sku in E.PACKS:
		if sku=="removeads":
			continue
		var id := str(200+E.PACKS.keys().find(sku))
		for _i in 2:
			service.receive({"event":"verified","sku":sku,"id":id})
	verify(p.wallet.gold==6100 and p.wallet.gems==635 and p.wallet.transactions.size()==7,"seven verified simulated packs once each")
	service.receive({"event":"entitlements","complete":true})
	service.receive({"event":"banner","ratio":.085})
	verify(service.automatic() and service.banner_ratio>0,"ad eligibility after entitlement check")
	service.receive({"event":"state","kind":"transition","value":"ready"})
	for i in 6:
		p.finish(12-i,5)
		var ok := service.transition()
		verify(ok==(i==2 or i==5),"successful completion cadence "+str(i+1))
		if ok:
			service.receive({"event":"closed","kind":"transition","id":service.active})
			service.states.transition = "ready"
	for kind in E.REWARDS:
		service.states[kind] = "ready"
		var count: int = p.wallet[kind]
		verify(service.show_ad(kind) and not service.show_ad(kind),"one ad at once "+kind)
		var id := service.active
		var row := {"event":"earned","id":id,"kind":kind}
		service.receive({"event":"shown","id":id,"kind":kind})
		service.receive({"event":"earned","id":id,"kind":"rescue"})
		service.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
		service.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
		if kind in ["gold","gems"]:
			service.receive({"event":"closed","id":id,"kind":kind})
		verify(p.wallet[kind]==count,"close or wrong placement alone never earns "+kind)
		p.full = kind=="undo"
		service.receive(row)
		if p.full:
			verify(not service._owed.is_empty() and p.wallet.undo==count,"disk full defers earned ad")
			p.full = false
			service.retry()
		service.receive(row)
		service.receive({"event":"closed","id":id,"kind":kind})
		service.receive(row)
		verify(p.wallet[kind]==count+E.REWARDS[kind] and P.new(file).wallet[kind]==p.wallet[kind],"deduplicated earned callback "+kind)
	verify(not service.transition(),"no interstitial immediately after reward")
	service.receive({"event":"verified","sku":"removeads","id":"923"})
	service.states.gems = "ready"
	verify(not service.automatic() and service.banner_ratio==0 and not service.transition() and service.ready_for("gems") and P.new(file).wallet.no_ads,"permanent entitlement, voluntary remains")
	service.restore()
	service.receive({"event":"verified","sku":"removeads","id":"923"})
	service.receive({"event":"purchase","sku":"restore","value":"RESTORED_ADS"})
	verify(p.wallet.no_ads and p.wallet.transactions.size()==8 and p.wallet.gold==6320 and p.wallet.gems==636,"restore does not grant consumables")
	service.receive({"event":"online","value":false})
	verify(not service.purchasable("gold500") and not service.ready_for("gems") and p.wallet.no_ads,"offline balance remains")
	service.free()
	P.erase_profile(file)


func tap(pt: Vector2):
	for pressed in [true,false]:
		var event := InputEventScreenTouch.new()
		event.position = pt
		event.pressed = pressed
		root.push_input(event,true)


func button(key: String):
	var b: Button = game._page.get_node_or_null(key)
	if b and not b.disabled:
		tap(b.get_global_rect().get_center())
	else:
		verify(false,"missing "+key)
	await process_frame


func act(action: String) -> void:
	var board = game.board
	var idx := int(action.substr(1))
	var point: Vector2 = board.slot(idx) if action[0]=="T" else board.center(idx)
	var expected: Dictionary = game.rules.apply(game.state,action)
	tap(board.get_global_transform()*point)
	while game.busy:
		await process_frame
	if game.state!=expected.state:
		verify(false,"touch "+action)
	await process_frame


func turns():
	var p = game.progress
	var shop = game.commerce
	p.reduced = true
	game.start_level(161)
	await process_frame
	var before: String = game.state
	for action in ["T1","R1","R0"]:
		await act(action)
	verify(game.moves==3 and game._meaningful==[0],"three moves, one transfer")
	await button("Undo")
	verify(game.state==before and game.moves==0 and p.wallet.undo==2,"single charge to prior platform")
	await act("R0")
	game.undo()
	verify(game.moves==1 and p.wallet.undo==2 and game._undo.disabled,"pure rotation not charged")
	game.start_level(23)
	await process_frame
	await act("R1")
	verify(game.state=="-C---C-D11","both deliveries")
	await button("Undo")
	verify(game.state==game.rules.initial and game.moves==0 and p.wallet.undo==1,"complete ship cursor rollback")
	game.start_level(6)
	await process_frame
	await act("T2")
	await process_frame
	verify(game._lost and game._rescue_count==1,"loss and one move")
	await button("Undo")
	verify(game.state==game.rules.initial and not game._lost and p.wallet.undo==0,"undo from loss")
	game.start_level(161)
	await process_frame
	await act("T1")
	var saved: String = game.state
	await button("Undo")
	verify(game.screen=="boost" and game._page.get_node("BuyBoost").disabled,"empty undo popover")
	await button("Diamonds")
	verify(game.screen=="market" and game.market.tab==1,"jump to diamonds")
	await button("Back")
	await button("Close")
	verify(game.state==saved and game.moves==1 and game.screen=="game","no lost position")
	await button("Restart")
	game.restart()
	verify(game.moves==0 and game.state==before and p.wallet.undo==0,"unlimited restart")
	game._solver = S.new(game.rules,game.state,0)
	game._process(0)
	verify(not game._lost and game._solver.status=="unknown","solver budget is not a loss")
	shop.receive({"event":"online","value":true})
	shop.receive({"event":"entitlements","complete":true})
	shop.receive({"event":"banner","ratio":.09})
	game.show_menu()
	verify(shop._banner and game._area.end.y<game.size.y*.91,"adaptive banner held outside UI")
	game.start_level(6)
	await process_frame
	verify(not shop._banner and game._area.size.y==game.size.y,"board always gets full safe area")
	for action in ["T1","R1","R1","T2"]:
		await act(action)
	var limit := Time.get_ticks_msec()+4000
	while game._rescue_check and game._rescue_check.status=="searching" and Time.get_ticks_msec()<limit:
		await process_frame
	await process_frame
	var bad: String = game.state
	verify(game._lost and game._rescue_count==3 and game._rescue_check.status=="solved","three-move rescue has proven continuation")
	shop.receive({"event":"state","kind":"rescue","value":"ready"})
	await process_frame
	await button("Rescue")
	shop.receive({"event":"failed","id":shop.active,"kind":"rescue"})
	verify(game.state==bad and game.moves==4,"failed rescue preserves board")
	shop.receive({"event":"state","kind":"rescue","value":"ready"})
	await process_frame
	await button("Rescue")
	var id: String = shop.active
	shop.receive({"event":"closed","id":id,"kind":"rescue"})
	verify(game.moves==4 and game.state==bad,"dismissal alone cannot rescue")
	var expected: String = game._history[1]
	for i in 2:
		shop.receive({"event":"earned","id":id,"kind":"rescue"})
	verify(game.moves==1 and game.state==expected and p.wallet.undo==0 and p.compasses()==3,"separate three-move rescue delivered once")
	for level in [1,7,24,108,162]:
		game.start_level(level-1)
		await process_frame
		for action in game.levels[level-1].solution:
			await act(action)
		var wins: int = p.wallet.wins
		game._settled()
		verify(game.screen=="result" and game.rules.won(game.state) and wins==p.wallet.wins,"scene touch solution + single settlement "+str(level))
	verify(p.wallet.gold==200 and p.compasses()==4 and p.balance()==5,"scene payouts")
	game.show_menu()
	await process_frame
	await button("Market")
	shop.receive({"event":"prices","prices":{"diamonds60":"QA price"}})
	await process_frame
	await button("OfferBuy0")
	verify(game.screen=="confirm" and shop.buying=="","confirm first")
	await button("Cancel")
	verify(shop.buying=="","cancel before native payment")
	await button("OfferBuy0")
	await button("Pay")
	verify(shop.buying=="diamonds60","quote handed to native service")
	shop.receive({"event":"verified","id":"997","sku":"diamonds60"})
	await process_frame
	await button("Tab4")
	await button("Preview1")
	verify(game._water.theme_id=="lagoon" and p.wallet.sea=="home","preview does not purchase")
	await button("OfferBuy1")
	verify(p.wallet.sea=="lagoon" and p.wallet.gold==0,"cosmetic purchase")
	await button("Tab3")
	await button("OfferBuy0")
	await button("OfferBuy0")
	verify(p.wallet.undo==1 and p.wallet.gems==55,"double touch grants one boost")


func run():
	root.size = Vector2i(360,640)
	game = load("res://main.tscn").instantiate()
	game.save_path = path+"scene"
	root.add_child(game)
	await process_frame
	replay()
	migrate()
	test_economy()
	test_services()
	await turns()
	var file: String = game.save_path
	await create_timer(.85).timeout
	game.queue_free()
	await process_frame
	await process_frame
	var p := P.new(file)
	verify(p.wallet.gold==0 and p.wallet.undo==1 and p.wallet.sea=="lagoon" and p.wallet.gems==55,"scene wallet relaunch")
	P.erase_profile(file)
	var out := FileAccess.open("res://build/qa/7k/build9.json",FileAccess.WRITE)
	if out:
		out.store_string(JSON.stringify({"checks":passed,"failures":failures,"provider":"simulated events only"}, "  "))
		out.close()
	print("BUILD9 ",passed.size()," passed, ",failures.size()," failed")
	quit(0 if failures.is_empty() else 1)
