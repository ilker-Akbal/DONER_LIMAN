extends SceneTree
## Run both phases via tests/run.ps1. Never use the player's save for tests.

const Rules = preload("res://core/rules.gd")
const Solver = preload("res://core/solver.gd")
const Progress = preload("res://core/progress.gd")
const Art = preload("res://ui/art.gd")
const Manifest = preload("res://ui/manifest.gd")
const Locale = preload("res://core/locale.gd")

var game
var failures := 0
var checks := 0
var viewport_bounds: Rect2
var pixel_scale: float
var smallest_spacing := INF
var smallest_diameter := INF
var nearest_margin := INF


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, description: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ", description)


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 3 or args[0] not in ["write", "read", "quick"] or args[2].length() != 32 or not args[2].is_valid_hex_number():
		printerr("Run tests/run.ps1 to pass an isolated save identifier.")
		quit(2)
		return
	var save_path := "user://test-%s.cfg" % args[2]
	var writing := args[0] != "read"
	if FileAccess.file_exists(save_path) == writing:
		printerr("Unexpected test save state before ", args[0])
		quit(2)
		return
	var width := args[1].get_slice("x", 0).to_int()
	var height := args[1].get_slice("x", 1).to_int()
	# Headless Godot starts with a dummy 64x64 window even with --resolution.
	root.size = Vector2i(width, height)
	await process_frame
	viewport_bounds = root.get_visible_rect()
	pixel_scale = root.size.x / viewport_bounds.size.x
	_check(root.size == Vector2i(width, height), "physical viewport")
	_check(absf(viewport_bounds.size.y * pixel_scale - height) < 2.0, "portrait aspect")
	print("Window ", root.size, ", canvas ", viewport_bounds.size)
	_check_rules()
	await _check_legacy_save("user://legacy-%s.cfg" % args[2])
	game = load("res://main.tscn").instantiate()
	game.save_path = save_path
	root.add_child(game)
	if writing:
		game.set_language("tr")
	await _settle()
	_check(game.screen == "menu", "initial menu")
	_check(Locale.lang=="tr" and game.progress.language=="tr","language retained across startup")
	_check(game.levels.size() == 162, "162 playable levels")
	_check(game.progress.completed.size() == (0 if writing else 162), "completed level count on app launch")
	_check(game.progress.balance()==(0 if writing else 162) and game.progress.bought()==0,
		"restored first-clear receipts without mandatory repairs")
	_check(game.progress.compasses()==(3 if writing else 57) and game.progress.cards.is_empty() and
		game.progress.ad_rewards.is_empty(),"starter and milestone compasses survive relaunch")
	if not writing:
		for level in game.levels:
			_check(game.progress.completed.get(str(int(level.id))) == level.solution.size(), "restored score %d" % level.id)
		print("Checked 162 saved scores, 162 parts and 57 compasses after relaunch")
	_measure_screen()
	_press("Settings")
	await _settle()
	_check(game.screen == "settings", "settings navigation")
	_measure_screen()
	_check(game.progress.sound == writing, "sound preference on launch")
	if writing:
		_press("Toggle0")
		await _settle()
		_check(not game.progress.sound, "sound toggle")
	_press("Back")
	await _settle()
	_press("Levels")
	await _settle()
	_check(game.screen == "levels", "level picker navigation")
	_measure_screen()
	for page in 9:
		_press("Page%d" % (page+1))
		await _settle()
		_check(game._level_page==page,"selected page %d"%(page+1))
		_measure_screen()
		for j in 18:
			var id := page*18+j+1
			_press("Level%d" % id)
			await _settle()
			_check(game.screen=="game" and game.state==game.rules.initial and game._index==id-1,"level %d reachable" % id)
			_press("Back")
			await _settle()
	_press("Back")
	await _settle()
	_press("Play")
	await _settle()
	_check(game.screen == ("game" if writing else "levels"), "play or replay")
	var old_spacing := INF
	for index in game.levels.size():
		await _open_level(index)
		_measure_screen()
		_measure_board(index + 1)
		if index==53:
			old_spacing = smallest_spacing
		if index==107:
			_check(smallest_spacing+.01>=old_spacing,"legacy levels preserve minimum control spacing")
			old_spacing = smallest_spacing
	_check(smallest_spacing+.01>=old_spacing,"new levels preserve minimum control spacing")
	print("Smallest center-to-center spacing: %.1f px" % smallest_spacing)
	print("Smallest hit diameter: %.2f px. Minimum empty gap: %.2f px" % [smallest_diameter,nearest_margin])
	_check(nearest_margin>0,"no touch target discs overlap")
	# These unrelated scenarios exercise more undos than the starter grant.
	# Only the isolated test profile receives extra inventory.
	game.progress.wallet.undo = 16
	await _check_input()
	await _check_orders()
	await _check_capacity()
	if args[0]=="quick":
		game.queue_free()
		await _settle()
		Progress.erase_profile(save_path)
		print("Quick regression ",checks," checks, ",failures," failures")
		quit(int(failures>0))
		return
	if writing:
		await _replay_solutions()
		_check(game.progress.completed.size()==162 and game.progress.balance()==162,
			"162 real scene wins fund all repairs")
		_check(game.progress.compasses()==57 and game.progress.ad_rewards.is_empty() and
			game.progress.cards.is_empty(),"all solutions playable without hints or ads")
		_check(FileAccess.file_exists(save_path), "save on disk")
	else:
		await _open_level(0)
		_tap_action("R0", true)
		await _idle()
		_check(game.screen == "result", "level result")
		_measure_screen()
		await _finish_harbor(save_path)
	game.queue_free()
	await _settle()
	if not writing:
		_check(Progress.erase_profile(save_path)==OK, "test save cleanup")
	print(checks, " checks, ", failures, " failures")
	if failures == 0:
		print("PASS ", args[0], " ", args[1])
	quit(0 if failures == 0 else 1)


# No seeded scores here. Spend only what the first process earned on the board.
func _finish_harbor(path: String) -> void:
	await _press("Port")
	await _settle()
	var record := {"earned":game.progress.balance(),"compasses":game.progress.compasses(),
		"ad_rewards":game.progress.ad_rewards.size(),"cards":game.progress.cards.size(),"repairs":[]}
	var remaining := 162
	for id in range(1,13):
		if game.screen!="port" or game.progress.bought()!=id-1:
			_check(false,"unavailable repair %d"%id)
			return
		_press("Repair")
		await _settle()
		remaining -= int(game.progress.repairs[id-1].cost)
		var restored := Progress.new(path)
		_check(restored.bought()==id and restored.balance()==remaining,"persistent purchase %d"%id)
		_check(restored.completed==game.progress.completed and restored.completed.size()==162,"scores retained")
		_check(restored.compasses()==57,"no compass spent on harbor")
		if id==9:
			_check(remaining==54 and game._port.stage==9,"main harbor restored with 54 optional parts left")
		record.repairs.append({"id":id,"saved_balance":restored.balance(),"saved_scores":restored.completed.size(),
			"compasses":restored.compasses()})
		await create_timer(.6).timeout
	_check(remaining==0 and game._port.stage==12 and not game.find_child("Repair",true,false),"restored harbor with earned parts")
	var dir := "res://build/qa/v0.6.0"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var output := FileAccess.open(dir+"/campaign.json",FileAccess.WRITE)
	output.store_string(JSON.stringify(record,"  "))
	output.close()
	print("Spent 162 earned parts on twelve repairs and checked each on disk")


func _check_legacy_save(path: String) -> void:
	# The exact on-disk 0.1.0 ConfigFile keys. Also exercise the app's
	# default page, selection and continuation on the boundary at 18.
	var cfg := ConfigFile.new()
	cfg.set_value("preferences","sound",false)
	cfg.set_value("preferences","fast",true)
	for id in range(1,19):
		cfg.set_value("completed",str(id),id+4)
	_check(cfg.save(path)==OK,"legacy fixture saved")
	game = load("res://main.tscn").instantiate()
	game.save_path = path
	root.add_child(game)
	await _settle()
	_check(game.progress.fast and not game.progress.sound,"legacy settings")
	_check(game.progress.balance()==18 and game.progress.compasses()==9,"legacy receipts follow real wins")
	_press("Play")
	await _settle()
	_check(game.screen=="game" and game._index==18,"continue at first ordered level")
	game.progress.finish(18,40)
	game.progress.finish(19,4)
	game.queue_free()
	await _settle()
	var loaded := Progress.new(path)
	for id in range(1,19):
		_check(loaded.completed.get(str(id))==id+4,"legacy best %d preserved"%id)
	_check(loaded.fast and not loaded.sound and loaded.completed.get("19")==4,"old settings coexist with new result")
	_check(loaded.balance()==19 and loaded.compasses()==9,"new result only credits one extra part")
	_check(Progress.erase_profile(path)==OK,"legacy test cleanup")


func _check_rules() -> void:
	var levels = JSON.parse_string(FileAccess.get_file_as_string("res://levels/levels.json"))
	var blocked := Rules.new(levels[3])
	var rotation := Rules.new(levels[2])
	for test in [[blocked, "T2", "occupied"], [blocked, "T4", "wrong_way"],
			[rotation, "T0", "empty"], [Rules.new(levels[0]), "T0", "no_bridge"]]:
		var before: String = test[0].initial
		var result: Dictionary = test[0].apply(before, test[1])
		_check(not result.ok and result.reason == test[2], test[2])
		_check(result.state == before and result.deliveries.is_empty(), "%s must be atomic" % test[2])
	var spin := rotation.initial
	for expected in ["--A-----", "---A----", "A-------", "-A------"]:
		var move := rotation.apply(spin, "R0")
		spin = move.state
		_check(move.ok and move.deliveries.is_empty() and spin == expected, "quarter turn")
	_check(spin == rotation.initial, "four turns restore initial state")
	var solver := Solver.new(blocked, blocked.initial, 1)
	while solver.status == "searching":
		solver.step()
	_check(solver.status == "unknown", "budget must not prove a dead end")
	var double := Rules.new(levels[1])
	var both := double.apply(double.apply(double.initial, "R0").state, "R0")
	_check(double.won(both.state) and both.deliveries.size() == 2, "two deliveries in one turn")


func _replay_solutions() -> void:
	# Real-time input tests run separately. Speed up the game's clock only
	# during long replays, still waiting for each animation to settle.
	Engine.time_scale = 16.0
	var count := 0
	for index in game.levels.size():
		await _open_level(index)
		var expected: String = game.state
		var before: int = game.progress.balance()
		var first: bool = not game.progress.completed.has(str(index+1))
		var moves := 0
		for action in game.levels[index].solution:
			expected = game.rules.apply(expected, action).state
			# Alternate center clicks with off-center synthetic touches in eight directions.
			var offset := Vector2.RIGHT.rotated(floori(count/2.0)%8*PI/4.0)*10.0/pixel_scale
			_tap_action(action, count % 2 == 0, offset if count%2==0 else Vector2.ZERO)
			await _idle()
			moves += 1
			count += 1
			if not game.rules.won(expected):
				_expect(expected, moves)
		_check(game.screen == "result", "result %d" % (index + 1))
		_check(game.progress.completed.get(str(index + 1)) == moves, "saved move count %d" % (index + 1))
		_check(game._first_reward==first and game.progress.balance()==before+int(first),
			"correct first-clear reward %d"%(index+1))
		_check(game.progress.compasses()==3+floori(game.progress.completed.size()/3.0),
			"correct unique clear milestone %d"%(index+1))
		if index==107:
			_check(game.progress.compasses()==39 and game.progress.balance()==108,
				"first 108 levels retain all milestone rewards")
		_measure_screen()
	Engine.time_scale = 1.0
	print("Replayed ", count, " moves through the viewport with alternating touch/mouse events")


func _settle() -> void:
	await process_frame
	await process_frame


func _idle() -> void:
	var deadline := Time.get_ticks_msec() + 2500
	await _settle()
	while game.busy and Time.get_ticks_msec() < deadline:
		await process_frame
	await _settle()
	_check(not game.busy, "animation finished")


func _open_level(index: int) -> void:
	game.start_level(index)
	await _settle()
	_check(game.screen == "game", "gameplay %d" % (index + 1))
	_expect(game.rules.initial, 0)


func _expect(expected: String, moves: int) -> void:
	_check(game.state == expected and game.moves == moves,
		"model expected %s in %d, got %s in %d" % [expected, moves, game.state, game.moves])
	_check(game.board.display_state == expected, "visual state expected %s, got %s" % [expected, game.board.display_state])
	if game.manifest:
		_check(game.manifest.displayed==expected,"orders follow board after settlement")


func _measure_screen() -> void:
	var buttons: Array[Rect2] = []
	for node in game.find_children("*", "Control", true, false):
		if not node.is_visible_in_tree() or not (node is BaseButton or node is Label):
			continue
		var rect: Rect2 = node.get_global_rect()
		_check(viewport_bounds.grow(1).encloses(rect), "%s %s bounds %s" % [game.screen, node.name, rect])
		if node is BaseButton:
			_check(minf(rect.size.x, rect.size.y) * pixel_scale >= 24, "%s button size" % node.name)
			for other in buttons:
				_check(not rect.intersects(other), "%s button overlap" % node.name)
			buttons.append(rect)
		elif node is Label:
			_check(node.get_visible_line_count() >= node.get_line_count(), "%s clipped lines: %s" % [node.name, node.text])


func _measure_board(level_id: int) -> void:
	var board: Control = game.board
	var bounds := Rect2(Vector2.ZERO, board.size).grow(1)
	_check(viewport_bounds.grow(1).encloses(board.get_global_rect()), "board bounds %d" % level_id)
	var targets := {}
	for p in game.rules.platform_count:
		var center: Vector2 = board.center(p)
		var radius: Vector2 = Vector2.ONE * board.unit * 0.395
		_check(bounds.encloses(Rect2(center - radius, 2 * radius)), "platform %d on %d" % [p, level_id])
		targets["R%d" % p] = center
		for side in 4:
			var s: int = p * 4 + side
			targets["T%d" % s] = board.slot(s)
	var ships: Array[Rect2] = []
	for s in game.rules.goals:
		var extent := Vector2(0.18, 0.125) if s % 2 == 0 else Vector2(0.125, 0.18)
		extent *= board.unit
		var hull := Rect2(board.ship(s) - extent, 2 * extent)
		if game.manifest:
			var ring: Vector2 = Vector2.ONE*board.number_radius()
			hull = hull.merge(Rect2(board.ship_number(s)-ring,2*ring))
		_check(bounds.encloses(hull), "ship %d on %d" % [s, level_id])
		for other in ships:
			_check(not hull.intersects(other),"ships overlap %d"%level_id)
		ships.append(hull)
		for p in game.rules.platform_count:
			var closest: Vector2 = board.center(p).clamp(hull.position,hull.end)
			_check(closest.distance_to(board.center(p))>=.392*board.unit,"ship clips deck %d"%level_id)
	if game.manifest:
		_measure_manifest(level_id)
	var diameter: float = 2.0*board.hit_radius()*pixel_scale
	smallest_diameter = minf(smallest_diameter,diameter)
	for action in targets:
		var pos: Vector2 = targets[action]
		for other in targets:
			if other != action:
				var spacing := pos.distance_to(targets[other])*pixel_scale
				smallest_spacing = minf(smallest_spacing,spacing)
				nearest_margin = minf(nearest_margin,spacing-diameter)
		_check(board.hit_at(pos) == action, "%d target %s" % [level_id, action])
		for k in 8:
			var offset := Vector2.RIGHT.rotated(k * PI / 4.0) * 10.0 / pixel_scale
			_check(board.hit_at(pos + offset) == action, "%d tap margin %s" % [level_id, action])


func _measure_manifest(level_id: int) -> void:
	var m: Manifest = game.manifest
	var rect := m.get_global_rect()
	_check(viewport_bounds.encloses(rect) and not rect.intersects(game.board.get_global_rect()),"strip bounds %d"%level_id)
	_check(not rect.intersects(game.find_child("Lesson",true,false).get_global_rect()),"no overlap with lesson %d"%level_id)
	for i in m.slots.size():
		var card := m.card(i)
		var order: String = game.rules.goals[m.slots[i]]
		var r := m.radius(i)
		var last_right := card.position.x+(39.0 if m.slots.size()==1 else 24.7)
		for j in order.length():
			var center := m.point(i,j)
			var icon := Rect2(center-Vector2.ONE*(r+3),Vector2.ONE*2*(r+3))
			_check(card.grow(.1).encloses(icon) and icon.position.x>=last_right,"queue positions %d/%d"%[level_id,i])
			last_right = icon.end.x
		var pos := m.label_position(i)
		var fs := 17 if m.slots.size()==1 else 14
		var width := card.size.x*.44 if m.slots.size()==1 else card.size.x-10
		for label in [m.caption(i),Locale.text("SHIP_WAIT"),Locale.text("SHIP_WRONG"),
				Locale.text("SHIP_NEXT_D"),Locale.text("SHIP_COMPLETE")]:
			var font_size := fs
			while Art.BOLD.get_string_size(label,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size).x>width and font_size>11:
				font_size-=1
			var text_size := Art.BOLD.get_string_size(label,HORIZONTAL_ALIGNMENT_LEFT,-1,font_size)
			var text_bounds := Rect2(pos-text_size*.5,text_size)
			_check(card.encloses(text_bounds),"alert bounds %d: %s"%[level_id,label])
			_check(text_bounds.position.x>=last_right or text_bounds.position.y>=m.point(i,0).y+r+3,"queue caption overlap %d"%level_id)


# Send events through Godot's viewport picking, including a release per press.
func _tap(pos: Vector2, touch: bool) -> void:
	for pressed in [true, false]:
		if touch:
			var event := InputEventScreenTouch.new()
			event.index = 0
			event.position = pos
			event.pressed = pressed
			root.push_input(event, true)
		else:
			var event := InputEventMouseButton.new()
			event.device = 0
			event.button_index = MOUSE_BUTTON_LEFT
			event.button_mask = MOUSE_BUTTON_MASK_LEFT if pressed else 0
			event.position = pos
			event.global_position = pos
			event.pressed = pressed
			root.push_input(event, true)


func _press(button_name: String) -> void:
	var button = game.find_child(button_name, true, false)
	if not button or not button.is_visible_in_tree():
		_check(false, "missing visible button %s" % button_name)
		return
	_tap(button.get_global_rect().get_center(), false)


func _tap_action(action: String, touch: bool, offset := Vector2.ZERO) -> void:
	var index := action.substr(1).to_int()
	var board = game.board
	var pos: Vector2 = board.center(index) if action.begins_with("R") else board.slot(index)
	_tap(board.get_global_transform() * (pos+offset), touch)


func _check_input() -> void:
	await _open_level(3)
	for action in ["T2", "T4"]:
		_tap_action(action, true)
		await _idle()
		_expect("--A-B---", 0)
	_tap_action("R1", false)
	# In 0.5 delivery overlaps the last part of the turn, with no extra lock.
	var deadline := Time.get_ticks_msec()+2500
	while game.busy and game.board._time<game.board._move_duration*.72 and Time.get_ticks_msec()<deadline:
		await process_frame
	_check(game.busy, "delivery animated")
	# Inputs sent during the delivery must not cancel or repeat the turn.
	_tap_action("T2", true)
	game.undo()
	game.restart()
	await _idle()
	_expect("--A-----", 1)
	_press("Undo")
	await _idle()
	_expect("--A-B---", 0)
	await _open_level(2)
	_tap_action("T1", true)
	_check(game.busy, "transfer animated")
	for i in 6:
		_tap_action("T1", i % 2 == 0)
		_tap_action("R1", i % 2 == 1)
	_press("Undo")
	_press("Restart")
	game.undo()
	game.restart()
	await _idle()
	_expect("-------A", 1)
	_press("Undo")
	await _idle()
	_expect("-A------", 0)
	_tap_action("R0", false)
	_check(game.busy, "rotation animated")
	for i in 6:
		_tap_action("R0", i % 2 == 0)
	await _idle()
	_expect("--A-----", 1)
	_tap_action("T2", true)
	await _idle()
	_expect("--A-----", 1)
	var left: int = game.progress.wallet.undo
	_check(game._undo.disabled,"pure rotation is not a paid step")
	game.undo()
	await _idle()
	_expect("--A-----", 1)
	_check(left==game.progress.wallet.undo,"pure rotation preserves charges")
	await _open_level(4)
	_tap_action("T7", false)
	await _idle()
	_tap_action("R0", true)
	await _idle()
	_expect("--A--B--", 2)
	_press("Restart")
	await _idle()
	_expect("-----B-A", 0)
	game.undo()
	await _idle()
	_expect("-----B-A", 0)
	await _check_double_undo()
	await _check_dead_end()
	await _open_level(17)
	var expected: String = game.state
	var count := 0
	for action in ["R0", "T2", "T9"]:
		expected = game.rules.apply(expected, action).state
		_tap_action(action, true)
		await _idle()
		count += 1
		_expect(expected, count)
	# The final turn is reversible too, even after switching to the result screen.
	await _open_level(1)
	_tap_action("R0", false)
	await _idle()
	_expect("-AB-", 1)
	_tap_action("R0", true)
	await _idle()
	_check(game.screen == "result", "double delivery win")
	var balance: int = game.progress.balance()
	var compasses: int = game.progress.compasses()
	game._settled()
	_check(game.progress.balance()==balance and game.progress.compasses()==compasses,"duplicate settlement gives no reward")
	_press("Undo")
	await _idle()
	_check(game.screen == "game", "undo after win")
	_expect("-AB-", 1)
	_check(game.progress.balance()==balance and game.progress.compasses()==compasses,"undo does not revoke the first win")
	_tap_action("R0",true)
	await _idle()
	_check(game.screen=="result" and game.progress.balance()==balance and game.progress.compasses()==compasses and not game._first_reward,
		"re-winning after undo gives no second reward")


func _check_double_undo() -> void:
	# Keep a third crate in play so the two deliveries can be undone in-game.
	var original: Dictionary = game.levels[2]
	var sample := original.duplicate(true)
	sample.start = "--AB-C--"
	sample.goals = [[3, "A"], [0, "B"], [6, "C"]]
	sample.solution = ["R0", "R1"]
	game.levels[2] = sample
	await _open_level(2)
	_tap_action("R0", true)
	await _idle()
	_expect("-----C--", 1)
	_press("Undo")
	await _idle()
	_expect("--AB-C--", 0)
	game.levels[2] = original


func _check_dead_end() -> void:
	# In level 7 a one-way crossing takes the fish away from its only ship.
	await _open_level(6)
	_tap_action("T2", true)
	await _idle()
	_expect("-A-B----C---", 1)
	var lesson = game.find_child("Lesson", true, false)
	_check(lesson != null and lesson.is_visible_in_tree() and lesson.text.contains("Çıkmaz"), "dead-end warning")
	_press("Undo")
	await _idle()
	_expect("-ACB--------", 0)
	_tap_action("T2", false)
	await _idle()
	_press("Restart")
	await _idle()
	_expect("-ACB--------", 0)


func _check_orders() -> void:
	await _open_level(18)
	_check(game.manifest.caption(0)=="Sırası gelmedi","early cargo message")
	_tap_action("T1",true)
	await _settle()
	_expect("AB--0",0)
	_check(game._lesson.text.contains("Sırası gelmedi"),"early tap gives reason")
	_tap_action("R0",true)
	for i in 6:
		_tap_action("R0",i%2==0)
	game.undo()
	game.restart()
	await _idle()
	_expect("--B-1",1)
	_check(game.rules.current(game.state,1)=="B" and not game.rules.won(game.state),"advance exactly one")
	_press("Undo")
	await _idle()
	_expect("AB--0",0)
	await _open_level(19)
	_tap_action("T1",false)
	await _idle()
	_tap_action("R1",true)
	await _idle()
	_expect("----A-B-0",2)
	_check(game.manifest.caption(0)=="Sırası gelmedi","early arrival after rotation")
	# A search budget hit is not a proof. Exercise the real status handler.
	game._solver = Solver.new(game.rules,game.state,0)
	game._process(0.0)
	_check(game._solver.status=="unknown" and not game._lesson.text.contains("Çıkmaz"),"budget does not trigger a warning")
	_check(game._lesson.text.contains(Locale.text("UNSURE")),"unknown is distinguished from a proven dead end")
	_expect("----A-B-0",2)
	await _open_level(23)
	_check(game.manifest.caption(0)=="Sırası gelmedi" and game.manifest.caption(1)=="Yanlış hedef","different rejection indicators")
	_tap_action("T6",true)
	await _settle()
	_check(game._lesson.text.contains("Yanlış hedef"),"wrong ship tap")
	_tap_action("R1",true)
	await _idle()
	_expect("-C---C-D11",1)
	_check(game.rules.remaining(game.state,4)=="DC" and game.rules.remaining(game.state,6)=="C","both ships accepted one")
	_tap_action("R1",false)
	await _idle()
	_expect("-C------22",2)
	_check(game.manifest.caption(1)=="Tamamlandı" and game.rules.current(game.state,4)=="C","only second ship completed")
	_press("Undo")
	await _idle()
	_expect("-C---C-D11",1)
	_check(game.rules.current(game.state,6)=="C" and game.rules.current(game.state,4)=="D","undo restores both queue heads")
	_press("Restart")
	await _idle()
	_expect("-C--CBDA00",0)
	for action in ["R1","R1","T1","R1"]:
		_tap_action(action,true)
		await _idle()
	_check(game.screen=="result" and game.state=="--------32" and game.rules.won(game.state),"final delivery wins")
	_press("Undo")
	await _idle()
	_expect("-------C22",3)
	_check(not game.rules.won(game.state),"undo at result restores pending final order")


func _check_capacity() -> void:
	# Two variants: a completely sealed sink and an open network where
	# accessible placements have to be exhausted. The UI must agree with both.
	for id in [29,33]:
		await _open_level(id-1)
		var decision: Dictionary = game.levels[id-1].decision
		for a in decision.prefix:
			_tap_action(a,true)
			await _idle()
		var original: String = game.state
		var count: int = game.moves
		_tap_action(decision.bad,true)
		await _idle()
		var deadline := Time.get_ticks_msec()+3000
		while game._solver.status=="searching" and Time.get_ticks_msec()<deadline:
			await process_frame
		_check(game._solver.status=="impossible" and game._lesson.text.contains("Çıkmaz"),"order-dependent dead end %d"%id)
		_press("Undo")
		await _idle()
		_expect(original,count)
		_tap_action(decision.good,true)
		await _idle()
		_check(game.moves==count+1 and not game._lesson.text.contains("Çıkmaz"),"good capacity branch %d"%id)
