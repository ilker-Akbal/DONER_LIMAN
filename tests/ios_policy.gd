extends SceneTree
## Godot --headless --path . --resolution 600x800 --script res://tests/ios_policy.gd
## Exercise the actual settings, layout and touch handlers without launching a browser.
const Locale = preload("res://core/locale.gd")
const Progress = preload("res://core/progress.gd")
const Pill = preload("res://ui/pill.gd")

class IOSGame extends "res://main.gd":
	var opened: Array[String] = []
	var launch_result := OK

	func _ios_settings() -> bool:
		return true

	func _open_browser(url: String) -> Error:
		opened.append(url)
		return launch_result


var game: IOSGame
var failures := 0
var checks := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ",Locale.lang," ",message)


func _tap(id: String) -> void:
	var button := game._page.get_node_or_null(id) as Pill
	_check(button!=null and not button.disabled,"active button "+id)
	if not button:
		return
	for down in [true,false]:
		var event := InputEventScreenTouch.new()
		event.pressed = down
		event.position = button.get_global_rect().get_center()
		root.push_input(event,true)
	await process_frame
	await process_frame


func _layout() -> void:
	var controls: Array[Rect2] = []
	for item in game._page.get_children():
		if not (item is Pill or item is Label):
			continue
		var bounds: Rect2 = item.get_global_rect()
		_check(game._area.grow(1).encloses(bounds),"safe "+item.name)
		if item is Pill:
			_check(not item.accessibility_name.is_empty(),"accessible "+item.name)
			_check(game.Art.BLACK.get_string_size(item.caption,HORIZONTAL_ALIGNMENT_LEFT,-1,item.fs).x<=bounds.size.x-6,"caption fits "+item.name)
			for other in controls:
				_check(not bounds.intersects(other),"no overlap "+item.name)
			controls.append(bounds)
		elif item.name=="LinkStatus":
			_check(item.get_line_count()<=item.get_visible_line_count(),"status fits")


func _keyboard(id: String) -> void:
	var button := game._page.get_node(id) as Pill
	button.grab_focus()
	await process_frame
	_check(button.has_focus(),"keyboard focus "+id)
	for down in [true,false]:
		var event := InputEventKey.new()
		event.keycode = KEY_ENTER
		event.pressed = down
		root.push_input(event,true)
	await process_frame


func _exercise(lang: String, large: bool) -> void:
	var filename := "user://policy-%s-%s.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
	var profile := Progress.new(filename)
	profile.language = lang
	profile.large = large
	profile.contrast = large
	profile.sound = false
	_check(profile.save(),"isolated save")
	var digest := FileAccess.get_sha256(filename)
	game = IOSGame.new()
	game.save_path = filename
	game.size = root.get_visible_rect().size
	game.safe_rect = Rect2(6,32,388,700) if large else Rect2(0,16,500,765)
	root.add_child(game)
	await process_frame
	await _tap("Settings")
	_layout()
	_check(not game._page.has_node("Privacy") and not game._page.has_node("Supporter"),"no ad consent or store")
	var base := "https://ilker-akbal.github.io/doner-liman/"+lang+"/"
	var expected := {"Policy":base+"privacy/","Support":base+"support/"}
	var captions := {"Policy":"Gizlilik Politikası","Support":"Destek"} if lang=="tr" else {"Policy":"Privacy Policy","Support":"Support"}
	var status := game._page.get_node("LinkStatus") as Label
	_check(status.text==Locale.text("LINK_INFO"),"internet requirement")
	game._open_ios_link("unknown")
	_check(game.opened.is_empty(),"no implicit or unknown destination")
	for id in expected:
		var button := game._page.get_node(id) as Pill
		_check(button.caption==captions[id] and button.accessibility_name==captions[id],"localised "+id)
		_check(button.focus_mode==Control.FOCUS_ALL,"focusable "+id)
		game.opened.clear()
		game.launch_result = ERR_UNAVAILABLE
		await _tap(id)
		_check(status.text==Locale.text("LINK_ERROR"),"browser failure shown")
		_layout()
		game.launch_result = OK
		await _keyboard(id)
		_check(game.opened==[expected[id],expected[id]],"tap and keyboard open exact "+id)
		_check(status.text==Locale.text("LINK_INFO"),"browser retry")
		game._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
		game._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
		await process_frame
		_check(game.screen=="settings" and Locale.lang==lang and game.opened.size()==2,"return from browser")
	_check(FileAccess.get_sha256(filename)==digest,"save after browser return")
	await _tap("Back")
	_check(game.screen=="menu","back to menu")
	game.start_level(23)
	await process_frame
	var before := game.state
	await _tap("Settings")
	await _tap("Policy")
	game._notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	game._notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	game._relayout()
	await process_frame
	_check(game.screen=="settings" and game.opened.back()==expected.Policy,"return and relayout")
	await _tap("Back")
	_check(game.screen=="game" and game.state==before and game.moves==0,"back to same puzzle")
	game.show_menu()
	await process_frame
	_check(FileAccess.get_sha256(filename)==digest and game.progress.compasses()==3,"no save or economy change")
	_check(game.progress.grant_supporter("policy test".sha256_text()),"legacy theme fixture")
	await _tap("Settings")
	_check(game._page.has_node("Supporter") and game._page.has_node("Policy") and game._page.has_node("Support"),"legacy theme and links")
	_layout()
	game.queue_free()
	await process_frame
	_check(Progress.erase_profile(filename)==OK,"cleanup")


func _run() -> void:
	await process_frame
	for lang in ["tr","en"]:
		for large in [false,true]:
			await _exercise(lang,large)
	_check(Locale.missing.is_empty(),"all translations resolved")
	print("iOS policy TR/EN ",checks," checks, ",failures," failures")
	quit(0 if failures==0 else 1)
