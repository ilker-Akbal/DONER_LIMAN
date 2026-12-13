extends SceneTree
## Run the real sound node in a separate process using --headless, with
## synthetic application notifications. Never vibrates physical hardware.
const Chimes = preload("res://ui/chimes.gd")
const Score = preload("res://tools/bake_audio.gd")
const Progress = preload("res://core/progress.gd")
const QA := "res://build/qa/v0.6.0"
var failed := []
var checks := []
var clips := {}
var mixed := {}
var profile: String


class SimulatedHaptics:
	extends "res://ui/chimes.gd"
	var durations := []

	func _pulse(ms: int) -> bool:
		durations.append(ms)
		return true


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, msg: String) -> void:
	if condition:
		checks.append(msg)
	else:
		failed.append(msg)
		printerr("FAIL ",msg)


func _playing(node: Chimes) -> int:
	var n := 0
	for voice in node._voices:
		n += int(voice.playing)
	return n


func _inspect_clips() -> void:
	var hashes := {}
	for key in ["tap","turn","move","seat","delivery","multi","no","win","repair"]:
		var stream: AudioStreamWAV = Chimes._clips[key]
		var pcm := stream.data
		var peak := 0
		for i in pcm.size()>>1:
			peak = maxi(peak,absi(pcm.decode_s16(2*i)))
		var hash := HashingContext.new()
		hash.start(HashingContext.HASH_SHA256)
		hash.update(pcm)
		var digest := hash.finish().hex_encode()
		_check(pcm==Score._synthesize(Score.CUES[key]).data and stream.mix_rate==Score.RATE,
			"Baked data matches generator for "+key)
		_check(peak>1500 and peak<=Score.PEAK and stream.get_length()<=.7,"Bounded signal "+key)
		_check(pcm.decode_s16(0)==0 and pcm.decode_s16(pcm.size()-2)==0,"Endpoints at rest "+key)
		_check(not hashes.has(digest),"Distinct synthesized clip "+key)
		hashes[digest] = true
		clips[key] = {"peak":peak,"length_s":stream.get_length(),"pcm_sha256":digest}


func _sample_mix(node: Chimes) -> void:
	# Capture the Godot effect bus in this test process only. No microphone
	# or system audio is sampled. Isolate one long cue from the burst tests.
	var slot := AudioServer.bus_count
	AudioServer.add_bus()
	AudioServer.set_bus_name(slot,"SoundTest")
	var capture := AudioEffectCapture.new()
	capture.buffer_length = 1.0
	AudioServer.add_bus_effect(slot,capture)
	for voice in node._voices:
		voice.bus = "SoundTest"
	for v in [100,40,0]:
		node.volume = v
		capture.clear_buffer()
		node.play("repair","gain%d"%v)
		var until := Time.get_ticks_msec()+550
		while Time.get_ticks_msec()<until:
			await process_frame
		var frames := capture.get_frames_available()
		var peak := 0.0
		if frames>0:
			for frame in capture.get_buffer(frames):
				peak = maxf(peak,maxf(absf(frame.x),absf(frame.y)))
		mixed[str(v)] = {"frames":frames,"peak":peak}
	for voice in node._voices:
		voice.bus = "Master"
	AudioServer.remove_bus(slot)
	_check(mixed["100"].peak>.05 and mixed["100"].peak<1.0,"Captured a non-clipped Godot bus signal")
	_check(mixed["40"].peak>.2*mixed["100"].peak and mixed["40"].peak<.55*mixed["100"].peak,"Volume affects the mix")
	_check(mixed["0"].frames>0 and mixed["0"].peak==0.0,"No sound at zero volume")


func _run() -> void:
	profile = "user://audio-test-%d-%d.cfg"%[OS.get_process_id(),Time.get_ticks_usec()]
	var prefs := Progress.new(profile)
	var node := Chimes.new()
	root.add_child(node)
	_inspect_clips()
	_check(node.enabled and not node.vibration and node.volume==75,"Default sound and opt-in vibration")
	prefs.volume = 40
	node.configure(prefs)
	for voice in node._voices:
		_check(is_equal_approx(db_to_linear(voice.volume_db),.4) and voice.max_polyphony==1,"Single voice at requested gain "+voice.name)
	_check(node._voices.size()==2 and node._voices.size()*Score.PEAK<32767,"Two bounded lanes leave headroom")
	_check(node.play("turn","first") and not node.play("turn","first"),"Single motion request for duplicate signal")
	_check(node.play("multi","first") and node.play("win","first"),"Final delivery can ring under the victory chord")
	_check(not node.play("multi","first") and not node.play("win","first"),"No repeated win or delivery")
	_check(_playing(node)==2,"Both lanes active")
	_check(node.stats().sounded=={"turn":1,"multi":1,"win":1},"One actual start for each event")
	_check(node.stats().haptic_calls.is_empty(),"No default vibration")
	node.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	node.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_check(node.stats().suspended and _playing(node)==0 and not node.play("no","stale"),"Background clears active voices")
	node.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_check(node.stats().suspended and not node.play("repair","interrupted"),"Resume waits for focus")
	node.notification(Node.NOTIFICATION_APPLICATION_FOCUS_IN)
	_check(not node.stats().suspended and _playing(node)==0 and not node.play("no","stale") and
		not node.play("repair","interrupted"),"No late sound after resume")
	node.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	node.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_check(node.play("repair","new") and not node.play("repair","new"),"New event allowed after isolated pause/resume")
	node.enabled = false
	_check(not node.play("turn","muted") and _playing(node)==0,"Mute stops voices and blocks new requests")
	node.enabled = true
	node.volume = 0
	_check(not node.play("delivery","zero") and _playing(node)==0,"Zero volume does not start playback")
	node.volume = 100
	_check(node.play("no") and not node.play("no"),"Reject cue burst throttled")
	_check(node.play("tap") and not node.play("tap"),"UI tap burst throttled")
	for i in 120:
		node.play("turn",str(i))
		node.play("seat",str(i))
	_check(_playing(node)<=2 and node._recent.size()<=Chimes.TOKEN_WINDOW,"Voice and duplicate tracking bounds under bursts")
	prefs.vibration = true
	prefs.sound = false
	prefs.volume = 28
	_check(prefs.save(),"Save independent preferences")
	prefs = Progress.new(profile)
	node.configure(prefs)
	_check(not node.enabled and node.vibration and node.volume==28,"Muted level and vibration recover on reopen")
	if OS.get_name()=="Windows":
		_check(not node.play("move","desktop") and node.stats().haptic_calls.is_empty(),"Desktop no-op for unsupported vibration")
	var fake := SimulatedHaptics.new()
	root.add_child(fake)
	fake.configure(prefs)
	_check(fake.play("turn","1") and not fake.play("turn","1") and fake.durations.size()==1 and
		fake.stats().sounded.is_empty(),"Simulated pulse once even when muted")
	_check(not fake.play("turn","2") and fake.durations.size()==1,"Rapid pulse limited")
	fake.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	# Production cooldowns use wall time, independent of the simulated frame delta.
	var until := Time.get_ticks_msec()+120
	while Time.get_ticks_msec()<until:
		await process_frame
	_check(not fake.play("repair","3") and fake.durations.size()==1,"Background haptic blocked")
	fake.notification(Node.NOTIFICATION_APPLICATION_RESUMED)
	_check(not fake.play("repair","3") and fake.play("repair","4") and fake.durations.size()==2,
		"Simulated haptic resume accepts only a fresh event")
	fake.vibration = false
	until = Time.get_ticks_msec()+120
	while Time.get_ticks_msec()<until:
		await process_frame
	_check(not fake.play("win","5") and fake.durations.size()==2,"Disabled haptics independent of cooldown")
	node.enabled = true
	await _sample_mix(node)
	_check(Progress.erase_profile(profile)==OK,"Remove isolated profile")
	var report := {"engine":Engine.get_version_info().string,"source_sha256":FileAccess.get_sha256("res://ui/chimes.gd"),
		"os":OS.get_name(),"driver":AudioServer.get_driver_name(),
		"method":"Godot headless. PCM, AudioStreamPlayer states, synthetic pause/resume, simulated pulse adapter. No physical audio or vibration judgment.",
		"checks":checks,"stats":node.stats(),"clips":clips,"simulated_pulses_ms":fake.durations,"mixed":mixed,
		"errors":failed,"passed":failed.is_empty()}
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(QA))
	var out := FileAccess.open(QA+"/audio.json",FileAccess.WRITE)
	out.store_string(JSON.stringify(report,"  "))
	out.close()
	print("Audio: ",checks.size()," passed, ",failed.size()," failed, startup ",node.stats().init_us," us")
	node.queue_free()
	fake.queue_free()
	await process_frame
	quit(0 if failed.is_empty() else 1)
