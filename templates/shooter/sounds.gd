class_name Sounds
extends Node
## Every sound and the music, made here, so the game needs no sound files.

const RATE := 22050
const BEAT := 0.5 # Seconds: 120 beats per minute.
const BEATS := 8

## How much is going on, from 0 to 1. The drums come in with it.
var heat := 0.0

var _here := {} # Of each name: the player for a sound without a place.
var _there: Array[AudioStreamPlayer3D] = []
var _streams := {}
var _music: AudioStreamPlayer
var _layers := AudioStreamSynchronized.new()
var _now := 0.0
var _random := RandomNumberGenerator.new()


func _ready() -> void:
	_random.seed = 11
	# Of each sound: seconds, pitch at the start and the end, how much of it is a tone, how dull the noise is, loudness.
	for sound: Array in [
		["rifle", 0.13, 190.0, 60.0, 0.4, 0.55, 0.75], ["scatter", 0.34, 130.0, 38.0, 0.5, 0.35, 1.0], ["rocket", 0.5, 95.0, 45.0, 0.45, 0.12, 1.0],
		["explode", 0.9, 75.0, 24.0, 0.45, 0.1, 1.0], ["break", 0.45, 150.0, 40.0, 0.3, 0.3, 0.9], ["bolt", 0.22, 980.0, 240.0, 0.85, 0.5, 0.5], ["big_bolt", 0.5, 330.0, 70.0, 0.8, 0.3, 0.8],
		["tick", 0.045, 1900.0, 1500.0, 0.9, 0.9, 0.5], ["weak", 0.07, 2600.0, 2100.0, 0.95, 0.9, 0.6], ["kill", 0.2, 700.0, 1400.0, 0.95, 0.9, 0.6], ["hurt", 0.22, 170.0, 80.0, 0.6, 0.2, 0.9],
		["click", 0.05, 420.0, 260.0, 0.4, 0.8, 0.5], ["loaded", 0.09, 300.0, 620.0, 0.5, 0.8, 0.5], ["dash", 0.26, 260.0, 520.0, 0.15, 0.25, 0.6], ["pad", 0.4, 160.0, 760.0, 0.8, 0.4, 0.7],
		["jump", 0.09, 210.0, 300.0, 0.5, 0.3, 0.3], ["land", 0.12, 110.0, 50.0, 0.4, 0.2, 0.5], ["step", 0.05, 120.0, 70.0, 0.3, 0.25, 0.25], ["take", 0.22, 520.0, 1040.0, 1.0, 1.0, 0.5],
		["arrive", 0.8, 90.0, 340.0, 0.7, 0.3, 0.6], ["wave", 0.7, 220.0, 440.0, 1.0, 1.0, 0.6], ["won", 1.2, 330.0, 990.0, 1.0, 1.0, 0.6], ["lost", 1.2, 300.0, 60.0, 0.9, 0.5, 0.7]]:
		_streams[sound[0]] = _shot(sound[1], sound[2], sound[3], sound[4], sound[5], sound[6])
		var player := AudioStreamPlayer.new()
		player.stream = _streams[sound[0]]
		player.volume_db = -11.0
		player.max_polyphony = 4
		add_child(player)
		_here[sound[0]] = player
	for i in 10:
		var player := AudioStreamPlayer3D.new()
		player.unit_size = 14.0
		player.volume_db = -5.0
		player.max_distance = 120.0
		add_child(player)
		_there.append(player)
	# Three layers that run together, so that one can come in without the others missing a beat.
	_layers.stream_count = 3
	for i in 3:
		_layers.set_sync_stream(i, _layer([_deep, _drums, _high][i]))
		_layers.set_sync_stream_volume(i, -60.0)
	_music = AudioStreamPlayer.new()
	_music.stream = _layers
	_music.volume_db = -15.0
	add_child(_music)
	_music.play()


func play(sound: String, pitch := 1.0) -> void:
	var player: AudioStreamPlayer = _here[sound]
	player.pitch_scale = pitch * _random.randf_range(0.96, 1.04)
	player.play()


## The same sounds, but from a place in the world: you hear on which side a robot shoots.
func play_at(sound: String, place: Vector3) -> void:
	for player in _there:
		if not player.playing:
			player.stream = _streams[sound]
			player.pitch_scale = _random.randf_range(0.94, 1.06)
			player.position = place
			player.play()
			return


func _process(delta: float) -> void:
	_now = move_toward(_now, heat, delta * 0.5)
	_layers.set_sync_stream_volume(0, linear_to_db(0.35 + 0.4 * _now))
	_layers.set_sync_stream_volume(1, linear_to_db(clampf(_now * 1.6, 0.0001, 0.9)))
	_layers.set_sync_stream_volume(2, linear_to_db(clampf(_now * 1.5 - 0.6, 0.0001, 0.6)))


func _shot(seconds: float, from: float, to: float, tone: float, open: float, loud: float) -> AudioStreamWAV:
	var values := PackedFloat32Array()
	var count := int(RATE * seconds)
	values.resize(count)
	var turn := 0.0
	var noise := 0.0
	for i in count:
		var part := float(i) / count
		turn += lerpf(from, to, sqrt(part)) / RATE
		noise = lerpf(noise, _random.randf_range(-1, 1), open)
		values[i] = (sin(turn * TAU) * tone + noise * (1.0 - tone) * (2.2 - open)) * pow(1.0 - part, 2.0) * minf(1.0, i / 24.0) * loud * 0.8
	return _stream(values)


func _layer(add: Callable) -> AudioStreamWAV:
	var values := PackedFloat32Array()
	values.resize(int(RATE * BEAT * BEATS))
	add.call(values)
	var stream := _stream(values)
	stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
	stream.loop_end = values.size()
	return stream


# A low line in eighths: A, A, C, G.
func _deep(values: PackedFloat32Array) -> void:
	for note in BEATS * 2:
		@warning_ignore("integer_division")
		var pitch: float = [55.0, 55.0, 65.4, 49.0][note / 4] * (2.0 if note % 8 in [3, 6] else 1.0)
		_add(values, note * BEAT / 2.0, BEAT * 0.48, func(t: float, part: float) -> float:
			var turn := fmod(t * pitch, 1.0)
			return (turn * 2.0 - 1.0 + sin(turn * TAU) * 1.4) * 0.26 * (1.0 - part) * minf(1.0, part * 40.0))


func _drums(values: PackedFloat32Array) -> void:
	for beat in BEATS:
		_add(values, beat * BEAT, 0.2, func(t: float, part: float) -> float: return sin(TAU * (45.0 * t + 2.6 * (1.0 - exp(-t * 32.0)))) * (1.0 - part) * 0.75)
		_add(values, (beat + 0.5) * BEAT, 0.05, func(_t: float, part: float) -> float: return _random.randf_range(-0.22, 0.22) * (1.0 - part))
		if beat % 2 == 1:
			_add(values, beat * BEAT, 0.16, func(t: float, part: float) -> float: return (_random.randf_range(-0.4, 0.4) + sin(t * TAU * 190.0) * 0.2) * pow(1.0 - part, 2.0))


# Quick notes high up, for when it gets hard.
func _high(values: PackedFloat32Array) -> void:
	for note in BEATS * 4:
		var pitch: float = [440.0, 523.3, 659.3, 880.0, 659.3, 523.3][note % 6]
		_add(values, note * BEAT / 4.0, BEAT * 0.22, func(t: float, part: float) -> float: return (0.16 if fmod(t * pitch, 1.0) < 0.3 else -0.07) * pow(1.0 - part, 1.5) * minf(1.0, part * 30.0))


func _add(values: PackedFloat32Array, start: float, seconds: float, wave: Callable) -> void:
	var from := int(start * RATE)
	var count := int(seconds * RATE)
	for i in mini(count, values.size() - from):
		values[from + i] += wave.call(float(i) / RATE, float(i) / count)


func _stream(values: PackedFloat32Array) -> AudioStreamWAV:
	var data := PackedByteArray()
	data.resize(values.size() * 2)
	for i in values.size():
		data.encode_s16(i * 2, int(clampf(values[i], -1.0, 1.0) * 32000.0))
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS
	stream.mix_rate = RATE
	stream.data = data
	return stream
