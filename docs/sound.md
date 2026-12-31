# Sounds and music

You can't hear, and a game without sound feels unfinished. `sound` makes what a game needs, without the internet and without
recordings, and tells in words how something sounds.

```sh
./bouldercat sound my_game                                              # all kinds, and how the sounds of the game sound
./bouldercat sound my_game sounds/jump.wav --make jump
./bouldercat sound my_game sounds/step.wav --make step --count 4        # step_1.wav to step_4.wav, each a little different
./bouldercat sound my_game sounds/theme.wav --music calm --seconds 60
./bouldercat sound my_game sounds/jump.wav                              # how this one sounds
```

What comes out is yours: no license, no name to mention.

## Making a sound

There are 33 kinds, from `jump`, `coin` and `explosion` to `click`, `win` and loops such as `rain` and `engine`. `--seed 2` gives
another one of the same kind, `--higher 1.5` a higher one, and `--seconds 0.4` a longer or shorter one. `--count` makes several that
differ: a step, a shot or a hit that is the same every time soon annoys.

The answer describes it, so you can judge whether it fits:

```json
{"file": "res://sounds/jump.wav", "made": "jump", "seconds": 0.19,
 "sounds": "begins at once and fades, a tone that rises from 263 Hz (C4) to 421 Hz (G#4), dark",
 "loudness": -17.1, "peak_db": -6.0, "course": "9987654322100000", "pitches": "263 264 280 297 315 334 354 376 398 421",
 "loop": false, "starts_after": 0.0}
```

`course` is how loud it is from its beginning to its end, from 0 to 9. `pitches` are in Hz, with `-` where there is only noise.
`loudness` is in LUFS, measured as radio does it: 10 more sounds about twice as loud.

## A sound of your own

`recipe` in the answer is what the sound was made of. Change it and give it back, as text or as a file:

```sh
./bouldercat sound my_game sounds/blip.wav --recipe '{"layers": [{"wave": "square", "pitch": [400, 900], "loud": [[0, 1], [0.2, 0]]}]}'
```

A recipe has `layers`, which sound together, and if you like `room` (0 to 1, how much the walls answer), `level` (how loud, 0 to 1),
and for a loop `"loop": true` with `seconds`. A layer can have:

| Field | What it does |
|---|---|
| `wave` | `sine` is soft, `triangle` a flute, `square` an old game, `saw` a trumpet or motor, `noise` wind and blows |
| `pitch` | in Hz. For `noise` it makes the noise coarse |
| `loud` | how loud over time. The last time is the length of the layer. Begin with a few milliseconds up, and end at 0 |
| `low_pass`, `high_pass`, `band_pass` | lets through only what is below, above or around this many Hz. `sharp` (0.7) makes the edge whistle |
| `amount`, `after` | how loud the layer is among the others, and after how many seconds it begins |
| `fm` | `[ratio, depth]`: metal and bells. A ratio that isn't whole, such as 1.4, sounds like a bell |
| `vibrato`, `drive`, `duty` | `[times in a second, depth]`; how rough, from 0; and for a square how narrow, from 0 to 1 |

`pitch`, `loud`, the filters and the depth of `fm` can be a number, numbers that follow each other evenly (`[400, 900]`), or pairs of a
time and a number (`[[0, 1], [0.2, 0]]`).

## Making music

`--music` writes a piece that goes round without a seam: `calm`, `happy`, `sad`, `tense`, `battle`, `mystery`, `adventure` or `retro`.
It has a tune, chords and a bass, and mostly drums. Another `--seed` is another piece. `--tempo` sets the beats in a minute. It
takes about as long to make as a quarter of its length.

`--parts` writes the base, the tune and the drums each to a file of the same length, so the music can follow the game:

```gdscript
extends AudioStreamPlayer
## Plays all parts at the same time, and lets the drums come in when there is danger.

var in_danger := false
var _parts := AudioStreamSynchronized.new()


func _ready() -> void:
	var files := ["res://sounds/theme_base.wav", "res://sounds/theme_lead.wav", "res://sounds/theme_drums.wav"]
	_parts.stream_count = files.size()
	for i in files.size():
		_parts.set_sync_stream(i, load(files[i]))
	_parts.set_sync_stream_volume(2, -60.0)
	stream = _parts
	play()


func _process(delta: float) -> void:
	var wanted := 0.0 if in_danger else -60.0
	_parts.set_sync_stream_volume(2, move_toward(_parts.get_sync_stream_volume(2), wanted, 60.0 * delta))
```

## Playing sounds in a game

This autoload plays everything in the folder `sounds`. `Sounds.play("step")` takes one of `step_1.wav`, `step_2.wav` and so on, never
the same twice, and every sound is a little higher or lower each time.

```gdscript
extends Node
## An autoload with the name Sounds: Sounds.play("jump") and Sounds.music("theme").

var _players := {}
var _music := AudioStreamPlayer.new()


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS # Also while the game is paused.
	for bus: String in ["Music", "Effects"]: # Two, so that the settings can turn down one of them.
		if AudioServer.get_bus_index(bus) < 0:
			AudioServer.add_bus()
			AudioServer.set_bus_name(AudioServer.bus_count - 1, bus)
	_music.bus = &"Music"
	add_child(_music)
	for file in ResourceLoader.list_directory("res://sounds"): # This works in a finished game too.
		var sound := file.get_basename().rstrip("0123456789").trim_suffix("_")
		if sound not in _players:
			var player := AudioStreamPlayer.new()
			player.name = sound.to_pascal_case()
			player.bus = &"Effects"
			player.max_polyphony = 4
			player.stream = AudioStreamRandomizer.new()
			player.stream.random_pitch_semitones = 0.7
			add_child(player)
			_players[sound] = player
		_players[sound].stream.add_stream(-1, load("res://sounds/" + file))


func play(sound: String) -> void:
	_players[sound].play()


func music(sound: String) -> void:
	_music.stream = _players[sound].stream.get_stream(0)
	_music.play()


func set_volume(bus: String, share: float) -> void: # From 0 to 1, for a slider in the settings.
	AudioServer.set_bus_volume_linear(AudioServer.get_bus_index(bus), share)
```

- A sound at a place is an `AudioStreamPlayer2D` or `AudioStreamPlayer3D`: it gets quieter further away. For music and menus use
  `AudioStreamPlayer`.
- A `.wav` made here says in itself whether it is a loop. For an `.ogg` or `.mp3` set `loop=true` in its `.import` file.
- A loop that a script makes with `AudioStreamWAV` ticks when `loop_end` is simply the number of frames, because the engine also
  plays the value at `loop_end`. Put the first frame once more at the end of `data`, and don't count it in `loop_end`.
- A browser stays silent until the first click, touch or key. Begin with a screen that has a button, and start the music there.
- Music belongs behind the effects. What is made here is at -20 LUFS, and most effects are louder.
- To see whether a sound plays at the right moment, look at `sounds` in an observation of `play`: `docs/playing.md`.

## What is told about sounds

Without `--make`, the engine plays each file of the game, also `.ogg` and `.mp3`, without a loudspeaker. Warnings:

| Code | What it means |
|---|---|
| `sound_silent` | there is nothing in it |
| `sound_late` | silence at its beginning, so it comes after what it belongs to |
| `sound_clipped` | too loud: the tops of the waves are cut off |
| `sound_cut_off` | it stops in the middle of a wave, which ticks |
| `sound_seam` | a loop that ticks where it begins again |
| `sound_loud` | a short sound that is more than 10 dB louder than most of the others |

This finds mistakes, and says what kind of sound it is. Whether it is beautiful, only somebody who hears it can tell.
