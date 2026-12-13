extends RefCounted
## Microseconds since this engine process started. Never cross clock domains.
var android_log := OS.is_debug_build() and OS.get_name()=="Android"
var enabled := android_log
var events: Array = []
var _draw_pending := false


func mark(event: String) -> void:
	if not enabled:
		return
	var stamp := Time.get_ticks_usec()
	if android_log:
		print("DL_TIME ",event," ",stamp)
	else:
		events.append({"event":event,"us":stamp})
	if not _draw_pending and event in ["ready_end","input","state","settled","ui_end","feedback","app_resumed"]:
		_draw_pending = true
		RenderingServer.frame_post_draw.connect(_drawn,CONNECT_ONE_SHOT)


func _drawn() -> void:
	_draw_pending = false
	mark("post_draw")
