extends Control
const Rules = preload("res://core/rules.gd")
const Solver = preload("res://core/solver.gd")
const Progress = preload("res://core/progress.gd")
const Art = preload("res://ui/art.gd")
const Harbor = preload("res://ui/harbor.gd")
const Pill = preload("res://ui/pill.gd")
const Board = preload("res://ui/board.gd")
const Chimes = preload("res://ui/chimes.gd")
const Manifest = preload("res://ui/manifest.gd")
const Port = preload("res://ui/port.gd")
const Locale = preload("res://core/locale.gd")
const Timing = preload("res://core/timing.gd")
const Hints = preload("res://core/hints.gd")
const Services = preload("res://core/services.gd")
const E = preload("res://core/economy.gd")
const Commerce = preload("res://core/commerce.gd")
const Market = preload("res://ui/market.gd")
const PAGE_SIZE := 18
var commerce := Commerce.new()
var market := Market.new()
var _actions: Array[String] = []
var _meaningful: Array[int] = []
var _turn_id := 0
var _rescue_count := 0
var _rescue_check: Solver
var _interstitial_due := false
var _transition := Callable()
var _lost := false
var _refresh_pending := false
# Only fixed HTTPS destinations. Saves and translations cannot override them.
const IOS_LINKS := {
	"tr": {
		"privacy":"https://ilker-akbal.github.io/doner-liman/tr/privacy/",
		"support":"https://ilker-akbal.github.io/doner-liman/tr/support/",
	},
	"en": {
		"privacy":"https://ilker-akbal.github.io/doner-liman/en/privacy/",
		"support":"https://ilker-akbal.github.io/doner-liman/en/support/",
	},
}

var hints := Hints.new()
var services: Services
var _hint_visible := false
var _hint_msg := ""
var _steps := []
var _hint_button: Pill
var _watching_save := false
var _preview_evening := true

var levels: Array
var save_path := "user://liman.cfg"
var progress: Progress
var screen := "menu"
var state := ""
var moves: int:
	get: return _history.size()
var busy := false
var board: Board
var manifest: Manifest
var rules: Rules
var _index := 0
var _level_page := 0
var _history: Array[String] = []
var _solver: Solver
var _water: Harbor
var _sounds: Chimes
var _page: Control
var _area := Rect2()
var _lesson: Label
var _moves_label: Label
var _undo: Pill
var _restart: Pill
var _back: Pill
var _lesson_card: Panel
var _pending_resize := false
var timing := Timing.new()
var safe_rect := Rect2() # Optional in-canvas insets for integration tests.
var _deliveries := 0
var _event := 0
var _settings_from := "menu"
var _config_error := false
var _gear: Pill
var _guide_index := 0
var _feedback := ""
var _first_reward := false
var _save_failed := false
var _preview := false
var _repair_until := 0
var _purchase_error := false
var _port: Port


var _layout_key := []
var menu_drawn := false
var first_frame := false


func _enter_tree() -> void:
	print("DL_BOOT start ",Time.get_ticks_msec())
	if OS.has_feature("ios"):
		OS.low_processor_usage_mode = false


func _menu_draw() -> void:
	if menu_drawn or screen!="menu" or not _area.has_area() or not _page.has_node("Play"):
		return
	menu_drawn = true
	print("DL_BOOT menu_draw ",Time.get_ticks_msec())
	RenderingServer.frame_post_draw.connect(_presented,CONNECT_ONE_SHOT)


func _presented() -> void:
	first_frame = true
	print("DL_BOOT usable_frame ",Time.get_ticks_msec())
	_start_services.call_deferred()


func _start_services() -> void:
	if not is_inside_tree():
		return
	timing.mark("audio_start")
	if not _sounds.is_inside_tree():
		add_child(_sounds)
	timing.mark("audio_end")
	timing.mark("service_start")
	services.setup(progress)
	timing.mark("service_end")
	services.changed.connect(_services_changed)
	commerce.begin()


func _ready() -> void:
	timing.mark("ready_start")
	auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
	var smoke := OS.get_name()=="Windows" and OS.get_cmdline_user_args().has("--smoke-test")
	if smoke:
		save_path = "user://smoke-%d-%d.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
	Locale.install()
	timing.mark("data_start")
	levels = JSON.parse_string(FileAccess.get_file_as_string("res://levels/levels.json"))
	timing.mark("data_end")
	progress = Progress.new(save_path)
	commerce.setup(progress)
	add_child(commerce)
	market.bind_game(self)
	commerce.changed.connect(_commerce_changed)
	commerce.rescued.connect(_rescue)
	services = Services.new()
	add_child(services)
	_level_page = floori(maxi(_first_open(),0)/float(PAGE_SIZE))
	_water = Harbor.new()
	add_child(_water)
	_water.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_sounds = Chimes.new()
	_configure()
	if DisplayServer.get_name()=="headless":
		_start_services()
	else:
		draw.connect(_menu_draw)
	get_tree().quit_on_go_back = false
	resized.connect(_on_resize)
	show_menu()
	timing.mark("ready_end")
	print("DL_BOOT scene_ready ",Time.get_ticks_msec())
	if smoke:
		_smoke_test.call_deferred()


# Windows release templates cannot be assumed to accept an external --script.
# Exercise the actual packaged scene without reading or writing the player profile.
func _smoke_test() -> void:
	var ok := levels.size()==162 and progress.repairs.size()==12
	var isolated := services.get_child_count()==0 and not ResourceLoader.has_cached("res://core/native_bridge.gd")
	isolated = isolated and not services.can_watch and not services.can_privacy and not services.can_buy and not services.can_restore
	print("SMOKE offline services ",isolated)
	ok = ok and isolated
	for target in ["menu","game","port"]:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var ready: bool = screen==target and _page.is_visible_in_tree()
		if target=="menu":
			ready = ready and _page.has_node("Play") and _page.has_node("Port")
		elif target=="game":
			ready = ready and _page.has_node("Board") and rules.consistent(state)
		else:
			ready = ready and _page.has_node("Seafront") and _page.has_node("Repair")
		print("SMOKE ",target," ",ready," ",get_viewport_rect().size)
		ok = ok and ready
		if target=="menu":
			start_level(levels.size()-1)
		elif target=="game":
			show_menu()
			_page.get_node("Port").pressed.emit()
	get_tree().quit(0 if ok else 1)


func _configure() -> void:
	Locale.select(progress.language if progress.language!="" else OS.get_locale())
	_sounds.configure(progress)
	_water.theme_id = progress.wallet.sea
	_water.evening = progress.evening and services.owned()
	_water.queue_redraw()


func set_language(lang: String) -> void:
	progress.language = Locale.choose(lang)
	_save_options()
	_relayout()


func _save_options() -> void:
	timing.mark("save_start")
	if OS.has_feature("android"):
		_config_error = not progress.save_preferences_async()
		if not _watching_save:
			_watch_save()
	else:
		_config_error = not progress.save()
	timing.mark("save_end")
	_configure()


func _watch_save() -> void:
	_watching_save = true
	while progress.writing() and is_inside_tree():
		await get_tree().process_frame
	_watching_save = false
	if not progress.finish_write() and is_inside_tree():
		_config_error = true
		_configure()
		_relayout()


func _exit_tree() -> void:
	if is_instance_valid(_sounds) and not _sounds.is_inside_tree():
		_sounds.free()
	if progress:
		progress.finish_write()


func _t(key: String, args: Dictionary={}) -> String:
	return Locale.text(key,args)


func _save_message(fallback: String) -> String:
	if progress.last_error==ERR_FILE_CANT_WRITE and not progress.space_issue.is_empty():
		return _t(progress.space_issue)
	return _t(fallback)


func _amount(key: String, n: int) -> String:
	return _t(key+"_ONE" if n==1 else ("PARTS" if key=="PART" else key),{"n":n})


func _font(fs: int) -> int:
	return roundi(fs*1.25) if progress.large else fs


func _on_resize() -> void:
	if not _pending_resize:
		_pending_resize = true
		_relayout.call_deferred()


func _relayout() -> void:
	_pending_resize = false
	if busy:
		_pending_resize = true
		return
	match screen:
		"market","boost","confirm": market.render()
		"menu": show_menu()
		"levels": show_levels()
		"settings": show_settings()
		"guide": show_guide()
		"hint": show_hint()
		"privacy": show_privacy()
		"supporter": show_supporter(false)
		"game": _game()
		"result": _result()
		"port": _port_page()


func _wake_surface() -> void:
	if not is_inside_tree() or not is_instance_valid(_water):
		return
	queue_redraw()
	_water.queue_redraw()
	if _page:
		_page.queue_redraw()
	if size.x>0 and size.y>0 and _layout_key!=_geometry():
		_on_resize()


func _geometry() -> Array:
	return [size,get_window().size,DisplayServer.get_display_safe_area() if OS.has_feature("mobile") else safe_rect]


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_APPLICATION_RESUMED:
			print("DL_BOOT ", "focus" if what==NOTIFICATION_APPLICATION_FOCUS_IN else "resume"," ",Time.get_ticks_msec())
			if is_inside_tree():
				_wake_surface.call_deferred()
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_APPLICATION_PAUSED:
			print("DL_BOOT ", "blur" if what==NOTIFICATION_APPLICATION_FOCUS_OUT else "pause"," ",Time.get_ticks_msec())
			if is_instance_valid(board):
				board.cancel_touch()
	if what==NOTIFICATION_APPLICATION_PAUSED and progress:
		progress.finish_write()
	if what==NOTIFICATION_APPLICATION_PAUSED or what==NOTIFICATION_APPLICATION_RESUMED:
		if timing:
			timing.mark("app_resumed" if what==NOTIFICATION_APPLICATION_RESUMED else "app_paused")
		if is_instance_valid(board):
			board.cancel_touch()
	if what == NOTIFICATION_WM_GO_BACK_REQUEST and not busy:
		if screen=="menu":
			get_tree().quit()
		else:
			_go_back()


func _input(event: InputEvent) -> void:
	if timing.enabled and event is InputEventScreenTouch and event.pressed:
		timing.mark("touch")


func _unhandled_key_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel") and not busy:
		_go_back()


func _go_back() -> void:
	if commerce.active!="" or _transition.is_valid():
		return
	if screen in ["market","boost","confirm"]:
		market.back()
	elif screen=="result":
		_depart(show_levels)
	elif screen in ["guide","supporter","privacy"]:
		show_settings()
	elif screen=="hint":
		_game()
	elif screen=="settings" and _settings_from=="game":
		_game()
	elif screen in ["game","result"]:
		show_levels()
	elif screen!="menu":
		show_menu()


func _new_page(key: String) -> void:
	if screen=="hint" and key!="hint":
		services.cancel_watch()
	if screen=="game" and key!="game":
		_clear_hint()
	timing.mark("ui_start")
	if timing.enabled:
		timing.mark("open_"+key)
	if _page:
		remove_child(_page)
		_page.queue_free()
	_solver = null
	_rescue_check = null
	_lost = false
	_water.theme_id = progress.wallet.sea
	_port = null
	manifest = null
	_feedback = ""
	screen = key
	_layout_key = _geometry()
	_area = Rect2(Vector2.ZERO,size)
	if not _area.has_area():
		_area = get_viewport_rect()
	if OS.has_feature("mobile") and get_window().size.x>0 and get_window().size.y>0:
		var usable := Rect2(DisplayServer.get_display_safe_area())
		var factor := size / Vector2(get_window().size)
		if usable.has_area():
			var clipped := _area.intersection(Rect2(usable.position*factor,usable.size*factor))
			if clipped.has_area():
				_area = clipped
	if safe_rect.has_area():
		_area = _area.intersection(safe_rect)
	# Reserve the exact safe-area height on entry only, never above a puzzle.
	market.reserve(key)
	if _area.size.x>500:
		_area = _area.grow_individual((500-_area.size.x)*.5,0,(500-_area.size.x)*.5,0)
	_water.menu = key=="menu"
	_water.content = _area
	_water.queue_redraw()
	_page = Control.new()
	_page.name = key.capitalize()
	add_child(_page)
	_page.position = _area.position
	_page.size = _area.size
	if key=="menu" and not menu_drawn:
		queue_redraw()


func _button(id: String, rect: Rect2, caption: String, glyph: String, action: Callable, style := "light", fs := 19) -> Pill:
	var b := Pill.new()
	b.name = id
	b.position = rect.position
	b.size = rect.size
	b.caption = caption
	b.glyph = glyph
	b.style = style
	b.fs = _font(fs)
	var room := rect.size.x-16
	while b.fs>14 and Art.BLACK.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,b.fs).x+(b.fs*1.48+6 if glyph!="" else 0)>room:
		b.fs -= 1
	b.strong = progress.contrast
	b.accessibility_name = caption if caption else _t("SETTINGS" if id=="Settings" else "BACK")
	b.pressed.connect(_click.bind(action,id,b))
	_page.add_child(b)
	return b


func _click(action: Callable,id: String,button: Pill) -> void:
	if not busy and button.is_inside_tree() and not button.disabled and commerce.active.is_empty() and not _transition.is_valid():
		timing.mark("button")
		if id not in ["Repair","Toggle0","Up","Down"]:
			_sounds.play("tap")
		action.call()


func _label(id: String, rect: Rect2, caption: String, fs := 18, color := Art.INK, font: Font = Art.BLACK, wrap := false) -> Label:
	var l := Label.new()
	l.name = id
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	l.add_theme_font_override("font",font)
	var px := _font(fs)
	if not wrap:
		while px>14 and font.get_string_size(caption,HORIZONTAL_ALIGNMENT_LEFT,-1,px).x>rect.size.x-1:
			px-=1
	l.add_theme_font_size_override("font_size",px)
	l.add_theme_color_override("font_color",Color("#06253e") if progress.contrast and color==Art.INK else color)
	l.add_theme_constant_override("line_spacing",-2)
	if wrap:
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.position = rect.position
	l.size = rect.size
	l.text = caption
	_page.add_child(l)
	return l


func _card(rect: Rect2, color := Art.WHITE, radius := 22) -> Panel:
	var panel := Panel.new()
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.corner_detail = 10
	style.set_corner_radius_all(radius)
	style.shadow_color = Color(0,.22,.32,.22)
	style.shadow_size = 2
	style.shadow_offset = Vector2(0,4)
	panel.add_theme_stylebox_override("panel",style)
	panel.position = rect.position
	panel.size = rect.size
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_page.add_child(panel)
	return panel


func _first_open() -> int:
	for i in levels.size():
		if not progress.completed.has(str(i+1)):
			return i
	return -1


func show_menu() -> void:
	if busy:
		return
	_new_page("menu")
	var w := _area.size.x
	var h := _area.size.y
	var basis := minf(h,900)
	var y := minf(h-197,h*.5+basis*.187)
	var next := _first_open()
	_button("Settings",Rect2(w-75,14,60,60),"","gear",show_settings)
	var span := minf(151,(w-103)*.5)
	_balance_badge(13,span,17,false)
	_balance_badge(20+span,span,17,true)
	market.balances(13,82,2*span+7)
	var action := show_levels if next<0 else start_level.bind(next)
	var caption := _t("REPLAY") if next<0 else _t("PLAY" if progress.completed.is_empty() else "RESUME")
	var half := minf(178,w*.5-22)
	_button("Play",Rect2(w*.5-half-5,y,half+22,72),caption,"play",action,"gold",23)
	_button("Market",Rect2(w*.5+27,y,half-22,72),_t("SHOP"),"",market.open,"sea",21)
	_button("Levels",Rect2(w*.5-half-5,y+86,half,60),_t("LEVELS"),"grid",show_levels,"light",19)
	var ready := _next_cost()>0 and progress.balance()>=_next_cost()
	_button("Port",Rect2(w*.5+5,y+86,half,60),_t("PORT"),"A",show_port,"done" if ready else "light",19)
	_label("Count",Rect2(0,y+153,w,30),_t("PROGRESS",{"n":progress.completed.size(),"total":levels.size()}),16,Art.WHITE)
	timing.mark("ui_end")


func _title(caption: String) -> void:
	_back = _button("Back",Rect2(15,18,60,60),"","back",_go_back)
	_label("Title",Rect2(78,15,_area.size.x-156,60),caption,29)


func _pick_page(number: int) -> void:
	_level_page = number
	show_levels()


func show_levels() -> void:
	if busy:
		return
	_new_page("levels")
	_title(_t("LEVELS"))
	var w := _area.size.x
	var h := _area.size.y
	var open := _first_open()
	_label("Count",Rect2(0,69,w,30),_t("PROGRESS",{"n":progress.completed.size(),"total":levels.size()}),17,Art.INK,Art.BOLD)
	var pages := ceili(levels.size()/float(PAGE_SIZE))
	var tab_width := (w-32)/3.0
	for page in pages:
		var first := 1+page*PAGE_SIZE
		var heading := _t("RANGE",{"a":first,"b":mini(levels.size(),first+PAGE_SIZE-1)})
		var tab := Rect2(20+page%3*tab_width,106+floori(page/3.0)*59,tab_width-8,54)
		_button("Page%d"%(page+1),tab,heading,"",_pick_page.bind(page),"sea" if page==_level_page else "light",18)
	var spacing := minf((w-52)/3.0,120.0)
	var step := minf((h-294)/6.0,104)
	var top := 283+(h-294-step*6)*.5
	for n in PAGE_SIZE:
		var i := _level_page*PAGE_SIZE+n
		if i>=levels.size():
			break
		var id := str(i+1)
		var done := progress.completed.has(id)
		var style := "done" if done else ("gold" if i==open else "light")
		var p := Vector2(w*.5+spacing*(n%3-1),top+step*floori(n/3.0))
		var cell := Rect2(p.x-spacing*.44,p.y,spacing*.88,step-15)
		var b := _button("Level"+id,cell,id,"",start_level.bind(i),style,28)
		b.complete = done
	timing.mark("ui_end")


func _ios_settings() -> bool:
	return OS.has_feature("ios")


func show_settings() -> void:
	if busy:
		return
	if screen not in ["settings","guide","privacy","supporter"]:
		_settings_from = screen
	_new_page("settings")
	_title(_t("SETTINGS"))
	var w := _area.size.x
	var h := _area.size.y
	var ios := _ios_settings()
	var reserved := 260 if ios else 191
	var height := minf(720,h-reserved)
	var row := height/8
	var top := 85.0+maxf(0,(h-height-reserved)*.5)
	_card(Rect2(12,top,w-24,height+10))
	var language := _label("Language",Rect2(26,top+5,w-276,row),_t("LANGUAGE"),16)
	language.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	for i in 2:
		var code := "tr" if i==0 else "en"
		_button(code.to_upper(),Rect2(w-242+112*i,top+8,105,row-6),_t("TR_OPTION" if i==0 else "EN_OPTION"),"",set_language.bind(code),"sea" if Locale.lang==code else "light",17)
	var keys := ["SOUND","FAST","REDUCED","LARGE","CONTRAST","VIBRATION"]
	var fields := ["sound","fast","reduced","large","contrast","vibration"]
	for i in keys.size():
		var y: float = top+5+row*[1,4,5,6,7,3][i]
		var on := bool(progress.get(fields[i]))
		var can := i!=5 or OS.has_feature("android") or OS.has_feature("ios")
		var text := _t("ON" if on else "OFF") if can else _t("VIBRATION_NA")
		_label("Option%d"%i,Rect2(26,y,w-175,row),_t(keys[i]),17).horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		var toggle := _button("Toggle%d"%i,Rect2(w-140,y+3,116,row-6),text,"",_toggle.bind(fields[i]),"done" if on else "light",17)
		toggle.disabled = not can
		toggle.accessibility_name = _t(keys[i])+"  "+text
	var sy := top+5+2*row
	_label("SoundLevel",Rect2(26,sy,w-258,row),_t("VOLUME"),17).horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
	_label("Volume",Rect2(w-170,sy,86,row),_t("PERCENT",{"n":progress.volume}),18)
	var down := _button("Down",Rect2(w-230,sy+3,58,row-6),"−","",_adjust.bind(-10),"sea",26)
	var up := _button("Up",Rect2(w-82,sy+3,58,row-6),"+","",_adjust.bind(10),"sea",26)
	down.disabled = progress.volume==0
	up.disabled = progress.volume==100
	down.accessibility_name = _t("QUIETER")
	up.accessibility_name = _t("LOUDER")
	if ios:
		var span := (w-32)*.5 if services.owned() or commerce.privacy else w-24
		_label("LinkStatus",Rect2(12,h-163,w-24,30),_save_message("PREF_FAILED") if _config_error else _t("LINK_INFO"),15,Art.WHITE)
		_button("Help",Rect2(12,h-131,span,54),_t("GUIDE"),"",show_guide,"gold",16)
		if commerce.privacy:
			_button("AdOptions",Rect2(20+span,h-131,span,54),_t("AD_PREF"),"",commerce.options,"sea",16)
		elif services.owned():
			_button("Supporter",Rect2(20+span,h-131,span,54),_t("SUPPORT"),"",show_supporter,"sea",16)
		var policy_width := (w-32)*.59
		_button("Policy",Rect2(12,h-69,policy_width,56),_t("POLICY"),"",_open_ios_link.bind("privacy"),"light",16)
		_button("Support",Rect2(20+policy_width,h-69,w-32-policy_width,56),_t("HELP_DESK"),"",_open_ios_link.bind("support"),"sea",16)
		var focus := StyleBoxFlat.new()
		focus.draw_center = false
		focus.border_color = Art.GOLD
		focus.set_border_width_all(3)
		focus.set_expand_margin_all(3)
		focus.set_corner_radius_all(23)
		for item in _page.get_children():
			if item is Pill:
				item.focus_mode = Control.FOCUS_ALL
				item.add_theme_stylebox_override("focus",focus)
	else:
		if _config_error:
			_label("Error",Rect2(12,h-100,w-24,27),_t("PREF_FAILED"),15,Art.WHITE)
		var sw := (w-40)*.34
		_button("Help",Rect2(12,h-73,sw,60),_t("GUIDE"),"",show_guide,"gold",16)
		_button("Supporter",Rect2(20+sw,h-73,w-40-sw*1.68,60),_t("SUPPORT"),"",show_supporter,"sea",16)
		_button("Privacy",Rect2(w-12-sw*.68,h-73,sw*.68,60),_t("PRIVACY"),"",show_privacy,"light",16)
	timing.mark("ui_end")


func _ios_url(page: String) -> String:
	return IOS_LINKS.get(Locale.lang,{}).get(page,"")


func _open_browser(url: String) -> Error:
	return OS.shell_open(url)


func _open_ios_link(page: String) -> void:
	var url := _ios_url(page)
	var opened := not url.is_empty() and _open_browser(url)==OK
	# Only the browser can report network errors after a successful handoff.
	if screen=="settings":
		var status := _page.get_node("LinkStatus") as Label
		status.text = (_save_message("PREF_FAILED") if _config_error else _t("LINK_INFO")) if opened else _t("LINK_ERROR")


func _toggle(field: String) -> void:
	progress.set(field,not bool(progress.get(field)))
	_save_options()
	if field=="sound" and progress.sound:
		_sounds.play("tap")
	show_settings()


func _adjust(delta: int) -> void:
	progress.volume += delta
	_save_options()
	_sounds.play("tap")
	show_settings()


func show_guide() -> void:
	_new_page("guide")
	_title(_t("GUIDE"))
	var w := _area.size.x
	var h := _area.size.y
	var step := (h-104)/4
	var categories := ["TURN","MOVE","ORDER","PORT"]
	for i in 4:
		var y := 91+i*step
		_card(Rect2(14,y,w-28,step-12),Art.WHITE if i%2==0 else Color("#defaf5"))
		var key := "GUIDE_"+str(categories[i])
		var title := _label("GuideTitle%d"%i,Rect2(72,y+5,w-103,34),_t(key),19)
		title.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		var body := _label("GuideText%d"%i,Rect2(30,y+40,w-60,step-59),_t(key+"_BODY"),15,Art.INK,Art.BOLD,true)
		body.horizontal_alignment = HORIZONTAL_ALIGNMENT_LEFT
		var badge := Control.new()
		badge.position = Vector2(47,y+23)
		_page.add_child(badge)
		badge.draw.connect(_guide_draw.bind(badge,i))
	timing.mark("ui_end")


func _guide_draw(badge: Control,i: int) -> void:
	Art.disc(badge,Vector2.ZERO,16,Art.INK)
	Art.icon(badge,["turn","straight","clock","A"][i],Vector2.ZERO,11,Art.WHITE)


func start_level(index: int) -> void:
	if busy or index<0 or index>=levels.size():
		return
	_clear_hint()
	_index = index
	_level_page = floori(index/float(PAGE_SIZE))
	rules = Rules.new(levels[index])
	state = rules.initial
	_history.clear()
	_actions.clear()
	_meaningful.clear()
	_turn_id += 1
	_interstitial_due = false
	_game()


func _lesson_text() -> String:
	return _t("LEVEL_%03d_LESSON"%(_index+1))


func _game() -> void:
	_new_page("game")
	var data: Dictionary = levels[_index]
	var w := _area.size.x
	var h := _area.size.y
	var queued := Manifest.has_orders(rules)
	var compact := h<=810
	var head := 70 if compact else (78 if queued else 85)
	_back = _button("Back",Rect2(12,9,60,60),"","back",_go_back)
	_label("Number",Rect2(74,4,w-157,29),_t("LEVEL_NUM",{"n":"%02d"%(_index+1)}),14)
	_label("Name",Rect2(74,27,w-157,43),_t("LEVEL_%03d_NAME"%(_index+1)),22)
	_card(Rect2(w-83,8,70,60),Color("#e0fef4"),17)
	_moves_label = _label("Moves",Rect2(w-83,9,70,33),"0",21)
	_label("MovesUnit",Rect2(w-83,39,70,24),_t("MOVES"),14)
	var card := Rect2(14,head,w-28,55)
	_lesson_card = _card(card,Color("#e5fff2"),16)
	_lesson = _label("Lesson",card.grow_individual(-9,-1,-9,-1),_lesson_text(),16,Art.INK,Art.BOLD,true)
	var top := head+(59 if compact else 65)
	if queued:
		manifest = Manifest.new()
		manifest.name = "Manifest"
		manifest.position = Vector2(12,top)
		manifest.size = Vector2(w-24,66 if progress.large else 62)
		manifest.big = progress.large
		manifest.strong = progress.contrast
		manifest.setup(rules,state)
		_page.add_child(manifest)
		top += int(manifest.size.y)+(0 if compact else 6)
	board = Board.new()
	board.name = "Board"
	board.position = Vector2(7,top)
	board.size = Vector2(w-14,h-top-(78 if compact else 84))
	board.reduced = progress.reduced
	board.strong = progress.contrast
	board.setup(data,rules,state)
	board.requested.connect(_move)
	board.settled.connect(_settled)
	board.feedback.connect(_on_feedback)
	_page.add_child(board)
	var bw := (w-108)/3.0
	var bottom := h-73
	_undo = _button("Undo",Rect2(12,bottom,bw,60),_t("UNDO"),"undo",undo,"light",17)
	_undo.button_down.connect(_preview_undo)
	_undo.button_up.connect(board.preview_undo.bind(-1,-1,false))
	_gear = _button("Settings",Rect2(20+bw,bottom,60,60),"","gear",show_settings)
	_hint_button = _button("Hint",Rect2(88+bw,bottom,bw,60),_t("HINT"),"compass",show_hint,"gold",17)
	_restart = _button("Restart",Rect2(w-12-bw,bottom,bw,60),_t("RESTART"),"restart",restart,"light",17)
	_refresh()
	timing.mark("ui_end")


func _refresh() -> void:
	_moves_label.text = str(moves)
	_page.get_node("MovesUnit").text = _t("MOVE_ONE" if moves==1 else "MOVES")
	_undo.disabled = busy or _meaningful.is_empty()
	_undo.stock = progress.wallet.undo
	_hint_button.stock = progress.compasses()
	for button in [_undo,_hint_button]:
		button.accessibility_name = button.caption+" "+str(button.stock)
		button.queue_redraw()
	_restart.disabled = busy
	_gear.disabled = busy
	_hint_button.disabled = busy
	_back.disabled = busy
	if not busy:
		_feedback = ""
		if manifest:
			manifest.sync(state)
		timing.mark("solver_start")
		_solver = Solver.new(rules,state,12000)
		timing.mark("solver_end")
		_explain(_solver.status)
		set_process(_solver.status=="searching" or hints.status=="searching")
		if _solver.status=="impossible":
			_loss()
			return
		if _hint_visible and not _steps.is_empty():
			_show_steps()


func _on_feedback(message: String) -> void:
	_feedback = message
	if _solver and screen=="game":
		_explain(_solver.status)


func _explain(status: String) -> void:
	var style := _lesson_card.get_theme_stylebox("panel") as StyleBoxFlat
	if busy:
		_lesson.text = _feedback
		style.bg_color = Color("#dfebed")
	elif hints.status=="searching":
		_lesson.text = _t("HINT_SEARCH")
		style.bg_color = Color("#fff0b5")
	elif _hint_msg!="":
		_lesson.text = _hint_msg
		style.bg_color = Color("#ffdfbb")
	elif status=="impossible":
		_lesson.text = _t("DEAD_FULL" if _solver.proof=="full_sink" else "DEAD")
		style.bg_color = Color("#ffdfbb")
	elif not _feedback.is_empty():
		_lesson.text = _feedback
		style.bg_color = Color("#fff0b5")
	elif _hint_visible:
		_lesson.text = _instruction()
		style.bg_color = Color("#ffe99a")
	elif status=="unknown":
		_lesson.text = _t("UNSURE")
		style.bg_color = Color("#e8edfd")
	else:
		_lesson.text = _lesson_text()
		style.bg_color = Color("#e5fff2")


func _process(_delta: float) -> void:
	if _lost:
		if _rescue_check and _rescue_check.step(1250)!="searching":
			_offer_rescue()
		return
	if _solver==null or screen!="game" or busy:
		set_process(false)
		return
	if hints.status=="searching":
		_advance_hint()
		return
	timing.mark("solver_start")
	var status := _solver.step(1250)
	timing.mark("solver_end")
	if status!="searching":
		_explain(status)
		set_process(false)
		if status=="impossible":
			_loss()


func _cue(key: String) -> void:
	timing.mark("audio_start")
	_sounds.play(key,str(_event))
	timing.mark("audio_end")


func _move(action: String) -> void:
	if busy or _lost or commerce.active!="" or screen!="game":
		return
	timing.mark("input")
	_event+=1
	var change := rules.apply(state,action)
	if not change.ok:
		board.warn(int(action.substr(1)),change.reason)
		timing.mark("feedback")
		_cue("no")
		return
	if _hint_visible and not _steps.is_empty() and _steps[0]==action and _steps.size()>1:
		_steps.pop_front()
	else:
		_clear_hint()
	busy = true
	if action.begins_with("T") or not change.deliveries.is_empty():
		_meaningful.append(moves)
	_turn_id += 1
	_actions.append(action)
	_history.append(state)
	state = change.state
	_deliveries = change.deliveries.size()
	timing.mark("state")
	var turning := action.begins_with("R")
	_on_feedback(_t("BUSY_TURN" if turning else "BUSY_MOVE"))
	_refresh()
	board.animate(action,change,progress.fast)
	timing.mark("animation")
	_cue("turn" if turning else "move")


func _settled() -> void:
	if not busy or screen!="game":
		return
	timing.mark("settled")
	busy = false
	_cue("multi" if _deliveries>1 else ("delivery" if _deliveries==1 else "seat"))
	if rules.won(state):
		timing.mark("save_start")
		_first_reward = progress.finish(_index+1,moves)
		_save_failed = progress.last_error!=OK
		_interstitial_due = not _save_failed and progress.wallet.wins%E.AD_EVERY==0
		timing.mark("save_end")
		_cue("win")
		_pending_resize = false
		_result()
	elif _pending_resize:
		_relayout()
	else:
		_refresh()
		if _deliveries>0:
			board.confirm(_t("MULTI",{"n":_deliveries}) if _deliveries>1 else _t("DELIVERY"))


func _undo_route(target: int, change: Dictionary) -> Array:
	var action := _actions[target]
	var source := int(action.substr(1))
	if action.begins_with("T"):
		var destination := rules.bridge_target(source)
		var docked: bool = change.deliveries.has(destination)
		if not docked:
			for i in range(target+1,moves):
				if _actions[i]=="R%d"%(destination>>2):
					destination = (destination&~3)+((destination+1)%4)
		return [source,destination,docked]
	if not change.deliveries.is_empty():
		var dock: int = change.deliveries[0]
		return [(dock&~3)+((dock+3)%4),dock,true]
	return []


func _preview_undo() -> void:
	if screen!="game" or _lost or busy or _meaningful.is_empty() or progress.wallet.undo==0:
		return
	var target: int = _meaningful.back()
	var route := _undo_route(target,rules.apply(_history[target],_actions[target]))
	if route.size()==3:
		board.preview_undo(route[0],route[1],route[2])


func undo() -> void:
	if screen=="game" and is_instance_valid(board) and board.returning():
		return
	if busy or _meaningful.is_empty() or commerce.active!="" or screen not in ["game","result"]:
		return
	if progress.wallet.undo<1:
		market.boost("undo")
		return
	_rewind(_meaningful.back(),true)


func _rewind(target: int, paid: bool) -> void:
	if target<0 or target>=moves or not rules.consistent(_history[target]):
		return
	var action := _actions[target]
	var route := []
	var change := rules.apply(_history[target],action)
	if not change.ok or change.state!=(_history[target+1] if target+1<moves else state):
		return
	if paid:
		route = _undo_route(target,change)
		if route.size()!=3:
			return
		if not progress.spend_undo():
			if screen=="game" and not _lost:
				_on_feedback(_save_message("SAVE_FAILED"))
			else:
				_page.get_node("Lesson" if _lost else "Reward").text = _save_message("SAVE_FAILED")
			return
	_clear_hint()
	_interstitial_due = false
	_turn_id += 1
	state = _history[target]
	_history.resize(target)
	_actions.resize(target)
	while not _meaningful.is_empty() and _meaningful.back()>=target:
		_meaningful.pop_back()
	if screen=="result" or _lost:
		_game()
	else:
		board.snap(state)
		_refresh()
	if paid:
		board.return_cargo(route[0],route[1],route[2])
	_sounds.play("move")


func _loss() -> void:
	if _lost or busy or screen!="game" or _solver.status!="impossible":
		return
	_lost = true
	board.cancel_touch()
	board.mouse_filter = Control.MOUSE_FILTER_IGNORE
	for b in [_undo,_gear,_hint_button,_restart,_back]:
		b.hide()
		b.name = "Old"+str(b.name)
	var w := _area.size.x
	var top := _area.size.y*.5-155
	_card(Rect2(0,0,w,_area.size.y),Color(0,.1,.2,.56),0)
	_card(Rect2(15,top,w-30,337))
	_lesson.name = "OldLesson"
	_label("Lesson",Rect2(24,top+3,w-48,62),_t("STRANDED"),19,Art.INK,Art.BLACK,true)
	_button("Undo",Rect2(31,top+131,w-62,56),_t("UNDO")+"  ·  "+str(progress.wallet.undo),"undo",undo,"gold",17).disabled = _meaningful.is_empty()
	_button("Restart",Rect2(31,top+196,w-62,56),_t("FREE_RESET"),"restart",restart,"sea",17)
	_button("Levels",Rect2(31,top+261,w-62,56),_t("LEVELS"),"grid",show_levels,"light",17)
	_rescue_count = mini(moves,E.RESCUE_MOVES)
	if _rescue_count>0:
		_rescue_check = Solver.new(rules,_history[moves-_rescue_count],12000)
		set_process(true)


func _offer_rescue() -> void:
	set_process(false)
	if _rescue_check.status!="solved":
		return
	var rect := Rect2(31,_area.size.y*.5-89,_area.size.x-62,56)
	if not _page.has_node("Rescue"):
		_button("Rescue",rect,"","",_watch_rescue,"done",16)
	var b := _page.get_node("Rescue") as Pill
	b.disabled = not commerce.ready_for("rescue")
	b.caption = market.ad_text("rescue") if b.disabled else _t("RESCUE_ONE" if _rescue_count==1 else "RESCUE",{"n":_rescue_count})
	b.accessibility_name = b.caption
	b.queue_redraw()


func _watch_rescue() -> void:
	if _lost and _rescue_check and _rescue_check.status=="solved":
		commerce.show_ad("rescue",str(_turn_id))


func _rescue(context: String) -> void:
	if context==str(_turn_id) and _lost and _rescue_check and _rescue_check.status=="solved":
		_rewind(moves-_rescue_count,false)


func _depart(next: Callable) -> void:
	if screen!="result" or _transition.is_valid():
		return
	if _interstitial_due:
		_interstitial_due = false
		if commerce.transition():
			_transition = next
			return
	next.call()


func _commerce_changed() -> void:
	if not _refresh_pending:
		_refresh_pending = true
		_update_shop.call_deferred()


func _update_shop() -> void:
	_refresh_pending = false
	if not is_inside_tree():
		return
	if _transition.is_valid() and commerce.active=="":
		var next := _transition
		_transition = Callable()
		next.call()
		return
	market.sync()
	if _lost and _rescue_check and _rescue_check.status=="solved":
		_offer_rescue()
	if screen=="game" and not busy and not _lost:
		_undo.stock = progress.wallet.undo
		_hint_button.stock = progress.compasses()
		_undo.queue_redraw()
		_hint_button.queue_redraw()
	if screen=="settings" and commerce.privacy!=_page.has_node("AdOptions") and _ios_settings():
		show_settings()


func restart() -> void:
	if busy or screen not in ["game","result"]:
		return
	start_level(_index)


func _next_cost() -> int:
	var n := progress.bought()
	return int(progress.repairs[n].cost) if n<progress.repairs.size() else 0


func _result() -> void:
	_new_page("result")
	var w := _area.size.x
	var top := _area.size.y*.5-270
	var all_done := _first_open()<0
	_card(Rect2(22,top,w-44,565))
	_label("Finish",Rect2(28,top+49,w-56,41),_t("FINISH"),28)
	_label("Stats",Rect2(28,top+89,w-56,32),_t("RESULT_ONE" if moves==1 else "RESULT",{"n":_index+1,"moves":moves}),19,Art.INK,Art.BOLD)
	var best := int(progress.completed.get(str(_index+1),0))
	_label("Best",Rect2(28,top+118,w-56,29),_t("BEST",{"n":best}) if best else _t("BEST_FAILED"),16,Color("#24788a"))
	var balance := progress.balance()
	var need := maxi(_next_cost()-balance,0)
	var reward := _t("REWARD" if _first_reward else "ALREADY")
	if _first_reward:
		reward = _t("CLEAR_PAY",{"n":E.CLEAR_GOLD})
		if progress.completed.size()%E.COMPASS_EVERY==0:
			reward += " · +1 "+_t("UNIT_COMPASS")
		if progress.completed.size()%E.GEM_EVERY==0:
			reward += " · +1 "+_t("UNIT_GEMS")
	var hint := _amount("REMAINING",need) if need else _t("ENOUGH")
	if not _next_cost():
		hint = _t("HARBOR_DONE")
	if _save_failed:
		reward = _save_message("SAVE_FAILED")
		hint = _t("RETRY_SAVE")
	_card(Rect2(36,top+158,w-72,106),Color("#ffdfbb") if _save_failed else Color("#caf7e9"),16)
	_label("Reward",Rect2(39,top+163,w-78,34),reward,19,Color("#0b6358"))
	_label("Balance",Rect2(39,top+197,w-78,29),_amount("BALANCE",balance),17)
	_label("Remaining",Rect2(39,top+227,w-78,27),hint,16,Art.INK,Art.BOLD)
	var next := _index+1 if _index+1<levels.size() else _first_open()
	var forward := show_menu if next<0 else start_level.bind(next)
	if all_done and next<0:
		_label("Final",Rect2(24,top+118,w-48,29),_t("FINAL",{"n":levels.size()}),16)
		_page.get_node("Best").hide()
	_button("Next",Rect2(40,top+280,w-80,60),_t("HOME" if next<0 else "NEXT"),"play",_depart.bind(forward),"gold",21)
	_button("Port",Rect2(40,top+348,w-80,60),_t("TO_PORT"),"A",_depart.bind(show_port),"sea",19)
	_button("Levels",Rect2(40,top+416,w-80,60),_t("LEVELS"),"grid",_depart.bind(show_levels),"light",17)
	_button("Undo",Rect2(40,top+484,w*.5-45,60),_t("UNDO"),"undo",undo,"light",16)
	_button("Restart",Rect2(w*.5+5,top+484,w*.5-45,60),_t("RESTART"),"restart",restart,"light",16)
	var seal := Control.new()
	seal.position = Vector2(w*.5,top)
	seal.draw.connect(func():
		Art.disc(seal,Vector2.DOWN*4,44,Art.INK)
		Art.disc(seal,Vector2.ZERO,42,Art.WHITE)
		Art.disc(seal,Vector2.ZERO,35,Color("#1baf88"))
		Art.icon(seal,"check",Vector2.ZERO,23)
		for i in [-1,1]:
			Art.gleam(seal,Vector2(62*i,-15),12,Art.GOLD)
			Art.gleam(seal,Vector2(80*i,-25),6)
	)
	_page.add_child(seal)
	if _first_reward and not progress.reduced:
		var badge: Label = _page.get_node("Reward")
		badge.pivot_offset = badge.size*.5
		badge.scale = Vector2(.76,.76)
		badge.create_tween().tween_property(badge,"scale",Vector2.ONE,.32).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	timing.mark("ui_end")


func show_port() -> void:
	if busy:
		return
	_preview = false
	_purchase_error = false
	_port_page()


func _toggle_preview() -> void:
	if screen=="port" and _next_cost()>0:
		_preview = not _preview
		_port_page()


func _buy_repair(id: int) -> void:
	# The next repair occupies the same button. Ignore a second tap from
	# the same gesture, even if there is enough credit to buy both.
	if screen!="port" or id!=progress.bought()+1 or Time.get_ticks_msec()<_repair_until:
		return
	timing.mark("save_start")
	var purchased := progress.buy(id)
	timing.mark("save_end")
	if not purchased:
		_purchase_error = progress.last_error!=OK
		_port_page()
		return
	_repair_until = Time.get_ticks_msec()+550
	_preview = false
	_purchase_error = false
	_port_page()
	if not progress.reduced:
		_port.celebrate()
	_event+=1
	_cue("repair")


func _port_page() -> void:
	_new_page("port")
	var w := _area.size.x
	var h := _area.size.y
	var n := progress.bought()
	var cost := _next_cost()
	var balance := progress.balance()
	var deficit := maxi(0,cost-balance)
	var top := h-354
	_back = _button("Back",Rect2(15,18,60,60),"","back",_go_back)
	_label("Title",Rect2(81,15,w-180,60),_t("MAIN_DONE" if n>=9 else "PORT"),27)
	_card(Rect2(w-92,21,76,43),Color("#eafff8"),20)
	_label("Renovated",Rect2(w-92,21,76,43),_t("PAGE_COUNT",{"n":n,"total":progress.repairs.size()}),18)
	_port = Port.new()
	_port.name = "Seafront"
	market.balances(41,82,w-82)
	_port.position = Vector2(14,125)
	_port.size = Vector2(w-28,top-141)
	_port.stage = n+int(_preview)
	_port.evening = progress.evening and services.owned()
	_page.add_child(_port)
	_card(Rect2(14,top,w-28,257))
	if cost:
		var section := ["PIER","DEPOT","BEACON","BEAUTIFY"]
		var tag := _t("PREVIEW_TAG" if _preview else section[floori(n/3.0)])
		_label("Area",Rect2(26,top+3,w-52,27),_t("AREA",{"area":tag,"n":n%3+1}),15,Color("#187584"))
		_label("RepairName",Rect2(31,top+31,w-62,57),_t("REPAIR_%d_NAME"%(n+1)),18,Art.INK,Art.BLACK,true)
		_label("Description",Rect2(22,top+90,w-44,25),_t("REPAIR_%d_DESC"%(n+1)),15,Art.INK,Art.BOLD)
		_label("Balance",Rect2(21,top+118,w-42,29),_t("COST",{"cost":cost,"n":balance}),17)
		var hint := _amount("TO_EARN",deficit) if deficit else _t("READY")
		if _purchase_error:
			hint = _save_message("PURCHASE_FAILED")
		_label("Deficit",Rect2(22,top+149,w-44,29),hint,16,Color("#aa3d2b") if _purchase_error else Color("#146d78"),Art.BOLD)
		var bw := (w-73)*.415
		_button("Preview",Rect2(30,top+184,bw,60),_t("PRIOR" if _preview else "PREVIEW"),"",_toggle_preview,"sea",17)
		var caption := _amount("SHORT",deficit) if deficit else _t("BUY",{"n":cost})
		var buy := _button("Repair",Rect2(42+bw,top+184,w-bw-72,60),caption,"",_buy_repair.bind(n+1),"gold",17)
		buy.disabled = deficit>0
	else:
		_label("Area",Rect2(22,top+22,w-44,30),_t("DONE_TAG"),16,Color("#187584"))
		_label("RepairName",Rect2(22,top+61,w-44,47),_t("DONE_PORT"),26)
		_label("Deficit",Rect2(32,top+112,w-64,80),_t("DONE_BODY"),17,Art.INK,Art.BOLD,true)
		_label("Balance",Rect2(22,top+204,w-44,29),_amount("BALANCE",balance),17,Color("#187584"))
	var next := _first_open()
	var play := show_levels if next<0 else start_level.bind(next)
	_button("PortPlay",Rect2(26,h-78,w-52,60),_t("LEVELS" if next<0 else "PLAY_LEVEL"),"grid" if next<0 else "play",play,"gold",21)
	timing.mark("ui_end")


func _compass_label() -> String:
	var n := progress.compasses()
	return _t("COMPASS_ONE" if n==1 else "COMPASSES",{"n":n})


func _balance_badge(x: float, w: float, y: float, compass: bool) -> void:
	_card(Rect2(x,y,w,48),Color("#fff1ba") if compass else Color("#eafff8"),20)
	var icon := Control.new()
	icon.position = Vector2(x+21,y+24)
	icon.mouse_filter = Control.MOUSE_FILTER_IGNORE
	icon.draw.connect(func(): Art.icon(icon,"compass" if compass else "A",Vector2.ZERO,13,Art.INK))
	_page.add_child(icon)
	var caption := _compass_label() if compass else _amount("PART",progress.balance())
	_label("Compasses" if compass else "Balance",Rect2(x+35,y,w-42,48),caption,16)


func _services_changed() -> void:
	if screen in ["hint","supporter","privacy"]:
		_relayout.call_deferred()


func show_privacy() -> void:
	_new_page("privacy")
	_title(_t("PRIVACY"))
	var w := _area.size.x
	var top := _area.size.y*.5-143
	_card(Rect2(15,top,w-30,286))
	_label("Disclosure",Rect2(32,top+16,w-64,100),_t("PRIVACY_NOTE"),17,Art.INK,Art.BOLD,true)
	_label("Status",Rect2(32,top+118,w-64,65),_t(services.privacy_state),16,Art.INK,Art.BLACK,true)
	var access := _button("Choices",Rect2(32,top+201,w-64,60),_t("PRIVACY_TITLE"),"",services.privacy,"gold",17)
	access.disabled = not services.can_privacy
	timing.mark("ui_end")


func _toggle_evening() -> void:
	if services.owned():
		progress.evening = not progress.evening
		_save_options()
		show_supporter(false)


func _preview_theme() -> void:
	_preview_evening = not _preview_evening
	show_supporter(false)


func show_supporter(query:=true) -> void:
	if OS.has_feature("ios") and not services.owned():
		return
	if query:
		_preview_evening = true
	_new_page("supporter")
	_title(_t("SUPPORT"))
	var w := _area.size.x
	var h := _area.size.y
	var card_height := 239 if OS.has_feature("ios") else 311
	var top := h-card_height-17
	_port = Port.new()
	_port.name = "Seafront"
	_port.position = Vector2(14,86)
	_port.size = Vector2(w-28,top-99)
	_port.stage = progress.bought()
	_port.evening = _preview_evening
	_page.add_child(_port)
	_card(Rect2(14,top,w-28,card_height))
	_label("PreviewTitle",Rect2(24,top+5,w-48,38),_t(("EVENING" if services.owned() else "PREVIEW_EVENING") if _preview_evening else "DAY"),19)
	_label("SupportDescription",Rect2(26,top+44,w-52,65),_t("SUPPORT_ABOUT"),16,Art.INK,Art.BOLD,true)
	_label("Status",Rect2(23,top+110,w-46,47),_t("PREF_FAILED" if _config_error else services.store_state),15,Color("#0b6358"),Art.BLACK,true)
	var action := Rect2(30,top+161,w-60,60)
	if services.owned():
		_button("Theme",action,_t("DISABLE_DUSK" if progress.evening else "ENABLE_DUSK"),"",_toggle_evening,"gold",18)
	elif not services.price.is_empty():
		var purchase := _button("Purchase",action,_t("PURCHASE",{"price":services.price}),"",services.buy,"gold",18)
		purchase.disabled = not services.can_buy
	else:
		_button("Compare",action,_t("DISABLE_DUSK" if _preview_evening else "ENABLE_DUSK"),"",_preview_theme,"gold",17)
	if not OS.has_feature("ios"):
		_button("Restore",Rect2(30,top+233,w-60,60),_t("RESTORE"),"",services.restore,"sea",17).disabled = not services.can_restore
	timing.mark("ui_end")
	if query:
		services.open_store()


func show_hint() -> void:
	if busy:
		return
	if hints.status=="searching" or _hint_visible:
		_clear_hint()
		_explain(_solver.status)
		return
	if progress.compasses()==0 and Hints.unlocked(progress,_index+1,rules,state).is_empty() and not services.offers_ads:
		market.boost("compass")
		return
	_new_page("hint")
	_title(_t("HINT"))
	var w := _area.size.x
	var h := _area.size.y
	var card_height := 565 if services.offers_ads else 369
	var top := (h-card_height)*.5+35
	_card(Rect2(14,top,w-28,card_height))
	_balance_badge(w*.5-94,188,top+13,true)
	_label("HintAbout",Rect2(29,top+71,w-58,102),_t("HINT_ABOUT"),17,Art.INK,Art.BOLD,true)
	var free := not Hints.unlocked(progress,_index+1,rules,state).is_empty()
	var empty := progress.compasses()<=0 and not free
	var caption := _t("HINT_OPEN" if free else ("HINT_EMPTY" if empty else "HINT_COST"))
	_button("Request",Rect2(30,top+182,w-60,64),caption,"compass",_request_hint,"gold",18).disabled = empty
	_label("HintEarn",Rect2(31,top+258,w-62,96),_t("HINT_EARN"),16,Art.INK,Art.BOLD,true)
	if services.offers_ads:
		_card(Rect2(27,top+366,w-54,177),Color("#dff7f3"),16)
		_label("AdInfo",Rect2(34,top+374,w-68,73),_t(services.ad_state),16,Art.INK,Art.BOLD,true)
		_button("Watch",Rect2(36,top+458,w-72,62),_t("WATCH"),"",services.watch,"sea",16).disabled = not services.can_watch
	timing.mark("ui_end")


func _clear_hint() -> void:
	hints.cancel()
	_hint_visible = false
	_steps = []
	_hint_msg = ""
	if screen=="game" and is_instance_valid(board):
		board.guidance = ""
		board.queue_redraw()
		_hint_button.caption = _t("HINT")
		_hint_button.accessibility_name = _hint_button.caption
		_hint_button.queue_redraw()


func _request_hint(budget:=24000) -> void:
	if screen!="hint":
		return
	_steps = Hints.unlocked(progress,_index+1,rules,state)
	if _steps.is_empty() and progress.compasses()<=0:
		return
	_game()
	if not _steps.is_empty():
		_show_steps()
		return
	timing.mark("hint_start")
	hints.begin(_index+1,rules,state,budget,levels[_index].solution)
	timing.mark("hint_end")
	_hint_button.caption = _t("CANCEL")
	_hint_button.accessibility_name = _hint_button.caption
	_hint_button.queue_redraw()
	_explain(_solver.status)
	set_process(true)


func _show_steps() -> void:
	if _steps.is_empty():
		_clear_hint()
		return
	_hint_visible = true
	_hint_button.stock = progress.compasses()
	board.guidance = _steps[0]
	board.queue_redraw()
	_hint_button.caption = _t("HIDE_HINT")
	_hint_button.accessibility_name = _hint_button.caption
	_hint_button.queue_redraw()
	_explain(_solver.status)


func _instruction() -> String:
	var cursor := state
	var counts := {}
	var cargo := ""
	for action in _steps:
		var i := int(action.substr(1))
		var info := rules.apply(cursor,action)
		if not info.ok:
			return _t("HINT_UNKNOWN")
		if action[0]=="T":
			cargo = cursor[i]
		else:
			counts[i] = counts.get(i,0)+1
			if info.deliveries.size()>0:
				cargo = rules.current(cursor,info.deliveries[0])
		cursor = info.state
	if cargo.is_empty():
		return _t("HINT_UNKNOWN")
	var values := counts.values()
	var turn := ""
	if not values.is_empty():
		turn = _t("HINT_ROTATE" if values.size()==1 else "HINT_PAIR",{"n":values[0],"m":values.back()})
	return _t("HINT_CROSS" if _steps.back()[0]=="T" else "HINT_DOCK",{"turn":turn,"cargo":_t("CARGO_"+cargo)}).strip_edges()


func _advance_hint() -> void:
	timing.mark("hint_start")
	var result := hints.advance(_index+1,state)
	timing.mark("hint_end")
	if result=="searching":
		return
	if result=="ready" and screen=="game" and not busy:
		timing.mark("save_start")
		var saved := hints.commit(progress,_index+1,state)
		timing.mark("save_end")
		if saved:
			_steps = hints.steps.duplicate()
			_show_steps()
			return
		result = "failed"
	_clear_hint()
	if result!="cancelled":
		_hint_msg = _save_message("HINT_FAILED") if result=="failed" else _t("HINT_IMPOSSIBLE" if result=="impossible" else "HINT_UNKNOWN")
	_explain(_solver.status)
