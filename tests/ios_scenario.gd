extends Node
## Autoload only in the disposable iOS simulator export. The App Store export
## omits both this file and the ios_qa feature. simctl opts in per process.
const Locale = preload("res://core/locale.gd")
const EVENTS := "user://qa-events.jsonl"
const ACK := "user://qa-ack.txt"

var game
var failed := false
var background_requested := false
var paused := false
var resumed := false


class FullVolume extends "res://core/progress.gd":
	func _available_for_save(_directory: String) -> int:
		return 1


func _ready() -> void:
	if OS.has_feature("ios") and OS.has_feature("ios_qa"):
		var phase := OS.get_environment("DONER_QA")
		if OS.get_environment("DL_PRICE_REVIEW")=="1":
			_review.call_deferred()
		elif phase in ["play","resume"]:
			_run.call_deferred(phase)


func _event(kind: String, tag := "", info := {}) -> void:
	if failed:
		return
	var row := {"event":kind,"name":tag,"ms":Time.get_ticks_msec()}
	row.merge(info)
	var out := FileAccess.open(EVENTS,FileAccess.READ_WRITE if FileAccess.file_exists(EVENTS) else FileAccess.WRITE)
	if not out:
		push_error("Unable to open simulator evidence")
		failed = true
		return
	out.seek_end()
	out.store_line(JSON.stringify(row))
	out.close()
	print("DONER_QA ",JSON.stringify(row))


func _check(ok: bool, tag: String) -> bool:
	if not ok and not failed:
		_event("fail",tag)
		failed = true
	return not failed


func _notification(what: int) -> void:
	if not background_requested:
		return
	if what==NOTIFICATION_APPLICATION_PAUSED:
		paused = true
		_event("paused")
	elif what==NOTIFICATION_APPLICATION_RESUMED and paused:
		resumed = true


func _settle() -> void:
	await get_tree().process_frame
	await get_tree().process_frame


func _tap(point: Vector2) -> void:
	if failed:
		return
	for down in [true,false]:
		var touch := InputEventScreenTouch.new()
		touch.pressed = down
		touch.position = point
		get_tree().root.push_input(touch,true)


func _press(id: String) -> void:
	if failed:
		return
	var button = game._page.get_node_or_null(id)
	if not _check(button is BaseButton and button.is_visible_in_tree() and not button.disabled,"button "+id):
		return
	_tap(button.get_global_rect().get_center())
	await _settle()


func _undo_once() -> void:
	if failed:
		return
	var before: int = game.progress.wallet.undo
	var expected: String = game._history[game._meaningful.back()]
	await _press("Undo")
	if not _check(game.screen=="game" and not game._lost and game.progress.wallet.undo==before-1,"one undo debit"):
		return
	var deadline := Time.get_ticks_msec()+60000
	while game.board.returning() and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	if _check(not game.board.returning() and game.board.display_state==expected and game.state==expected,"cargo returned before next input"):
		_event("undo","restored",{"remaining":before-1,"state":expected})


func _shot(tag: String, page: String) -> void:
	if not _check(game.screen==page,"page "+tag):
		return
	await _settle()
	var canvas: Rect2 = game.get_viewport_rect()
	var size: Vector2 = get_window().size
	var safe := Rect2(DisplayServer.get_display_safe_area())
	var scale := canvas.size/size
	if not _check(size.y>size.x and safe.has_area(),"portrait and safe area"):
		return
	var usable := canvas.intersection(Rect2(safe.position*scale,safe.size*scale)).grow(1)
	var buttons: Array[Rect2] = []
	for item in game._page.get_children():
		if not item.is_visible_in_tree():
			continue
		if item is BaseButton or item is Label or item==game.board or item==game.manifest:
			if not _check(usable.encloses(item.get_global_rect()),"safe area "+tag+" "+item.name):
				return
		if item is BaseButton:
			var rect: Rect2 = item.get_global_rect()
			for other in buttons:
				if not _check(not rect.intersects(other),"overlap "+tag+" "+item.name):
					return
			buttons.append(rect)
		elif item is Label:
			if not _check(item.get_visible_line_count()>=item.get_line_count(),"label clipped "+tag+" "+item.name):
				return
	if not _check(Locale.missing.is_empty() and (tag.begins_with("cold-") or tag.begins_with(Locale.lang+"-")),"language "+tag):
		return
	await get_tree().create_timer(.18).timeout
	# A static page may never emit another frame_post_draw in mobile
	# low-processor mode. Hold this screen while simctl captures it.
	_event("shot",tag,{"size":str(size),"safe_area":str(safe),"page":page,"locale":Locale.lang})
	var deadline := Time.get_ticks_msec()+330000
	while Time.get_ticks_msec()<deadline:
		if FileAccess.file_exists(ACK) and FileAccess.get_file_as_string(ACK).strip_edges()==tag:
			return
		await get_tree().create_timer(.08).timeout
	_check(false,"no screenshot acknowledgement "+tag)


func _move(action: String, state: String) -> void:
	if not _check(game.screen=="game" and not game.busy,"move "+action):
		return
	var board = game.board
	var i := int(action.substr(1))
	var point: Vector2 = board.center(i) if action[0]=="R" else board.slot(i)
	_tap(board.get_global_transform()*point)
	await _settle()
	var deadline := Time.get_ticks_msec()+60000
	while game.busy and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	await _settle()
	if not _check(not game.busy and game.state==state,"state "+action+" "+state):
		return
	if game.screen=="game":
		_check(game.board.display_state==state and (not game.manifest or game.manifest.displayed==state),"display "+state)
	_event("move",action,{"level":game._index+1,"state":game.state,"moves":game.moves})


func _card(free: bool, lang := "") -> void:
	if failed:
		return
	var before: int = game.progress.compasses()
	await _press("Hint")
	if not _check(game.screen=="hint" and not game._page.has_node("Watch") and not game._page.has_node("AdInfo"),"no ad offer"):
		return
	if not _check(game._page.get_node("Request").caption==game._t("HINT_OPEN" if free else "HINT_COST"),"displayed card price"):
		return
	if lang!="":
		await _shot(lang+"-hint","hint")
	await _press("Request")
	var deadline := Time.get_ticks_msec()+60000
	while game.hints.status=="searching" and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	if not _check(game._hint_visible and game.board.guidance!="" and game.moves==0,"guidance without autoplay"):
		return
	_check(game.progress.compasses()==before-int(not free) and game.progress.cards.size()==1,"single debit")
	_event("card","free" if free else "spent",{"compasses":game.progress.compasses()})
	if lang!="":
		await _shot(lang+"-guidance","game")
	await _press("Hint")


func _external(lang: String, id: String, page: String, label: String) -> void:
	if failed:
		return
	var tag := lang+"-"+page
	var target := "https://ilker-akbal.github.io/doner-liman/"+lang+"/"+page+"/"
	var p = game.progress
	if not _check(game._ios_url(page)==target and game._page.get_node(id).caption==Locale.messages[label][lang],"link "+tag):
		return
	if not _check(p.finish_write() and FileAccess.file_exists(game.save_path),"saved "+tag):
		return
	var digest := FileAccess.get_sha256(game.save_path)
	var before: Array = [p.compasses(),p.balance(),p.bought(),p.completed.duplicate(),p.cards.duplicate()]
	paused = false
	resumed = false
	background_requested = true
	_event("external",tag,{"url":target})
	await _press(id)
	var deadline := Time.get_ticks_msec()+360000
	while not resumed and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	background_requested = false
	await _settle()
	if not _check(paused and resumed and game.screen=="settings" and Locale.lang==lang,"browser lifecycle "+tag):
		return
	if not _check(game._page.get_node("LinkStatus").text==Locale.messages.LINK_INFO[lang],"system browser accepted "+tag):
		return
	if not _check(not digest.is_empty() and digest==FileAccess.get_sha256(game.save_path) and before==[p.compasses(),p.balance(),p.bought(),p.completed,p.cards],"unchanged progress "+tag):
		return
	_event("returned",tag,{"url":target,"saveVerified":true})


func _storage(lang: String) -> void:
	# Inject a low result only in this simulator-only subclass. The preceding
	# language write and subsequent retry use the real filesystem query.
	var original = game.progress
	var digest := FileAccess.get_sha256(game.save_path)
	if not _check(original.last_error==OK and not digest.is_empty(),"normal save "+lang):
		return
	game.progress = FullVolume.new(game.save_path)
	await _press("Toggle1")
	var warning := "Kayıt için yer aç." if lang=="tr" else "Free space to save."
	if not _check(game._page.get_node("LinkStatus").text==warning and game.progress.fast==original.fast and FileAccess.get_sha256(game.save_path)==digest,"simulated low storage "+lang):
		return
	await _shot(lang+"-storage","settings")
	game.progress = original
	await _press(lang.to_upper())
	_check(original.last_error==OK and not game._config_error and game._page.get_node("LinkStatus").text==Locale.messages.LINK_INFO[lang],"retry after simulated storage warning "+lang)
	_event("storage",lang,{"simulatedLow":true,"retry":true})


func _tour(lang: String) -> void:
	await _press("Settings")
	await _press(lang.to_upper())
	if not _check(Locale.lang==lang and not game._page.has_node("Supporter") and not game._page.has_node("Privacy"),"settings without store "+lang):
		return
	_check(game._page.get_node("Title").text==Locale.messages.SETTINGS[lang],"settings language")
	await _storage(lang)
	if failed:
		return
	await _shot(lang+"-settings","settings")
	await _external(lang,"Policy","privacy","POLICY")
	await _external(lang,"Support","support","HELP_DESK")
	if failed:
		return
	await _press("Back")
	_check(game._page.get_node("Levels").caption==Locale.messages.LEVELS[lang],"menu language")
	await _shot(lang+"-menu","menu")
	await _press("Port")
	_check(game._page.get_node("Title").text==Locale.messages.PORT[lang],"port language")
	await _shot(lang+"-port","port")
	await _press("Back")
	await _press("Levels")
	await _press("Page2")
	await _shot(lang+"-levels","levels")
	await _press("Level24")
	if not _check(game._index==23 and game.manifest.caption(0)==Locale.messages.SHIP_WAIT[lang],"waiting order "+lang):
		return
	await _shot(lang+"-game","game")
	await _card(lang=="en",lang)
	if lang=="tr":
		await _move("R1","-C---C-D11")
		await _shot("tr-orders","game")
		await _undo_once()
	await _press("Back")
	await _press("Page4")
	await _press("Level70")
	_check(game._index==69,"route puzzle")
	await _shot(lang+"-routes","game")
	await _press("Back")
	await _press("Page9")
	await _press("Level162")
	_check(game._index==161,"last puzzle")
	await _shot(lang+"-advanced","game")
	await _press("Back")
	await _press("Back")


func _background() -> void:
	if failed:
		return
	paused = false
	resumed = false
	background_requested = true
	_event("background")
	var deadline := Time.get_ticks_msec()+360000
	while not resumed and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	background_requested = false
	await _settle()
	_check(paused and resumed and game.state=="-C---C-D11" and game.moves==1 and game.manifest.displayed==game.state,"pause and resume state")
	_event("foreground","board retained")


func _play() -> void:
	var p = game.progress
	if not _check(p.completed.is_empty() and p.cards.is_empty() and p.compasses()==3 and p.bought()==0,"clean simulator"):
		return
	await _tour("tr")
	if failed:
		return
	await _tour("en")
	if failed:
		return
	await _press("Play")
	await _move("R0","----")
	_check(game.screen=="result" and p.balance()==1,"level one clear")
	await _press("Next")
	await _move("R0","-AB-")
	await _move("R0","----")
	if not _check(game.screen=="result" and p.balance()==2 and game._deliveries==2,"double delivery"):
		return
	await _press("Levels")
	await _press("Page1")
	await _press("Level7")
	await _move("T2","-A-B----C---")
	var deadline := Time.get_ticks_msec()+60000
	while not game._lost and Time.get_ticks_msec()<deadline:
		await get_tree().process_frame
	if not _check(game._lost and game._solver.status=="impossible" and game._page.get_node("Lesson").text==game._t("STRANDED"),"dead end explained"):
		return
	await _shot("en-dead-end","game")
	await _undo_once()
	_check(game.state=="-ACB--------" and game.moves==0,"undo dead end")
	await _press("Back")
	await _press("Page2")
	await _press("Level24")
	await _move("R1","-C---C-D11")
	if not _check(game._deliveries==2 and game.rules.remaining(game.state,4)=="DC" and game.rules.remaining(game.state,6)=="C","both queues advanced"):
		return
	await _shot("en-orders","game")
	await _background()
	await _move("R1","-C------22")
	await _undo_once()
	_check(game.state=="-C---C-D11" and game.moves==1,"undo orders")
	await _press("Restart")
	_check(game.state=="-C--CBDA00" and game.moves==0 and p.compasses()==2 and p.balance()==2 and p.wallet.undo==0,"free restart after three paid undos")
	await _move("R1","-C---C-D11")
	await _move("R1","-C------22")
	await _move("T1","-------C22")
	await _move("R1","--------32")
	if not _check(game.screen=="result" and p.compasses()==3 and p.balance()==3 and p.completed.size()==3,"earned milestone"):
		return
	await _shot("en-result","result")
	game.set_language("tr")
	await _shot("tr-result","result")
	game.set_language("en")
	await _settle()
	await _press("Port")
	await _press("Repair")
	await get_tree().create_timer(.8).timeout
	if not _check(p.balance()==0 and p.bought()==1 and game._port.stage==1,"repair purchased"):
		return
	await _shot("en-repaired","port")
	if _offline("before_stop"):
		_event("relaunch")


func _resume() -> void:
	var p = game.progress
	if not _check(p.completed=={"1":1,"2":2,"24":4} and p.language=="en" and Locale.lang=="en","scores and language persisted"):
		return
	if not _check(p.compasses()==3 and p.balance()==0 and p.bought()==1 and p.cards.size()==1,"economy persisted"):
		return
	await _press("Port")
	_check(game._port.stage==1,"repair visible")
	await _shot("en-reopened","port")
	await _press("Back")
	await _press("Levels")
	await _press("Page2")
	await _press("Level24")
	await _card(true)
	if not _check(p.wallet.undo==0 and p.wallet.rewards.is_empty() and p.wallet.transactions.is_empty() and p.ad_rewards.is_empty() and not game.services.owned(),"no synthetic grants"):
		return
	await _press("Back")
	await _press("Back")
	await _press("Settings")
	await _press("TR")
	await _press("Back")
	await _press("Port")
	_check(game._port.stage==1 and p.compasses()==3,"repair and balance after language change")
	await _shot("tr-repaired","port")
	if not _offline("after_reopen"):
		return
	_event("pass","persisted",{"completed":p.completed,"compasses":p.compasses(),"repairs":p.bought(),"cards":p.cards.size()})


func _cold(phase: String) -> void:
	# No input, setting change, relaunch or foreground command before this ACK.
	await _shot("cold-new" if phase=="play" else "cold-existing","menu")
	if failed:
		return
	var end := Time.get_ticks_msec()+60000
	while not game.commerce.native_answered and Time.get_ticks_msec()<end:
		await get_tree().process_frame
	if not _check(game.commerce.native_answered and not game.commerce.online,"native offline handshake after frame"):
		return
	_event("bridge","offline")


func _quick(phase: String) -> void:
	var p = game.progress
	if phase=="resume":
		if not _check(p.wallet.gold==120 and p.wallet.undo==2 and p.wallet.gems==5 and p.compasses()==2 and p.completed=={"1":1} and Locale.lang=="en","restart balances"):
			return
		if _offline("after_reopen"):
			_event("pass","persisted",{"gold":p.wallet.gold,"undo":p.wallet.undo,"cards":p.cards.size()})
		return
	if not _check(p.completed.is_empty() and p.wallet.undo==3 and p.compasses()==3 and p.wallet.gold==100 and p.wallet.gems==5,"starting resources"):
		return
	game.set_language("tr")
	await _settle()
	await _press("Market")
	await _shot("tr-shop","market")
	await _press("Back")
	game.set_language("en")
	await _settle()
	await _press("Market")
	await _press("Tab6")
	await _shot("en-free","market")
	await _press("Back")
	game.start_level(161)
	await _settle()
	var initial: String = game.state
	for act in ["T1","R1","R0"]:
		await _move(act,game.rules.apply(game.state,act).state)
	await _undo_once()
	if not _check(game.moves==0 and game.state==initial and p.wallet.undo==2,"one transfer and trailing turns"):
		return
	await _shot("en-undo","game")
	game.start_level(6)
	await _settle()
	await _move("T2","-A-B----C---")
	if not _check(game._lost and game._solver.status=="impossible","definitive dead end"):
		return
	await _shot("en-loss","game")
	await _press("Restart")
	game.start_level(23)
	await _settle()
	await _press("Hint")
	await _press("Request")
	var until := Time.get_ticks_msec()+12000
	while game.hints.status=="searching" and Time.get_ticks_msec()<until:
		await get_tree().process_frame
	if not _check(game.board.guidance=="R1" and p.compasses()==2,"card and balance"):
		return
	await _shot("en-guidance","game")
	await _move("R1","-C---C-D11")
	await _background()
	game.start_level(0)
	await _settle()
	await _move("R0","----")
	await _shot("en-result","result")
	if _offline("before_stop") and not failed:
		_event("relaunch")


# This script is included only by the isolated simulator export.
# Never enter Apple's purchase sheet. Read native StoreKit quotes, inspect
# the real confirmation page, then always tap Cancel.
func _review() -> void:
	await _settle()
	game = get_tree().current_scene
	var until := Time.get_ticks_msec()+185000
	while game and game.commerce.prices.size()!=8 and Time.get_ticks_msec()<until:
		await get_tree().process_frame
	if not _check(game and game.first_frame and game.menu_drawn and game.screen=="menu" and game.commerce.native_answered and game.commerce.online and game.commerce.prices.size()==8,"native StoreKit prices missing"):
		return
	var prices: Dictionary = game.commerce.prices.duplicate()
	_event("catalog","StoreKit",{"prices":prices})
	game.set_language("tr")
	await _settle()
	await _press("Market")
	var wallet: Dictionary = game.progress.wallet.duplicate(true)
	var routes := {1:["diamonds20","diamonds60","diamonds150","diamonds400"],2:["gold500","gold1500","gold4000"],5:["removeads"]}
	for tab in routes:
		await _press("Tab%d"%tab)
		for i in routes[tab].size():
			var sku: String = routes[tab][i]
			if i==2:
				await _press("Page1")
			var button := "OfferBuy%d"%(i%2)
			if not _check(game._page.has_node(button) and game._page.get_node(button).caption==prices[sku],"offer quote "+sku):
				return
			await _press(button)
			if not _check(game.screen=="confirm" and game.market.product==sku and game._page.has_node("Cancel"),"confirmation "+sku):
				return
			var summary: String = game._page.get_node("Summary").text
			if not _check(summary.ends_with(" · "+prices[sku]) and not game._page.get_node("Pay").disabled,"price on screen "+sku):
				return
			_event("quote",sku,{"summary":summary})
			await _shot("tr-"+sku,"confirm")
			await _press("Cancel")
			if not _check(game.screen=="market" and game.commerce.buying=="" and wallet==game.progress.wallet,"cancel "+sku):
				return
			_event("cancel",sku)
	_event("reviewed","eight")


func _offline(phase: String) -> bool:
	if OS.get_environment("DL_FAST")=="yes":
		# The prebuilt engine still has sockets. The simulator-only Swift
		# branch explicitly leaves the two commercial services disconnected.
		var ok: bool = not get_tree().current_scene.commerce.online
		_event("network",phase,{"servicesOffline":ok,"denied":false})
		return ok
	# Exercise Godot's actual socket API on the loopback interfaces. The QA
	# engine denies opening IP sockets before a connection can be made.
	var tcp4 := StreamPeerTCP.new().bind(0,"127.0.0.1")
	var tcp6 := StreamPeerTCP.new().bind(0,"::1")
	var udp4 := PacketPeerUDP.new().bind(0,"127.0.0.1")
	var udp6 := PacketPeerUDP.new().bind(0,"::1")
	var hosts := IP.resolve_hostname_addresses("localhost").size()
	var blocked := tcp4==ERR_UNAUTHORIZED and tcp6==ERR_UNAUTHORIZED and udp4==ERR_CANT_CREATE and udp6==ERR_CANT_CREATE and hosts==0
	_event("network",phase,{"tcp4":tcp4,"tcp6":tcp6,"udp4":udp4,"udp6":udp6,"localhost_addresses":hosts,"denied":blocked})
	return _check(blocked,"Godot network unavailable "+phase)


func _run(phase: String) -> void:
	var offline := _offline(phase)
	if not offline:
		return
	await _settle()
	game = get_tree().current_scene
	var end := Time.get_ticks_msec()+120000
	while game and not game.first_frame and Time.get_ticks_msec()<end:
		await get_tree().process_frame
	if not _check(game and game.first_frame and game.menu_drawn and not OS.low_processor_usage_mode,"first frame without input"):
		return
	_event("launch",phase,{"platform":OS.get_name(),"version":ProjectSettings.get_setting_with_override("application/config/version"),"offline":offline})
	if not _check(game and game.screen=="menu" and game.levels.size()==162 and game.progress.repairs.size()==12,"startup and content"):
		return
	var s = game.services
	if not _check(s.get_child_count()==0 and not (s.can_watch or s.can_privacy or s.can_buy or s.can_restore or s.owned()),"no monetization provider"):
		return
	if not _check(not ResourceLoader.has_cached("res://core/native_bridge.gd"),"no Android bridge loaded"):
		return
	await _cold(phase)
	if failed:
		return
	if OS.get_environment("DL_TOUR")=="quick":
		await _quick(phase)
	elif phase=="play":
		await _play()
	else:
		await _resume()
