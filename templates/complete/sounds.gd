extends Node
## Short sounds and a little music, made here, so the game needs no files. Every button makes a sound by itself.
## For your own music: $Music.stream = preload("res://music.ogg").

const RATE := 22050
const SOUNDS := { # The pitches, and the seconds that each takes.
	"focus": [[660.0], 0.03],
	"press": [[520.0, 780.0], 0.04],
	"star": [[988.0, 1319.0, 1319.0], 0.07],
	"hit": [[300.0, 180.0, 90.0], 0.07],
	"finish": [[523.0, 659.0, 784.0, 1047.0, 784.0, 1047.0], 0.12],
}
const CHORDS := [[220.0, 261.6, 329.6, 440.0], [174.6, 220.0, 261.6, 349.2], [261.6, 329.6, 392.0, 523.3], [196.0, 246.9, 293.7, 392.0]]
const NOTE := 0.22 # Seconds of a note of the music.

var _players := {}
var _music := AudioStreamPlayer.new()
var _making := -1


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	for sound: String in SOUNDS:
		var player := AudioStreamPlayer.new()
		player.name = sound.capitalize()
		player.bus = &"Sound"
		player.volume_db = -14.0
		player.stream = _to_stream(sound, _notes(SOUNDS[sound][0], SOUNDS[sound][1]))
		add_child(player)
		_players[sound] = player
	_music.name = "Music"
	_music.bus = &"Music"
	_music.volume_db = -20.0
	add_child(_music)
	_making = WorkerThreadPool.add_task(_make_music)
	get_tree().node_added.connect(_on_node_added)


func play(sound: String) -> void:
	_players[sound].play()


func _on_node_added(node: Node) -> void:
	if node is BaseButton:
		node.pressed.connect(play.bind("press"))
		node.focus_entered.connect(play.bind("focus"))


func _make_music() -> void:
	var notes: Array[float] = []
	for chord: Array in CHORDS:
		for i in [0, 1, 2, 3, 2, 1, 2, 1]:
			notes.append(chord[i])
	var stream := _to_stream("music", _notes(notes, NOTE))
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = int(RATE * NOTE) * notes.size()
	_play_music.call_deferred(stream)


func _play_music(stream: AudioStreamWAV) -> void:
	_music.stream = stream
	_music.play()


func _exit_tree() -> void:
	WorkerThreadPool.wait_for_task_completion(_making)


func _notes(pitches: Array, length: float) -> PackedByteArray:
	var count := int(RATE * length)
	var data := PackedByteArray()
	data.resize(count * 2 * pitches.size())
	var at := 0
	for pitch: float in pitches:
		for i in count:
			var turn := i * pitch / RATE
			var fade := minf(1.0, i / 60.0) * (1.0 - float(i) / count)
			data.encode_s16(at, int((sin(turn * TAU) * 0.7 + sin(turn * TAU * 2.0) * 0.2) * fade * 16000.0))
			at += 2
	return data


func _to_stream(title: String, data: PackedByteArray) -> AudioStreamWAV:
	var stream := AudioStreamWAV.new()
	stream.resource_name = title # So that an agent that plays reads which sound it was.
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.data = data
	return stream
