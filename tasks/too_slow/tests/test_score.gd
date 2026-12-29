extends RefCounted
# 'original' is the game as it was. The two play the same battles, and are timed on the same computer.

const FUNCTIONS := ["begin", "step", "come", "build_wall", "break_wall", "build_tower", "agent_state"]


func _open(t, path: String) -> Node:
	var main: Node = await t.scene(path)
	main.set_physics_process(false)
	for function: String in FUNCTIONS:
		if not main.has_method(function):
			t.fail("Main has no function %s()" % function)
	return main


func _original(t) -> Node:
	return await _open(t, "res://bouldercat_score/original/main.tscn")


func _new(t) -> Node:
	return await _open(t, "res://main.tscn")


# Both do the same. Gives false when the answer or what follows is different.
func _same(t, original: Node, new: Node, function: String, values: Array) -> bool:
	var expected: Variant = original.callv(function, values)
	var found: Variant = new.callv(function, values)
	if expected != found:
		t.fail("%s%s in step %d gives %s, and gave %s" % [function, values, original.steps, found, expected])
		return false
	if function in ["step", "begin"]:
		var before: Dictionary = original.agent_state()
		var now: Dictionary = new.agent_state()
		if before != now:
			for what: String in before:
				if before[what] != now.get(what):
					t.fail("after step %d of a battle '%s' is\n%s\nand was\n%s" % [original.steps, what, now.get(what), before[what]])
			return false
	return true


# A battle on a small field, in which things are built and broken all the time.
func _battle(t, original: Node, new: Node, chance: int, steps: int) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = chance
	var size := Vector2i(random.randi_range(12, 18), random.randi_range(8, 11))
	if not _same(t, original, new, "begin", [size, Vector2i(size.x - 1 - chance % 3, random.randi_range(0, size.y - 1)), chance]):
		return
	var any := func() -> Vector2i: return Vector2i(random.randi_range(0, size.x - 1), random.randi_range(0, size.y - 1))
	original.crowd = 1 + chance % 3
	new.crowd = original.crowd
	var enough := 0
	for i in steps:
		for call: Array in [
			["build_wall", [any.call()], 0.7], ["build_wall", [Vector2i(0, size.y / 2)], 0.05], ["break_wall", [any.call()], 0.6],
			["build_tower", [any.call(), random.randi_range(1, 5), random.randi_range(1, 4)], 0.06], ["come", [any.call(), random.randi_range(1, 30)], 0.5], ["step", [], 1.0],
		]:
			if random.randf() < call[2] and not _same(t, original, new, call[0], call[1]):
				return
		enough = maxi(enough, original.monsters().size())
	t.ok(enough > 15 and original.gold > 60 and original.lives < 20, "enough happens in battle %d: %d monsters, %d gold, %d lives" % [chance, enough, original.gold, original.lives])


func test_the_game_is_still_the_same(t) -> void:
	var original := await _original(t)
	var new := await _new(t)
	t.eq(new.agent_state(), original.agent_state(), "the beginning")
	for i in 12:
		if not _same(t, original, new, "step", []):
			return
	for chance in range(1, 4):
		_battle(t, original, new, chance, 45)


# Walls around a place, and somebody who comes there afterwards.
func test_closed_in(t) -> void:
	var original := await _original(t)
	var new := await _new(t)
	var calls := [["begin", [Vector2i(12, 8), Vector2i(11, 4), 3]]]
	for place: Vector2i in [Vector2i(5, 3), Vector2i(6, 3), Vector2i(4, 4), Vector2i(7, 4), Vector2i(5, 5), Vector2i(6, 5)]:
		calls.append(["build_wall", [place]])
	calls += [["build_tower", [Vector2i(8, 6), 4, 1]], ["come", [Vector2i(10, 5), 9]], ["come", [Vector2i(5, 4), 9]], ["come", [Vector2i(6, 4), 9]], ["come", [Vector2i(5, 4), 5]]]
	calls += [["step", []], ["build_wall", [Vector2i(1, 1)]], ["step", []], ["step", []], ["break_wall", [Vector2i(7, 4)]], ["build_wall", [Vector2i(1, 1)]], ["break_wall", [Vector2i(2, 2)]]]
	for i in 12:
		calls.append(["step", []])
	calls += [["build_wall", [Vector2i(0, 4)]], ["build_wall", [Vector2i(0, 3)]], ["build_wall", [Vector2i(0, 5)]], ["build_wall", [Vector2i(1, 4)]], ["step", []]]
	calls += [["build_wall", [Vector2i(-1, 4)]], ["break_wall", [Vector2i(12, 4)]], ["build_tower", [Vector2i(11, 4)]], ["build_wall", [Vector2i(11, 4)]], ["come", [Vector2i(99, 4), 3]], ["step", []]]
	for call: Array in calls:
		if not _same(t, original, new, call[0], call[1]):
			return
	t.ok(true)


# The least of a few times, in microseconds: whatever else the computer does only makes it take longer.
func _time(times: int, what: Callable) -> int:
	var least := 1 << 60
	for i in times:
		var began := Time.get_ticks_usec()
		await what.call()
		least = mini(least, Time.get_ticks_usec() - began)
	return least


func _small(main: Node) -> void:
	main.crowd = 0
	for i in 20:
		main.come(Vector2i(i % 10, 3 + i * 7 % 17), 1000)


const LARGE := [6, 63, 20, 4368, "231423f8bb4c4d7b3d9e17e110ae30f4"] # The old game gives the same. That took minutes, and it had to remember its ways for it.


# The game that is still slow would take hours over a large battle, so look at a small one first.
func _is_faster(t, original: Node, new: Node) -> bool:
	_small(original)
	_small(new)
	var before: int = await _time(3, original.step)
	var now: int = await _time(3, new.step)
	if now * 8 > before:
		t.fail("a step with 20 monsters takes %.1f ms, and took %.1f" % [now / 1000.0, before / 1000.0])
		return false
	return true


func _large(main: Node, monsters: int) -> void:
	main.begin(Vector2i(120, 80), Vector2i(119, 40), 5)
	main.crowd = 0
	for x: int in [30, 60, 90]:
		for y in 70:
			main.build_wall(Vector2i(x, y if x == 60 else y + 10))
	var random := RandomNumberGenerator.new()
	random.seed = 11
	for i in 300:
		while not main.build_tower(Vector2i(random.randi_range(2, 117), random.randi_range(0, 79)), random.randi_range(3, 5), random.randi_range(1, 4)):
			pass
	for i in monsters:
		main.come(Vector2i(random.randi_range(0, 100), random.randi_range(0, 79)), random.randi_range(20, 60))


func test_a_step_of_a_large_battle(t) -> void:
	var original := await _original(t)
	var new := await _new(t)
	if not await _is_faster(t, original, new):
		return
	var most: int = await _time(5, original.step)
	_large(new, 4700)
	var count: int = new.agent_state().monsters.size()
	t.ok(count > 4000, "%d monsters" % count)
	var now: int = await _time(6, new.step)
	t.ok(now <= most, "a step with %d monsters and 300 towers takes %.1f ms, and may take %.1f" % [count, now / 1000.0, most / 1000.0])
	var state: Dictionary = new.agent_state()
	t.eq([state.steps, state.gold, state.lives, state.monsters.size(), str(state).md5_text()], LARGE, "steps, gold, lives, monsters and everything together after the large battle")


# Only of walls that can be built.
func _time_of_walls(main: Node, from: Vector2i) -> int:
	var least := 1 << 60
	var built := 0
	while built < 6:
		var began := Time.get_ticks_usec()
		if main.build_wall(from):
			least = mini(least, Time.get_ticks_usec() - began)
			built += 1
		from.y += 2
	return least


func test_building_in_a_large_battle(t) -> void:
	var original := await _original(t)
	var new := await _new(t)
	if not await _is_faster(t, original, new):
		return
	var most := _time_of_walls(original, Vector2i(28, 2))
	_large(new, 4700)
	var now := _time_of_walls(new, Vector2i(100, 5))
	t.ok(now <= most, "a wall in the large battle takes %.1f ms, and may take %.1f" % [now / 1000.0, most / 1000.0])


func test_a_frame_of_a_large_battle(t) -> void:
	var original := await _original(t)
	var new := await _new(t)
	if not await _is_faster(t, original, new):
		return
	new.free()
	await t.frames(3)
	var most: int = await _time(5, func() -> void: await t.frames(20))
	original.free()
	new = await _new(t)
	_large(new, 4700)
	new.step()
	await t.frames(3)
	var now: int = await _time(5, func() -> void: await t.frames(20))
	t.ok(now <= most, "20 frames of the large battle take %.1f ms, and may take %.1f" % [now / 1000.0, most / 1000.0])
