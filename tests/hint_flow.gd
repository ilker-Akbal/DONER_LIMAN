extends SceneTree
## Real viewport, disposable save, no simulated time or network.
const Progress = preload("res://core/progress.gd")
const Hints = preload("res://core/hints.gd")
var profile := "user://hints-%d-%d.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
var game
var passed := []
var errors := []
var evidence := []

func _initialize():
	run.call_deferred()

func check(value: bool, label: String):
	if not value:
		printerr("FAIL ",label)
		errors.append(label)
	else:
		passed.append(label)

func spawn():
	game = load("res://main.tscn").instantiate()
	game.save_path = profile
	root.add_child(game)
	await process_frame

func tap(p: Vector2):
	for down in [true,false]:
		var event := InputEventScreenTouch.new()
		event.pressed = down
		event.position = p
		root.push_input(event,true)

func button(id: String):
	var btn = game._page.get_node(id)
	tap(btn.get_global_rect().get_center())

func move(action: String):
	var before: int = game.moves
	var idx := int(action.substr(1))
	var b = game.board
	var pt: Vector2 = b.center(idx) if action[0]=="R" else b.slot(idx)
	tap(b.get_global_transform()*pt)
	check(game.busy and game.moves==before+1,"accepted "+action)
	var now := Time.get_ticks_msec()
	while game.busy and Time.get_ticks_msec()<now+3500:
		await process_frame
	check(not game.busy,"no stuck animation "+action)

func settle():
	var t := Time.get_ticks_usec()
	while game.hints.status=="searching" and Time.get_ticks_usec()-t<5000000:
		await process_frame
	evidence.append({"level":game._index+1,"state":game.state,"steps":game._steps.duplicate(),
		"balance":game.progress.compasses(),"elapsed_us":Time.get_ticks_usec()-t,"message":game._lesson.text})

func ask():
	var before: String = game.state
	button("Hint")
	check(game.screen=="hint","opt-in")
	await process_frame
	button("Request")
	await settle()
	check(game.state==before and not game.busy,"no autoplay")

func run():
	root.size=Vector2i(360,640)
	await spawn()
	game.start_level(148)
	await move("T8")
	var before: String = game.state
	await ask()
	check(game._hint_visible and game._steps==["R4","T16"] and game.board.guidance=="R4","verified group for intermediate position")
	check(game.progress.compasses()==2 and game.progress.balance()==0,"one compass and no parts spent")
	await move("R4")
	check(game.board.guidance=="T16" and game._hint_visible and game.progress.compasses()==2,"free progress")
	button("Hint")
	await ask()
	check(game._steps==["T16"] and game.progress.compasses()==2,"suffix free")
	await move("T16")
	check(not game._hint_visible and game.board.guidance=="","end of card")
	button("Undo")
	await process_frame
	check(game.progress.wallet.undo==2 and game.moves==2,"undo stops immediately before the transfer")
	game.restart()
	await move("T8")
	check(game.state==before,"free restart returns to saved hint")
	await ask()
	check(game.progress.compasses()==2 and game.board.guidance=="R4","free after undo")
	game.queue_free()
	await process_frame
	await spawn()
	game.start_level(148)
	await move("T8")
	await ask()
	check(game._hint_visible and game.progress.compasses()==2 and game.progress.cards.size()==1,"free after restart")
	game.start_level(161)
	button("Hint")
	game._request_hint()
	button("Hint")
	await process_frame
	check(not game._hint_visible and game.progress.compasses()==2,"cancel by user")
	button("Hint")
	game._request_hint()
	await move("T9")
	check(game.progress.compasses()==2 and not game._hint_visible,"input cancels in-flight search")
	button("Hint")
	game._request_hint(0)
	await settle()
	check(not game._hint_visible and game.progress.compasses()==2 and game._hint_msg==game._t("HINT_UNKNOWN"),"budget is not a proof")
	await ask()
	check(game._hint_visible and game.progress.compasses()==1 and game._steps.size()>0,"detour solved from current order state")
	game.start_level(109)
	var proof: Dictionary = game.levels[109].decision
	for act in proof.prefix+[proof.bad]:
		await move(act)
	while game._solver.status=="searching":
		await process_frame
	check(game.progress.compasses()==1 and game._lost,"no charge for proven dead end")
	var stale := Hints.new()
	stale.begin(110,game.rules,game.rules.initial,24000,game.levels[109].solution)
	while stale.status=="searching":
		stale.advance(110,game.rules.initial)
	check(stale.status=="ready" and not stale.commit(game.progress,110,game.state) and game.progress.compasses()==1,"late answer discarded")
	game.start_level(17)
	await ask()
	check(game.progress.compasses()==0 and game._hint_visible,"last compass")
	game.start_level(17)
	await ask()
	check(game._hint_visible and game.progress.compasses()==0,"saved card available with empty balance")
	game.start_level(0)
	button("Hint")
	check(game.screen=="boost" and game._page.get_node("BuyBoost").disabled,"no unpaid purchase")
	button("Close")
	await move("R0")
	check(game.screen=="result" and game.progress.balance()==1 and game.progress.compasses()==0,"play independent of compass")
	# Let the dummy audio driver finish the final two clips before teardown.
	await create_timer(.85).timeout
	game.queue_free()
	await process_frame
	await process_frame
	var p := Progress.new(profile)
	check(p.cards.size()==3 and p.compasses()==0 and p.balance()==1,"debit ledger on disk")
	Progress.erase_profile(profile)
	var file := FileAccess.open("res://build/qa/v0.6.0/hint-flow.json",FileAccess.WRITE)
	file.store_string(JSON.stringify({"checks":passed,"cards":evidence,"errors":errors,"passed":errors.is_empty()},"  "))
	file.close()
	print("Hint scene ",passed.size()," passed, ",errors.size()," failed")
	quit(0 if errors.is_empty() else 1)
