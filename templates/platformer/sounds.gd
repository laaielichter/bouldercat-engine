extends Node
## Short sounds, made here, so the game needs no sound files. Each goes from one pitch to the next.

const RATE := 22050
const SOUNDS := {
	"jump": [[260.0, 520.0], 0.12],
	"coin": [[988.0, 1319.0, 1319.0], 0.07],
	"stomp": [[300.0, 90.0], 0.12],
	"fall": [[440.0, 330.0, 220.0, 110.0], 0.1],
	"lantern": [[523.0, 659.0, 784.0], 0.09],
	"finish": [[523.0, 659.0, 784.0, 1047.0, 784.0, 1047.0], 0.12],
}
const GLIDES := ["jump", "stomp", "fall"]

var _players := {}


func _ready() -> void:
	for sound: String in SOUNDS:
		var player := AudioStreamPlayer.new()
		player.name = sound.capitalize()
		player.stream = _make(SOUNDS[sound][0], SOUNDS[sound][1], sound in GLIDES)
		player.volume_db = -14.0
		add_child(player)
		_players[sound] = player


func play(sound: String) -> void:
	_players[sound].play()


func _make(notes: Array, length: float, glides: bool) -> AudioStreamWAV:
	var count := int(RATE * length * notes.size())
	var data := PackedByteArray()
	data.resize(count * 2)
	var turn := 0.0
	for i in count:
		var along := float(i) / count * notes.size()
		var note := int(along)
		var pitch: float = notes[note]
		if glides:
			pitch = lerpf(pitch, notes[mini(note + 1, notes.size() - 1)], along - note)
		turn = fmod(turn + pitch / RATE, 1.0)
		var wave := (1.0 if turn < 0.5 else -1.0) * 0.35 + sin(turn * TAU) * 0.65
		var fade := minf(1.0, i / 60.0) * (1.0 - float(i) / count)
		data.encode_s16(i * 2, int(wave * fade * 16000.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.data = data
	return stream
