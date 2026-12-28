extends RefCounted

const ACTIONS := ["move_left", "move_right", "shoot"]


# Plays from one frame to another. The input depends only on the number of the frame. Returns the state after each frame.
func _play(t, main: Node, from: int, to: int) -> Array:
	var states := []
	for frame in range(from, to):
		var held := []
		if frame % 7 != 0:
			held.append("shoot")
		if frame / 50 % 3 != 1:
			held.append("move_left" if frame / 90 % 2 else "move_right")
		for action: String in ACTIONS:
			if Input.is_action_pressed(action) != (action in held):
				var event := InputEventAction.new()
				event.action = action
				event.pressed = action in held
				Input.parse_input_event(event)
				Input.flush_buffered_events()
		await t.frames(1)
		states.append(main.agent_state())
	return states


func _open(t, path := "res://main.tscn") -> Node:
	for action: String in ACTIONS:
		Input.action_release(action)
	return await t.scene(path)


func _close(main: Node) -> void:
	main.free()


func _alike(a: Variant, b: Variant) -> bool:
	if a is Vector2 and b is Vector2:
		return (a - b).abs() < Vector2(0.011, 0.011) or absf(a.x - b.x) < 0.011 and absf(a.y - b.y) < 0.011
	if a is Array and b is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not _alike(a[i], b[i]):
				return false
		return true
	if a is Dictionary and b is Dictionary:
		return a.size() == b.size() and a.keys().all(func(key: Variant) -> bool: return b.has(key) and _alike(a[key], b[key]))
	return typeof(a) == typeof(b) and a == b


func _same(t, found: Array, expected: Array, from: int, what: String) -> bool:
	for i in expected.size():
		if not _alike(found[i], expected[i]):
			t.fail("%s: %d frames later it is different.\nexpected %s\ngot %s" % [what, i + 1, expected[i], found[i]])
			return false
	t.ok(found.size() == expected.size(), "%s, from frame %d" % [what, from])
	return true


func test_the_game_is_still_the_same(t) -> void:
	var original: Node = await _open(t, "res://bouldercat_score/original/main.tscn")
	var expected := await _play(t, original, 0, 1500)
	_close(original)
	t.ok(expected[-1].score >= 100 and expected[-1].lives < 3 and expected[-1].wave > 3, "enough happens")
	var main := await _open(t)
	_same(t, await _play(t, main, 0, 1500), expected, 0, "without saving")


# In a wave, between two waves, safe after a hit, with a combo, and with much of that at once.
const MOMENTS := [1, 100, 239, 250, 277, 300, 460, 560, 860, 1000, 1140]


func _save(t, main: Node) -> String:
	if not main.has_method("save_game") or not main.has_method("load_game"):
		t.fail("save_game() and load_game() are not there")
		return ""
	var text: Variant = main.save_game()
	t.ok(text is String and JSON.parse_string(text) != null, "save_game() returns JSON")
	return text if text is String else ""


func test_saving_changes_nothing(t) -> void:
	var main := await _open(t)
	var expected := await _play(t, main, 0, 900)
	_close(main)
	main = await _open(t)
	var found := []
	for from in range(0, 900, 25):
		if not _save(t, main):
			return
		found += await _play(t, main, from, from + 25)
	_same(t, found, expected, 0, "saving 36 times on the way")


func test_back_in_the_running_game(t) -> void:
	for moment: int in MOMENTS:
		var main := await _open(t)
		await _play(t, main, 0, moment)
		var text := _save(t, main)
		if not text:
			return
		var expected := await _play(t, main, moment, moment + 330)
		for i in 2:
			main.load_game(text)
			if not _same(t, await _play(t, main, moment, moment + 330 - 77 * i), expected.slice(0, 330 - 77 * i), moment, "saved at frame %d, back for the %s time" % [moment, ["first", "second"][i]]):
				return
		_close(main)


func test_in_a_new_scene(t) -> void:
	for moment: int in MOMENTS:
		var main := await _open(t)
		await _play(t, main, 0, moment)
		var text := _save(t, main)
		if not text:
			return
		var expected := [main.agent_state()] + await _play(t, main, moment, moment + 400)
		_close(main)
		main = await _open(t)
		main.load_game(text)
		if not _same(t, [main.agent_state()] + await _play(t, main, moment, moment + 400), expected, moment, "saved at frame %d, loaded in a new scene" % moment):
			return
		_close(main)


func test_saved_again_after_loading(t) -> void:
	var main := await _open(t)
	var expected := await _play(t, main, 0, 1300)
	_close(main)
	main = await _open(t)
	await _play(t, main, 0, 230)
	for from in range(230, 1300, 107):
		var text := _save(t, main)
		if not text:
			return
		_close(main)
		main = await _open(t)
		main.load_game(text)
		var again := _save(t, main) # Without a frame in between.
		main.load_game(again)
		var to := mini(from + 107, 1300)
		if not _same(t, await _play(t, main, from, to), expected.slice(from, to), from, "loaded and saved every 107 frames, now at %d" % from):
			return


func test_nothing_stays_of_the_other_game(t) -> void:
	var main := await _open(t)
	await _play(t, main, 0, 100)
	var text := _save(t, main)
	if not text:
		return
	var expected := await _play(t, main, 100, 500)
	_close(main)
	for other: int in [245, 262, 440, 940]: # In a wave, and just after a hit.
		main = await _open(t)
		await _play(t, main, 0, other)
		main.load_game(text)
		if not _same(t, await _play(t, main, 100, 500), expected, 100, "from frame %d back to frame 100" % other):
			return
		_close(main)
