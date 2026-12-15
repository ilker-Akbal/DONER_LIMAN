extends SceneTree
## Run on an isolated profile. Only the response from the volume is simulated.
const Progress = preload("res://core/progress.gd")
const Locale = preload("res://core/locale.gd")

class Volume extends "res://core/progress.gd":
	var available := 0
	var queried := false

	func _available_for_save(directory: String) -> int:
		queried = directory==ProjectSettings.globalize_path(file_name).get_base_dir()
		return available


class IOSGame extends "res://main.gd":
	func _ios_settings() -> bool:
		return true


var checks := 0
var failures := 0


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	checks += 1
	if not ok:
		failures += 1
		printerr("FAIL ",message)


func _exercise(lang: String) -> void:
	var path := "user://space-%d-%s.cfg"%[OS.get_process_id(),lang]
	_check(Progress.erase_profile(path)==OK,"clear isolated profile")
	var p := Volume.new(path)
	p.language = lang
	p.large = true
	var text := p._encode(p.completed,{})
	p.available = text.length()
	_check(p.available<text.to_utf8_buffer().size() and not p.save() and p.queried,"UTF-8 byte threshold")
	_check(not FileAccess.file_exists(path+".tmp") and not FileAccess.file_exists(path),"no partial save")
	p.language = lang
	p.large = true
	p.available = text.to_utf8_buffer().size()
	_check(p.save() and p.space_issue.is_empty(),"exact fit")
	p.available = 100000
	for id in [1,2,3]:
		_check(p.finish(id,id),"first clear")
	var before := FileAccess.get_sha256(path)
	var backup := FileAccess.get_sha256(path+".bak")
	var file := FileAccess.open(path+".tmp",FileAccess.WRITE)
	file.store_string("previous staging sentinel")
	file.close()
	var game := IOSGame.new()
	game.save_path = path
	game.size = root.get_visible_rect().size
	root.add_child(game)
	await process_frame
	game.progress = p
	game.show_settings()
	for free in [1,0]:
		p.available = free
		var message := Locale.text("LOW_SPACE" if free else "CHECK_SPACE")
		game._toggle("fast")
		await process_frame
		var label := game._page.get_node("LinkStatus") as Label
		_check(label.text==message and label.get_visible_line_count()>=label.get_line_count() and not p.fast,"localized setting rollback")
		_check(not p.store_card("test",["R0"]) and p.cards.is_empty() and p.compasses()==4,"no debit")
		_check(not p.finish(4,1) and not p.completed.has("4"),"no clear on failure")
		_check(not p.finish(3,1) and p.completed["3"]==3,"no partial best")
		game._save_failed = true
		game._result()
		_check(game._page.get_node("Reward").text==message,"result warning")
		game.show_port()
		game._buy_repair(1)
		_check(p.bought()==0 and p.balance()==3 and game._page.get_node("Deficit").text==message,"repair rollback and warning")
		_check(FileAccess.get_sha256(path)==before and FileAccess.get_sha256(path+".bak")==backup,"main and backup preserved")
		_check(FileAccess.get_file_as_string(path+".tmp")=="previous staging sentinel","temp untouched")
		game.show_settings()
	p.available = 100000
	game._toggle("fast")
	_check(p.last_error==OK and p.space_issue.is_empty() and p.fast,"retry saved")
	_check(game._page.get_node("LinkStatus").text==Locale.text("LINK_INFO"),"warning cleared")
	_check(p.buy(1) and p.store_card("test",["R0"]),"retry repair and debit")
	var reopened := Progress.new(path)
	_check(reopened.bought()==1 and reopened.balance()==0 and reopened.compasses()==3 and reopened.fast,"reopen")
	game.queue_free()
	await process_frame
	_check(Progress.erase_profile(path)==OK,"cleanup")


func _run() -> void:
	await process_frame
	for lang in ["tr","en"]:
		await _exercise(lang)
	print("Save space TR/EN: ",checks," checks, ",failures," failures")
	quit(int(failures!=0))
