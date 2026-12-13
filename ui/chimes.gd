extends Node
## Original effects, generated once by tools/bake_audio.gd. Two lanes let
## the victory chord follow the last delivery without piling up tails.
const KEYS := ["tap","turn","move","seat","delivery","multi","win","no","repair"]
const PULSES := {"turn":12, "move":14, "no":23, "win":28, "repair":32}
const TOKEN_WINDOW := 64
static var _clips := {}
var _voices: Array[AudioStreamPlayer] = []
var enabled := true:
	set(value):
		enabled = value
		if not enabled:
			_silence()
var volume := 75:
	set(value):
		volume = clampi(value,0,100)
		if volume==0:
			_silence()
		for player in _voices:
			player.volume_db = linear_to_db(maxf(.001,volume/100.0))
var vibration := false
var _lost_focus := false
var _paused := false
var _suspended := false
var _recent := {}
var _last_cue := {}
var _last_pulse := -100000
var _requests := {}
var _sounded := {}
var _haptics := {}
var _duplicates := 0
var _init_us := 0
var _max_play_us := 0
var _android_log := false


func _ready() -> void:
	var start := Time.get_ticks_usec()
	_android_log = OS.is_debug_build() and OS.get_name()=="Android"
	if _clips.is_empty():
		for key in KEYS:
			_clips[key] = load("res://assets/sfx/%s.tres"%key)
	for lane in 2:
		var voice := AudioStreamPlayer.new()
		voice.name = "Accent" if lane else "Action"
		voice.volume_db = linear_to_db(maxf(.001,volume/100.0))
		voice.max_polyphony = 1
		_voices.append(voice)
		add_child(voice)
	_init_us = Time.get_ticks_usec()-start
	if _android_log:
		print("DL_AUDIO started_us=",start," cost_us=",_init_us)


func configure(progress: RefCounted) -> void:
	enabled = progress.sound
	volume = progress.volume
	vibration = progress.vibration


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_PAUSED: _paused = true
		NOTIFICATION_APPLICATION_RESUMED: _paused = false
		NOTIFICATION_APPLICATION_FOCUS_OUT: _lost_focus = true
		NOTIFICATION_APPLICATION_FOCUS_IN: _lost_focus = false
		_: return
	var silent := _paused or _lost_focus
	if silent!=_suspended:
		_suspended = silent
		if _suspended:
			_silence()
		if _android_log:
			print("DL_AUDIO suspended=",_suspended," us=",Time.get_ticks_usec())


func _silence() -> void:
	for voice in _voices:
		voice.stop()


func _pulse(ms: int) -> bool:
	if not (OS.has_feature("android") or OS.has_feature("ios")):
		return false
	Input.vibrate_handheld(ms,.4)
	return true # Requested; actual physical response is not observable.


func play(key: String, token := "") -> bool:
	if not _clips.has(key) or _voices.is_empty():
		return false
	var start := Time.get_ticks_usec()
	_requests[key] = _requests.get(key,0)+1
	if token!="":
		var id := key+"/"+token
		if _recent.has(id):
			_duplicates += 1
			return false
		if _recent.size()>=TOKEN_WINDOW:
			_recent.erase(_recent.keys()[0])
		_recent[id] = true
	# Ignore late signals for muted/backgrounded events instead of replaying
	# them on resume. Only UI and invalid-input repeats are rate limited.
	if _suspended:
		return false
	if key in ["tap","no"] and start-int(_last_cue.get(key,-90000))<70000:
		return false
	_last_cue[key] = start
	var sounded := enabled and volume>0
	if sounded:
		var voice := _voices[1 if key in ["win","repair"] else 0]
		voice.stop()
		voice.stream = _clips[key]
		voice.play()
		_sounded[key] = _sounded.get(key,0)+1
	var haptic := false
	if vibration and PULSES.has(key) and start-_last_pulse>=90000:
		haptic = _pulse(PULSES[key])
		if haptic:
			_haptics[key] = _haptics.get(key,0)+1
			_last_pulse = start
	var elapsed := Time.get_ticks_usec()-start
	_max_play_us = maxi(_max_play_us,elapsed)
	if _android_log:
		print("DL_AUDIO event=",key," us=",start," cost_us=",elapsed," sounded=",sounded," haptic=",haptic)
	return sounded or haptic


func stats() -> Dictionary:
	return {"requested":_requests.duplicate(),"sounded":_sounded.duplicate(),"haptic_calls":_haptics.duplicate(),
		"duplicates":_duplicates,"suspended":_suspended,"init_us":_init_us,"max_play_us":_max_play_us}
