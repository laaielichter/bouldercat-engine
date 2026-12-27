extends RefCounted


# As a real key does it, so that both Input and _input() notice.
func _hold(action: String, pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _start(t) -> CharacterBody2D:
	for action: String in ["move_left", "move_right", "jump"]:
		_hold(action, false)
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(20)
	return main.get_node("Player")


# The highest point above the start while this many frames pass.
func _rise(t, player: Node2D, frames: int) -> float:
	var from := player.position.y
	var best := 0.0
	for i in frames:
		await t.frames(1)
		best = maxf(best, from - player.position.y)
	return best


func test_stands_still(t) -> void:
	var player := await _start(t)
	t.near(player.position.y, 280.0, 1.5, "on the floor")
	t.near(player.position.x, 200.0, 0.5, "without input")


func test_falls(t) -> void:
	var player := await _start(t)
	player.position.y = 100.0
	await t.frames(15)
	t.ok(player.position.y > 105.0, "gravity pulls it down")
	await t.frames(120)
	t.near(player.position.y, 280.0, 1.5, "back on the floor")


func test_walks(t) -> void:
	var player := await _start(t)
	_hold("move_right", true)
	await t.frames(30)
	_hold("move_right", false)
	t.near(player.position.x, 300.0, 12.0, "half a second to the right")


func test_jump_height(t) -> void:
	var player := await _start(t)
	_hold("jump", true)
	var height := await _rise(t, player, 90)
	_hold("jump", false)
	t.ok(height >= 80.0 and height <= 120.0, "it jumped %.0f high" % height)


func test_no_second_jump(t) -> void:
	var player := await _start(t)
	_hold("jump", true)
	await t.frames(12)
	_hold("jump", false)
	await t.frames(2)
	var from: float = 280.0 - player.position.y
	_hold("jump", true)
	var height: float = from + await _rise(t, player, 60)
	_hold("jump", false)
	t.ok(from > 20.0 and height <= 125.0, "with a second press in the air it came %.0f high" % height)


# Walks off the edge, waits, jumps. Returns whether it went up.
func _late_jump(t, wait: int) -> bool:
	var player := await _start(t)
	player.position.x = 395.0
	await t.frames(3)
	_hold("move_right", true)
	for i in 60:
		await t.frames(1)
		if not player.is_on_floor():
			break
	await t.frames(wait)
	_hold("jump", true)
	var height := await _rise(t, player, 10)
	_hold("jump", false)
	_hold("move_right", false)
	return height > 5.0


func test_coyote_time(t) -> void:
	t.ok(await _late_jump(t, 2), "a jump just after the edge")


func test_coyote_time_ends(t) -> void:
	var player := await _start(t)
	_hold("jump", true)
	var height := await _rise(t, player, 20)
	_hold("jump", false)
	t.ok(height > 5.0, "it can jump at all")
	t.ok(not await _late_jump(t, 13), "a jump more than 0.2 s after the edge")
