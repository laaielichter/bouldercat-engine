extends SceneTree
## Plays sounds of the project into files, as fast as it can and without a loudspeaker, so that Bouldercat can tell how they
## sound. Works for everything that a player can play: .wav, .ogg, .mp3, and resources such as AudioStreamRandomizer.

const MOST := 600.0 # Seconds.


func _init() -> void:
	var words := OS.get_cmdline_user_args()
	var folder := words[0]
	for i in range(1, words.size()):
		var stream := load(words[i]) as AudioStream
		if stream == null:
			continue
		var playback := stream.instantiate_playback()
		var rate := int(AudioServer.get_mix_rate())
		var seconds := stream.get_length()
		var is_loop := _is_loop(stream)
		var frames := int(minf(seconds if seconds > 0.0 else 10.0, MOST) * rate) + (8 if is_loop else 0) # To hear the seam.
		var data := PackedFloat32Array()
		playback.start()
		while frames > 0:
			var part := playback.mix_audio(1.0, mini(frames, 1 << 16))
			if part.is_empty():
				break
			for frame in part:
				data.append((frame.x + frame.y) * 0.5)
			frames -= part.size()
		var file := FileAccess.open(folder.path_join("%d.raw" % i), FileAccess.WRITE)
		file.store_32(rate)
		file.store_32(1 if is_loop else 0)
		file.store_buffer(data.to_byte_array())
	quit()


func _is_loop(stream: AudioStream) -> bool:
	if stream is AudioStreamWAV:
		return stream.loop_mode != AudioStreamWAV.LOOP_DISABLED
	return "loop" in stream and stream.get("loop") == true
