extends SceneTree
## Godot ... --headless --path . --script res://tests/translations.gd
## Exercises the real TranslationServer, fonts and scenes, never the player profile.
const Locale = preload("res://core/locale.gd")
const Progress = preload("res://core/progress.gd")
const Pill = preload("res://ui/pill.gd")
const BLACK = preload("res://assets/black.tres")
const BOLD = preload("res://assets/bold.tres")
const QA := "res://build/qa/v0.6.0"
var errors: Array[String] = []
var fields := RegEx.new()
var raw_key := RegEx.new()
var sizes := {}
var seen_glyphs := {}
var source_ids := {}
var literal_words := {}
var screen_samples := []
var content := {}
var game


func _initialize() -> void:
	_check(fields.compile("\\{([a-zA-Z][a-zA-Z0-9_]*)\\}")==OK,"field expression")
	_check(raw_key.compile("\\b[A-Z][A-Z0-9]*(_[A-Z0-9]+)+\\b")==OK,"ID expression")
	_run.call_deferred()


func _check(ok: bool, context: String) -> void:
	if not ok:
		errors.append(context)
		printerr("FAIL ",context)


func _tokens(value: String, context: String) -> Array[String]:
	var residue := fields.sub(value,"",true)
	_check(not residue.contains("{") and not residue.contains("}"),"malformed placeholder "+context)
	var tokens: Array[String] = []
	for m in fields.search_all(value):
		tokens.append(m.get_string(1))
	tokens.sort()
	return tokens


func _check_display(value: String, context: String) -> void:
	var token := value.strip_edges()
	_check((not Locale.messages.has(token) or literal_words.has(token)) and raw_key.search(value)==null,
		"visible untranslated ID "+context+" "+value)
	_check(not value.contains("{") and not value.contains("}"),"visible placeholder "+context+" "+value)
	for character in value:
		if character in ["\n","\t"] or seen_glyphs.has(character):
			continue
		seen_glyphs[character] = true
		for font in [BLACK,BOLD]:
			_check(font.has_char(character.unicode_at(0)),"missing Nunito glyph "+character+" "+context)


func _fit(key: String, code: String, value: String) -> void:
	var spec: Array = content[key]
	var font: Font = BLACK if key.ends_with("_NAME") else BOLD
	var extent := font.get_multiline_string_size(value,HORIZONTAL_ALIGNMENT_LEFT,spec[1],spec[0],-1,
		TextServer.BREAK_MANDATORY|TextServer.BREAK_WORD_BOUND)
	var lines := roundi(extent.y/font.get_height(spec[0]))
	_check(lines<=spec[2] and extent.x<=spec[1],"%s %s %s %s"%[key,code,str(extent),value])
	if not sizes.has(key):
		sizes[key] = {"font_px":spec[0],"max_width":spec[1],"max_lines":spec[2]}
	sizes[key][code] = {"width":extent.x,"lines":lines}


func _tables() -> void:
	for n in range(1,163):
		content["LEVEL_%03d_NAME"%n] = [23,210,1]
		content["LEVEL_%03d_LESSON"%n] = [19,338,2]
	for n in range(1,13):
		content["REPAIR_%d_NAME"%n] = [22,330,2]
		content["REPAIR_%d_DESC"%n] = [16,330,1]
	var unique := {}
	var object_key := RegEx.new()
	object_key.compile('"([A-Z][A-Z0-9_]*)"\\s*:\\s*\\{')
	for path in Locale.FILES:
		var source := FileAccess.get_file_as_string(path)
		for match_key in object_key.search_all(source):
			var key := match_key.get_string(1)
			_check(not unique.has(key),"duplicate ID "+key)
			unique[key] = true
	_check(unique.size()==Locale.messages.size(),"translation ID format or duplicate")
	_check(Locale.messages.size()>content.size(),"UI table missing")
	for key in content:
		_check(Locale.messages.has(key),"missing content "+key)
	for code in Locale.LANGUAGES:
		Locale.select(code)
		_check(TranslationServer.get_locale()==code,"Godot locale "+code)
		for row in Locale.messages.values():
			if row is Dictionary and row.get(code) is String:
				literal_words[row[code]] = true
		for key in Locale.messages:
			var entry = Locale.messages[key]
			if not entry is Dictionary or not entry.get(code) is String:
				_check(false,"missing translation "+key+"/"+code)
				continue
			var value: String = entry[code]
			var tag: String = key+"/"+code
			_check(not value.strip_edges().is_empty(),"empty value "+tag)
			var actual := _tokens(value,tag)
			if code=="en" and entry.get("tr") is String:
				_check(_tokens(entry.tr,key+"/tr")==actual,"fallback field mismatch "+tag)
			var args := {}
			for slot in actual:
				args[slot] = 108
			var rendered := Locale.text(key,args)
			_check(String(TranslationServer.translate(Locale.PREFIX+key))==value,"TranslationServer lookup "+tag)
			_check(String(TranslationServer.translate(rendered))==rendered,"Godot label retranslation "+tag)
			_check(rendered==value.format(args),"format "+tag)
			_check_display(rendered,tag)
			if content.has(key):
				_fit(key,code,rendered)
	_check_display("ÇĞİÖŞÜçğıöşü","Turkish alphabet")


func _source_keys() -> void:
	# Include inactive prompts and error branches that the scene sample won't
	# reach. Dynamic LEVEL and REPAIR keys are expanded explicitly in _tables.
	var literal := RegEx.new()
	literal.compile('"([A-Z][A-Z0-9]*(?:_[A-Z0-9]+)+)"')
	var direct := RegEx.new()
	direct.compile('(?:Locale\\.text|\\btr|\\b_t)\\(\\s*"([A-Z][A-Z0-9_]*)"')
	var sources := ["res://main.gd"]
	for script in DirAccess.get_files_at("res://ui"):
		if script.ends_with(".gd"):
			sources.append("res://ui/"+script)
	for path in sources:
		var text := FileAccess.get_file_as_string(path)
		for expression in [literal,direct]:
			for found in expression.search_all(text):
				var key: String = found.get_string(1)
				if key.ends_with("_"):
					continue
				source_ids[key] = true
				_check(Locale.messages.has(key),"missing ID "+key+" in "+path)


func _visit(node: Node) -> void:
	if node is Control:
		if not node.is_visible_in_tree():
			return
		if node is Label:
			_check_display(node.text,node.name)
		if node is Pill:
			_check_display(node.caption,node.name)
		_check_display(node.accessibility_name,node.name)
	for child in node.get_children():
		_visit(child)


func _inspect(label: String) -> void:
	await process_frame
	await process_frame
	_visit(game)
	screen_samples.append(Locale.lang+"/"+label)


func _scenes(code: String) -> void:
	var filename := "user://translations-%s-%s.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
	var profile := Progress.new(filename)
	profile.language = code
	profile.sound = false
	profile.large = true
	_check(profile.save(),"isolated profile")
	game = load("res://main.tscn").instantiate()
	game.save_path = filename
	root.add_child(game)
	await _inspect("menu")
	_check(Locale.lang==code,"saved language on startup")
	game.show_settings()
	await _inspect("settings")
	game.show_levels()
	await _inspect("levels")
	game.show_port()
	await _inspect("port")
	for id in [19,24,108,1]:
		game.start_level(id-1)
		await _inspect("level-%d"%id)
		_check(game.find_child("Name",true,false).text==Locale.text("LEVEL_%03d_NAME"%id),"title %d"%id)
		_check(game.find_child("Lesson",true,false).text==Locale.text("LEVEL_%03d_LESSON"%id),"lesson %d"%id)
	game._move("R0")
	var limit := Time.get_ticks_msec()+4000
	while game.busy and Time.get_ticks_msec()<limit:
		await process_frame
	_check(game.screen=="result","localized result")
	await _inspect("result")
	game.queue_free()
	await process_frame
	_check(Progress.erase_profile(filename)==OK,"cleanup")


func _run() -> void:
	root.size = Vector2i(360,640)
	await process_frame
	for pair in [["tr-TR","tr"],["TR_tr","tr"],["tr","tr"],["en_US","en"],["es-MX","en"],["","en"]]:
		_check(Locale.choose(pair[0])==pair[1],"device locale "+pair[0])
	Locale.install()
	Locale.install()
	_tables()
	_source_keys()
	if not OS.get_cmdline_user_args().has("--tables-only") and errors.is_empty():
		for code in Locale.LANGUAGES:
			await _scenes(code)
	_check(Locale.missing.is_empty(),"unresolved runtime IDs "+str(Locale.missing))
	var report := {"languages":Locale.LANGUAGES,"messages_per_language":Locale.messages.size(),
		"content_per_language":content.size(),"unique_glyphs":seen_glyphs.size(),"large_text":sizes,
		"inspected_scenes":screen_samples,"literal_ui_ids":source_ids.size(),
		"missing":Locale.missing,"errors":errors,"passed":errors.is_empty(),
		"catalog_sha256":{}}
	for path in Locale.FILES:
		report.catalog_sha256[path] = FileAccess.get_sha256(path)
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(QA))
	var name := "translations.json" if not screen_samples.is_empty() else "translation-tables.json"
	var file := FileAccess.open(QA+"/"+name,FileAccess.WRITE)
	file.store_string(JSON.stringify(report,"  "))
	file.close()
	print("TR/EN ",Locale.messages.size()," keys per language, ",seen_glyphs.size()," glyphs, ",
		screen_samples.size()," screens, ",errors.size()," failures")
	quit(0 if errors.is_empty() else 1)
