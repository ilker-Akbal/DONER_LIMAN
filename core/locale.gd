extends RefCounted
## The data files pair the two versions of each message for review. Godot
## Translation resources handle lookup. IDs never depend on displayed text.
const FILES := ["res://i18n/content.json", "res://i18n/ui.json"]
const LANGUAGES := ["tr","en"]
# Avoid a second pass on already rendered English captions such as "PORT".
const PREFIX := "DL_"
static var messages := {}
static var lang := "en"
static var missing: Array[String] = []


static func choose(device_locale: String) -> String:
	var code := device_locale.strip_edges().to_lower().replace("-","_").get_slice("_",0)
	return code if code in LANGUAGES else "en"


static func install() -> void:
	if not messages.is_empty():
		return
	for path in FILES:
		var table = JSON.parse_string(FileAccess.get_file_as_string(path))
		if not table is Dictionary:
			push_error("Translation catalog cannot be loaded: "+path)
			continue
		for key in table:
			if messages.has(key):
				push_error("Duplicate translation ID: "+key)
				continue
			messages[key] = table[key]
	for code in LANGUAGES:
		var catalog := Translation.new()
		catalog.locale = code
		for key in messages:
			var entry = messages[key]
			if not entry is Dictionary or not entry.get(code) is String or entry[code].strip_edges().is_empty():
				push_error("Empty translation: %s/%s" % [key,code])
				continue
			catalog.add_message(PREFIX+key,entry[code])
		TranslationServer.add_translation(catalog)
	select(OS.get_locale())


static func select(code: String) -> void:
	lang = choose(code)
	TranslationServer.set_locale(lang)


static func text(key: String, args: Dictionary = {}) -> String:
	var id := PREFIX+key
	var value := String(TranslationServer.translate(id))
	if not messages.has(key) or value.is_empty() or value==id:
		if key not in missing:
			missing.append(key)
			push_error("Missing translation: "+key)
		return "…"
	return value if args.is_empty() else value.format(args)
