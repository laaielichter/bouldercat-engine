extends Node
## Short sounds, made here from sine waves, so the game needs no sound files.

const RATE := 22050
const NOTES := {"jump": [392.0, 587.0], "fish": [880.0, 1320.0], "smooth": [523.0, 659.0, 784.0, 1047.0], "land": [95.0], "caught": [330.0, 262.0, 196.0, 131.0]}

var _players := {}


func _ready() -> void:
	for sound: String in NOTES:
		var player := AudioStreamPlayer.new()
		player.stream = _make(NOTES[sound], 0.05 if sound == "fish" else 0.09)
		player.stream.resource_name = sound
		player.volume_db = -12.0
		player.max_polyphony = 3
		add_child(player)
		_players[sound] = player


func play(sound: String) -> void:
	_players[sound].play()


func _make(notes: Array, length: float) -> AudioStreamWAV:
	var data := PackedByteArray()
	var each := int(RATE * length)
	var tail := int(RATE * 0.12)
	data.resize((each * notes.size() + tail) * 2)
	for i in floori(data.size() / 2.0):
		var note := mini(floori(float(i) / each), notes.size() - 1)
		var into := float(i - note * each) / RATE
		var value := sin(TAU * float(notes[note]) * into) * exp(-into * 14.0) * minf(1.0, into * 400.0)
		data.encode_s16(i * 2, int(value * 20000.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.data = data
	return stream
