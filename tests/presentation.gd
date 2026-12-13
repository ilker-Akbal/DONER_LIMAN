extends SceneTree
## Integration at unaccelerated game speed. Godot receives synthetic touches
## through the viewport; neither a desktop nor a player's profile is used.
const Progress = preload("res://core/progress.gd")
const Locale = preload("res://core/locale.gd")
const QA := "res://build/qa/v0.6.0"
const AUDIO := ["turn","move","seat","delivery","multi","win","repair","no"]
var game
var errors := []
var sessions := []
var profile: String
var run_id: String
var trail := []
var checks := 0
var vibration_expected := false


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, name: String) -> void:
	checks += 1
	if not condition:
		errors.append(run_id+" / "+name)
		printerr("FAIL ",errors[-1])


func _wait_ui() -> void:
	await process_frame
	await process_frame


func _tap(at: Vector2) -> void:
	for down in [true,false]:
		var event := InputEventScreenTouch.new()
		event.index = 0
		event.pressed = down
		event.position = at
		root.push_input(event,true)


func _press(id: String) -> void:
	var b = game.find_child(id,true,false)
	if b and b.is_visible_in_tree():
		_tap(b.get_global_rect().get_center())
	else:
		_check(false,"missing visible button "+id)
	await _wait_ui()


func _slot(action: String) -> Vector2:
	var n := action.substr(1).to_int()
	var local: Vector2 = game.board.center(n) if action[0]=="R" else game.board.slot(n)
	return game.board.get_global_transform()*local


func _load_game() -> void:
	game = load("res://main.tscn").instantiate()
	game.save_path = profile
	root.add_child(game)
	await _wait_ui()


func _state() -> Dictionary:
	return {"level":game._index+1,"state":game.state,"moves":game.moves,"history":game._history.duplicate(),
		"scores":game.progress.completed.duplicate(),"balance":game.progress.balance(),
		"repairs":game.progress.bought()}


func _audio_delta(before: Dictionary, key: String, value: String) -> int:
	var after: Dictionary = game._sounds.stats()
	return int(after[value].get(key,0))-int(before[value].get(key,0))


func _cue(before: Dictionary, key: String) -> void:
	_check(_audio_delta(before,key,"requested")==1,"one logical "+key)
	_check(_audio_delta(before,key,"sounded")==int(game.progress.sound and game.progress.volume>0),
		"one audible or muted "+key)


func _action(action: String) -> void:
	var before: Dictionary = game._sounds.stats()
	var change: Dictionary = game.rules.apply(game.state,action)
	var moves: int = game.moves
	var pos := _slot(action)
	_tap(pos)
	if not change.ok:
		await _wait_ui()
		_check(game.state==change.state and game.moves==moves and not game.busy,"invalid input changes nothing")
		_cue(before,"no")
		trail.append(_state())
		return
	_check(game.busy,"input lock during "+action)
	_check(game._gear.disabled and game._undo.disabled and game._restart.disabled and game._back.disabled,
		"all board controls show the animation lock")
	# Repeat the same physical contact, then attempt undo and reset while
	# the lock is held. None may advance or rewind the board.
	_tap(pos)
	game.undo()
	game.restart()
	# An application-level language change during a transfer must wait to
	# rebuild the board until the accepted move has settled exactly once.
	var initial_lang := Locale.lang
	if action=="T1":
		var accepted := _state()
		game.set_language("en" if initial_lang=="tr" else "tr")
		_check(game.busy and accepted==_state(),"language change preserves an in-flight transfer")
	var until := Time.get_ticks_msec()+4000
	while game.busy and Time.get_ticks_msec()<until:
		await process_frame
	await _wait_ui()
	_check(not game.busy and game.state==change.state and game.moves==moves+1,"one accepted "+action)
	_cue(before,"turn" if action[0]=="R" else "move")
	var deliveries: int = change.deliveries.size()
	if deliveries:
		_cue(before,"multi" if deliveries>1 else "delivery")
	else:
		_cue(before,"seat")
	if game.rules.won(change.state):
		_check(game.screen=="result","final result visible")
		_cue(before,"win")
		var after := _state()
		var counters: Dictionary = game._sounds.stats()
		game._settled()
		_check(after==_state() and counters==game._sounds.stats(),"repeated settlement is inert")
	else:
		_check(game.screen=="game" and game.board.display_state==game.state,"settled board is current")
	if action=="T1":
		_check(Locale.lang!=initial_lang and game.find_child("Name",true,false).text==Locale.text("LEVEL_024_NAME"),
			"queued language applied to the settled board")
		game.set_language(initial_lang)
		await _wait_ui()
	for key in AUDIO:
		_check(_audio_delta(before,key,"requested")<=1,"no duplicate "+key+" on "+action)
	trail.append(_state())


func _switch_during_game(lang: String) -> void:
	var snapshot := _state()
	var alternate := "en" if lang=="tr" else "tr"
	game.set_language(alternate)
	await _wait_ui()
	_check(Locale.lang==alternate and game.progress.language==alternate and snapshot==_state(),
		"direct language switch keeps moves, orders, history, money and repairs")
	_check(game.screen=="game" and game.board.display_state==game.state,"direct language switch stays on puzzle")
	var title = game.find_child("Name",true,false)
	_check(title!=null and title.text==Locale.text("LEVEL_024_NAME"),"translated live title")
	await _press("Settings")
	_check(game.screen=="settings","settings open above an active puzzle")
	await _press(lang.to_upper())
	_check(Locale.lang==lang and game.progress.language==lang,"switch back with language button")
	await _press("Help")
	_check(game.screen=="guide" and _state()==snapshot,"guide can be reopened without advancing")
	await _press("Back")
	_check(game.screen=="settings","guide returns to settings")
	await _press("Back")
	_check(game.screen=="game" and _state()==snapshot and game.board.display_state==game.state,
		"return to live puzzle with order progress")
	_check(game.board.reduced==game.progress.reduced,"motion preference re-applied")


func _settings(lang: String, reduced: bool, audible: bool) -> void:
	await _press("Settings")
	await _press(lang.to_upper())
	_check(game.progress.language==lang and Locale.lang==lang,"explicit language")
	var volume: int = game.progress.volume
	await _press("Down")
	_check(game.progress.volume<volume and game._sounds.volume==game.progress.volume,"volume down")
	var low: int = game.progress.volume
	await _press("Up")
	_check(game.progress.volume>low and game._sounds.volume==game.progress.volume,"volume up")
	await _press("Down")
	await _press("Toggle1")
	_check(game.progress.fast,"enable fast animation")
	await _press("Toggle1")
	_check(not game.progress.fast,"normal duration restored")
	if reduced:
		await _press("Toggle2")
		await _press("Toggle3")
		await _press("Toggle4")
	var haptic_toggle = game.find_child("Toggle5",true,false)
	_check(haptic_toggle!=null,"vibration setting is visible")
	vibration_expected = reduced and haptic_toggle!=null and not haptic_toggle.disabled
	if reduced and haptic_toggle:
		await _press("Toggle5") # A disabled desktop control must stay inert.
	if not audible:
		await _press("Toggle0")
	_check(game.progress.reduced==reduced and game.progress.large==reduced and game.progress.contrast==reduced,
		"motion, text and contrast options")
	_check(game.progress.vibration==vibration_expected and game._sounds.vibration==vibration_expected,"optional vibration")
	_check(game.progress.sound==audible and game._sounds.enabled==audible,"mute independent of level")
	await _press("Back")
	var stored := Progress.new(profile)
	_check(stored.volume==low and stored.language==lang and stored.sound==audible and stored.vibration==vibration_expected
		and stored.reduced==reduced and stored.large==reduced and stored.contrast==reduced,
		"all options persist while menu is open")


func _session(lang: String, reduced: bool, audible: bool) -> void:
	run_id = "%s-%s-%s"%[lang,"reduced" if reduced else "normal","on" if audible else "mute"]
	trail = []
	profile = "user://presentation-%d-%d.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
	var seed := Progress.new(profile)
	# Six earlier clears, plus three real wins, fund two consecutive
	# repairs. A double-tap must not buy both even with sufficient credit.
	for i in range(5,11):
		_check(seed.finish(i,20),"seed unrelated score")
	await _load_game()
	await _settings(lang,reduced,audible)
	game.start_level(3)
	await _wait_ui()
	_check(game.board.reduced==reduced,"selected motion mode")
	await _action("T2") # occupied receiver
	game.start_level(23)
	await _wait_ui()
	var start := _state()
	await _action("R1") # two ships advance
	var first := _state()
	await _switch_during_game(lang)
	await _action("R1") # one of those ships now finishes
	await _press("Undo")
	_check(_state()==first and game.board.display_state==game.state,"undo restores both orders")
	await _press("Restart")
	_check(_state()==start and game.board.display_state==game.state,"restart clears effects and orders")
	_check(game.board._note.is_empty() and game.board._motion.is_empty() and
		game.board._delivered.is_empty(),"no stale order or movement effects on fresh board")
	for action in ["R1","R1","T1","R1"]:
		await _action(action)
	_check(game.progress.balance()==7 and game._first_reward,"first win grants one part")
	await _press("Undo")
	_check(game.moves==3 and game.progress.balance()==7,"undo retains the award")
	await _action("R1")
	_check(not game._first_reward and game.progress.balance()==7,"second win grants no part")
	for i in [0,1]:
		game.start_level(i)
		await _wait_ui()
		for action in game.levels[i].solution:
			await _action(action)
	await _press("Port")
	var before: Dictionary = game._sounds.stats()
	await _press("Repair")
	await _press("Repair")
	_cue(before,"repair")
	_check((game._port._effect==null)==reduced,"reduced mode skips the repair glint")
	_check(game.progress.bought()==1 and game.progress.balance()==6 and game._port.stage==1,
		"two rapid taps buy one visible repair")
	trail.append(_state())
	game.start_level(23)
	await _wait_ui()
	await _action("R1")
	await _switch_during_game(lang)
	var counters: Dictionary = game._sounds.stats()
	game._sounds.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_check(game._sounds.stats().suspended,"background stops sound")
	game._sounds.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_check(not game._sounds.stats().suspended and game._sounds.stats().sounded==counters.sounded,
		"foreground does not repeat sound")
	_check(counters.haptic_calls.is_empty(),"no actual hardware pulses in desktop run")
	if not audible:
		for key in AUDIO:
			_check(counters.sounded.get(key,0)==0,"mute works on "+key)
	var last := _state()
	var volume: int = game.progress.volume
	game.queue_free()
	await _wait_ui()
	await _load_game()
	_check(game.progress.language==lang and Locale.lang==lang and game.progress.volume==volume and
		game._sounds.volume==volume and game._sounds.enabled==audible and game._sounds.vibration==vibration_expected and
		game.progress.large==reduced and game.progress.contrast==reduced and game.progress.reduced==reduced,
		"all preferences restored in a new scene")
	_check(game.progress.bought()==last.repairs and game.progress.balance()==last.balance and
		game.progress.completed==last.scores,"economy and scores survive settings and restart")
	game.queue_free()
	await _wait_ui()
	_check(Progress.erase_profile(profile)==OK,"cleanup isolated profile")
	if not sessions.is_empty():
		_check(trail==sessions[0].states,"same states as the normal run")
	sessions.append({"name":run_id,"states":trail,"audio":counters})
	print("Presentation ",run_id," / ",trail.size()," snapshots, ",errors.size()," cumulative errors")


func _run() -> void:
	if OS.has_feature("mobile") or DisplayServer.get_name()!="headless":
		quit(2)
		return
	root.size = Vector2i(360,640)
	await _wait_ui()
	_check(Engine.time_scale==1.0,"normal game clock")
	await _session("tr",false,true)
	await _session("en",true,true)
	await _session("en",false,false)
	await _session("tr",true,false)
	_check(Locale.missing.is_empty(),"no unresolved translations")
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(QA))
	var output := FileAccess.open(QA+"/presentation.json",FileAccess.WRITE)
	output.store_string(JSON.stringify({"clock":Engine.time_scale,"window":str(root.size),
		"method":"Godot headless, synthetic viewport touches, separate profiles, no accelerated game clock",
		"checks":checks,"sessions":sessions,"errors":errors,"passed":errors.is_empty()},"  "))
	output.close()
	print("Presentation ",checks," checks, ",errors.size()," failures")
	quit(0 if errors.is_empty() else 1)
