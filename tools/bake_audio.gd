extends SceneTree
## Run Godot --headless --script res://tools/bake_audio.gd after editing the score.
## Original, offline pitched percussion. No audio samples or plugins.
## Each strike specifies onset and duration (ms), initial and final Hz, gain.
const RATE := 22050
const PEAK := 9200
const CUES := {
	"tap":[[0,60,830,640,.55]],
	"turn":[[0,68,265,182,.75],[52,54,329,238,.62],[98,81,392,330,.57]],
	"move":[[0,148,302,688,.56],[105,76,783,780,.36]],
	"seat":[[0,79,202,120,.89],[5,44,1010,811,.24]],
	"delivery":[[0,138,659,659,.69],[60,168,988,988,.59]],
	"multi":[[0,119,659,659,.64],[37,135,831,831,.60],[79,147,988,988,.57],[122,173,1319,1319,.51]],
	# Allow just enough time to hear the cargo arrive first.
	"win":[[112,149,494,494,.42],[187,176,659,659,.5],[268,179,831,831,.48],
		[356,275,988,988,.46],[356,254,1319,1319,.32]],
	"no":[[0,88,330,258,.54],[74,99,247,195,.61]],
	"repair":[[0,84,220,121,.87],[83,88,294,170,.79],[159,208,587,587,.52],
		[186,240,880,880,.43],[226,220,1175,1175,.37]]}

func _initialize() -> void:
	var folder := "res://assets/sfx"
	if DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(folder))!=OK:
		quit(1)
		return
	for key in CUES:
		var stream := _synthesize(CUES[key])
		stream.resource_name = key
		var err := ResourceSaver.save(stream,folder+"/"+key+".tres")
		if err!=OK:
			printerr("Unable to save ",key,": ",error_string(err))
			quit(1)
			return
	print("Baked ",CUES.size()," original mono signals, ",RATE," Hz")
	quit()

static func _synthesize(notes: Array) -> AudioStreamWAV:
	var mix := PackedFloat32Array()
	for note in notes:
		var first := roundi(note[0]*RATE*.001)
		var length := roundi(note[1]*RATE*.001)
		if mix.size()<first+length:
			mix.resize(first+length)
		var phase := 0.0
		var step: float = note[2]*TAU/RATE
		var bend: float = (note[3]-note[2])*TAU/(RATE*length)
		var amp: float = note[4]
		var decay := exp(-4.4/length)
		for i in length:
			var envelope := minf(1.0,minf(i/64.0,(length-i-1)/96.0))
			mix[first+i] += amp*envelope*(sin(phase)+.23*sin(2.01*phase)+.085*sin(3.1*phase))
			amp *= decay
			phase += step
			step += bend
	var pcm := PackedByteArray()
	pcm.resize(2*mix.size())
	var peak := .85
	for sample in mix:
		peak = maxf(peak,absf(sample))
	var gain := PEAK/peak
	for i in mix.size():
		pcm.encode_s16(i*2,roundi(mix[i]*gain))
	var clip := AudioStreamWAV.new()
	clip.mix_rate = RATE
	clip.format = AudioStreamWAV.FORMAT_16_BITS
	clip.data = pcm
	return clip
