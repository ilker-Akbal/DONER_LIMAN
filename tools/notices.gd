extends SceneTree
## Regenerate the bundled dependency notices after an engine or font upgrade.
func _initialize() -> void:
	var lines := PackedStringArray(["Döner Liman 0.6.0",
		"Özgün liman, yük, gemi, arayüz ve simge çizimleri GDScript ile üretildi. Kaynak ui/ ve tools/bake.gd.",
		"Dokuz özgün efekt tools/bake_audio.gd ile sentezlendi. Haricî ses örneği kullanılmadı.",
		"Original game graphics and sound effects are part of Döner Liman. No additional third-party sound or artwork.",
		"Godot Engine", Engine.get_license_text(), "\nNunito",
		FileAccess.get_file_as_string("res://assets/OFL.txt"), "\nGodot Engine dependencies"])
	for component in Engine.get_copyright_info():
		lines.append("\n"+component.name)
		for part in component.parts:
			for owner in part.copyright:
				lines.append("Copyright "+owner)
			lines.append("License: "+part.license)
	var licenses := Engine.get_license_info()
	for key in licenses:
		lines.append("\n"+key+"\n"+licenses[key])
	var folder := "res://build/v%s" % ProjectSettings.get_setting("application/config/version")
	for path in [folder+"/windows",folder+"/android"]:
		DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(path))
		var file := FileAccess.open(path+"/LISANSLAR.txt",FileAccess.WRITE)
		if file==null:
			quit(1)
			return
		file.store_string("\n".join(lines))
		if path.ends_with("/android") and FileAccess.file_exists("res://android/SDK_NOTICES.txt"):
			file.store_string("\n"+FileAccess.get_file_as_string("res://android/SDK_NOTICES.txt"))
		file.close()
	quit()
