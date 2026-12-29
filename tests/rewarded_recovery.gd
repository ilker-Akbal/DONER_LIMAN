extends SceneTree
## Exercise the real shop UI, lifecycle and wallet using isolated bridge events.
const Progress = preload("res://core/progress.gd")
const E = preload("res://core/economy.gd")
const Locale = preload("res://core/locale.gd")
const PICKS = ["gems","gold","undo","compass","rescue"]
var game
var shop
var checks := 0
var failures := 0


func _initialize():
	run.call_deferred()


func check(ok: bool, label: String):
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", label)


func state(value: String):
	shop.receive({"event":"state","kind":"gems","placements":PICKS,"value":value})


func settle():
	await process_frame
	await process_frame


func offer(index: int):
	return game._page.get_node("OfferBuy%d"%index)


func run():
	root.size = Vector2i(1206,2622)
	await process_frame
	var path := "user://recovery-%d-%d.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
	game = load("res://main.tscn").instantiate()
	game.save_path = path
	root.add_child(game)
	await settle()
	shop = game.commerce
	var p = game.progress
	shop.receive({"event":"online","value":true})
	shop.receive({"event":"entitlements","complete":true})
	shop.receive({"event":"state","kind":"transition","value":"ready"})
	game.set_language("tr")
	await settle()
	# Test queuing only. No set_process(true), environment or SDK access.
	shop.native = true
	game.market.open()
	game.market._select(6)
	shop.sync_rewards()
	shop.sync_rewards()
	check(shop._queue.filter(func(r): return r.op=="rewardSync").size()==1,"one sync despite repeated visits")
	shop._queue.clear()
	shop.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	shop.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	shop.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	shop.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	check(shop._queue.size()==1 and shop._queue[0].op=="rewardSync","once on resume, no store query")
	shop.native = false
	state("retrying")
	await settle()
	check(offer(0).disabled and offer(0).caption=="Tekrar denenecek","retry state in Turkish")
	check(not shop.show_ad("gold"),"no fake reward while waiting")
	state("loading")
	await settle()
	check(offer(1).disabled and offer(1).caption==Locale.text("AD_BUSY"),"load stays disabled")
	state("ready")
	await settle()
	check(not offer(1).disabled and offer(1).caption==Locale.text("VIEW_AD"),"recovered while shop open")
	check(shop.states.transition=="ready","reward refresh leaves interstitial alone")
	for i in 12:
		var kind: String = PICKS[i%4]
		var before: Dictionary = p.wallet.duplicate(true)
		game.market._select(6,(i%4)/2)
		await settle()
		check(not offer(i%2).disabled,kind+" fresh offer after navigation")
		offer(i%2).pressed.emit()
		var token: String = shop.active
		check(not token.is_empty() and shop._displays[token].kind==kind,kind+" correct selection")
		check(not shop.show_ad("rescue","14"),"one presentation at a time")
		shop.receive({"event":"shown","kind":kind,"id":token})
		var earned := {"event":"earned","kind":kind,"id":token}
		var closed := {"event":"closed","kind":kind,"id":token}
		if i%2==0:
			shop.receive(earned)
		shop.receive(closed)
		state("retrying")
		if i%2==1:
			check(p.wallet[kind]==before[kind],"close alone pays nothing")
			shop.receive(earned)
		shop.receive(earned)
		shop.receive(closed)
		await settle()
		check(offer(0).disabled and offer(1).disabled,"aliases consumed together")
		for key in E.REWARDS:
			check(p.wallet[key]==before[key]+(E.REWARDS[key] if key==kind else 0),"correct credit "+kind+" "+key)
		check(shop.active=="" and p.wallet.rewards.size()==i+1,"exactly one receipt")
		game.show_menu()
		game.start_level(i)
		await settle()
		state("ready")
		game.show_menu()
		game.market.open()
		game.market._select(6)
		await settle()
		check(shop.ready_for("rescue") and not offer(0).disabled,"recovered after puzzle")
	shop.receive({"event":"state","kind":"gold","value":"retrying"})
	await settle()
	check(offer(1).disabled and not offer(0).disabled,"different live units remain independent")
	var gold: int = p.wallet.gold
	shop.show_ad("gems")
	var rejected: String = shop.active
	shop.receive({"event":"failed","kind":"gems","id":rejected})
	shop.receive({"event":"earned","kind":"gems","id":rejected})
	check(p.wallet.rewards.size()==12 and shop.active=="","failed presentation never pays")
	shop.receive({"event":"online","value":false})
	await settle()
	check(offer(1).caption==Locale.text("AD_OFFLINE") and not shop.ready_for("rescue"),"offline")
	shop.receive({"event":"online","value":true})
	shop.receive({"event":"verified","sku":"removeads","id":"11"})
	state("ready")
	await settle()
	check(not shop.automatic() and shop.ready_for("gold"),"voluntary rewards survive Remove Ads")
	game.set_language("en")
	game.market._select(6)
	state("retrying")
	await settle()
	check(offer(1).disabled and offer(1).caption=="Retrying soon","retry state in English")
	check(p.finish_write(),"save finished")
	await create_timer(.85).timeout
	game.queue_free()
	await settle()
	var again := Progress.new(path)
	check(again.wallet.gold==gold and again.wallet.rewards.size()==12,"relaunch keeps verified credits")
	Progress.erase_profile(path)
	print("Reward recovery ",checks," checks, ",failures," failures")
	quit(int(failures>0))
