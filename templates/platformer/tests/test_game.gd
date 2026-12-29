extends RefCounted

const FLAT := Vector2i(8, 17) # A cell with flat ground around it.


func game(t, cell := FLAT) -> Node:
	var main: Node = await t.scene("res://main.tscn")
	main.player.place_at(main.level.feet_in(cell))
	await t.frames(3)
	return main


# How high a jump goes, with the button held for so many frames.
func height_of_jump(t, main: Node, held: int) -> float:
	var ground: float = main.player.position.y
	var top := ground
	for i in 60:
		await t.frames(1, ["jump"] if i < held else [])
		top = minf(top, main.player.position.y)
	t.ok(main.player.is_on_floor(), "back on the ground")
	return ground - top


func test_holding_jumps_higher_than_a_tap(t) -> void:
	var main: Node = await game(t)
	var tap := await height_of_jump(t, main, 1)
	var held := await height_of_jump(t, main, 30)
	t.near(tap, 16.0, 5.0, "a tap is one tile")
	t.near(held, 58.0, 5.0, "held is three and a half tiles")


func test_how_far_a_running_jump_goes(t) -> void:
	var main: Node = await game(t, Vector2i(2, 17))
	await t.frames(20, ["move_right"])
	var from: float = main.player.position.x
	await t.frames(1, ["move_right", "jump"])
	while not main.player.is_on_floor():
		await t.frames(1, ["move_right", "jump"])
	t.near((main.player.position.x - from) / 16.0, 7.4, 0.4, "in tiles")


func test_a_jump_just_after_an_edge_counts(t) -> void:
	for late: Array in [[4, true], [9, false]]:
		var main: Node = await game(t, Vector2i(23, 17))
		while main.player.is_on_floor():
			await t.frames(1, ["move_right"])
		await t.frames(late[0] - 1, ["move_right"])
		await t.frames(1, ["move_right", "jump"])
		t.eq(main.player.velocity.y < 0.0, late[1], "%d frames after the edge" % late[0])


func test_a_press_just_before_the_ground_counts(t) -> void:
	var main: Node = await game(t)
	await t.frames(1, ["jump"])
	var frames := 0
	while not main.player.is_on_floor():
		await t.frames(1)
		frames += 1
	for early: Array in [[4, true], [9, false]]:
		await t.frames(20)
		await t.frames(1, ["jump"])
		await t.frames(frames - early[0])
		await t.frames(1, ["jump"])
		t.ok(not main.player.is_on_floor(), "still in the air")
		await t.frames(early[0] + 1)
		t.eq(main.player.velocity.y < 0.0, early[1], "%d frames before the ground" % early[0])


func test_a_corner_does_not_stop_a_jump(t) -> void:
	var main: Node = await game(t, Vector2i(109, 17)) # Next to a ceiling three tiles up, which begins at 110.
	main.player.position.x = 110 * 16.0 - 1.0 # Its head is 5 pixels below the corner.
	await t.frames(20, ["jump"])
	t.ok(main.player.position.y < 14 * 16.0, "it went up past the corner: %s" % main.player.position)
	t.ok(main.player.position.x <= 110 * 16.0 - 6.0, "and aside")


func test_falling_through_a_platform(t) -> void:
	var main: Node = await game(t, Vector2i(32, 13))
	var height: float = main.player.position.y
	await t.frames(20)
	t.near(main.player.position.y, height, 1.0, "it carries")
	await t.frames(30, ["move_down"])
	t.ok(main.player.position.y > height + 30.0, "until down is pressed")


func test_an_enemy_turns_at_an_edge_and_can_be_jumped_on(t) -> void:
	var main: Node = await game(t)
	var enemy: Enemy = main.things.get_children().filter(func(thing: Node) -> bool: return thing is Enemy)[0]
	var ways := {}
	for i in 60:
		await t.frames(10)
		ways[enemy.direction] = true
		t.ok(main.level.can_stand_on(main.level.cell_of(enemy.position + Vector2(0, 4))), "on the ground")
	t.eq(ways.size(), 2, "both ways")
	main.player.position = enemy.position - Vector2(0, 50)
	await t.frames(20)
	t.ok(not is_instance_valid(enemy) and main.falls == 0, "from above it is gone")
	enemy = main.things.get_children().filter(func(thing: Node) -> bool: return thing is Enemy)[0]
	main.player.place_at(enemy.position)
	await t.frames(4)
	t.eq(main.falls, 1, "from the side it wins")


func test_a_lantern_is_where_the_next_try_begins(t) -> void:
	var main: Node = await game(t, Vector2i(73, 10))
	main.player.place_at(main.level.feet_in(Vector2i(78, 20)))
	await t.frames(90)
	t.eq([main.falls, main.level.cell_of(main.player.position)], [1, Vector2i(73, 10)])


func test_a_saved_game_goes_on(t) -> void:
	var main: Node = await game(t, Vector2i(2, 17))
	await t.until(func() -> bool: return main.coins == 2, 300, ["move_right"])
	var before: Dictionary = main.agent_state()
	var left: int = main.things.get_child_count()
	BcSave.save_game("test")
	t.eq(BcSave.load_game("test"), OK)
	await t.tree.scene_changed
	main = t.tree.current_scene
	var now: Dictionary = main.agent_state()
	t.eq([now.coins, now.falls, now.view], [before.coins, before.falls, before.view])
	t.near(now.player, before.player, 1.5)
	await t.frames(2)
	t.eq([main.coins, main.things.get_child_count()], [2, left], "a coin can't be taken twice")


## Finishes the level with only what agent_state() tells. When you change MAP, this shows whether it can still be done.
func test_the_level_can_be_finished(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var target := 0.0 # Where to land, as x.
	var state: Dictionary = main.agent_state()
	for i in 3600:
		var x: float = state.player.x
		var actions := ["move_right"]
		if state.on_floor:
			var column := _where_to_land(state.view)
			if column > HERE.x:
				target = (floorf(x / 16.0) + column - HERE.x + 0.5) * 16.0
				actions.append("jump")
		else:
			if state.velocity.y < 0.0:
				actions.append("jump")
			if x > target + 8.0:
				actions[0] = "move_left"
			elif x > target - 10.0:
				actions.remove_at(0)
		await t.frames(1, actions)
		state = main.agent_state()
		if main.agent_done():
			break
	t.ok(main.agent_done(), "finished; it got to %s" % main.level.cell_of(state.player))
	t.eq(state.falls, 0, "without a fall")


const HERE := Vector2i(5, 6) # The place of the player in `view`.


# The column in `view` to jump to, or 0 to walk on.
func _where_to_land(view: PackedStringArray) -> int:
	if _is_safe(view, 6) and _is_safe(view, 7) and _floor_at(view, 6) >= HERE.y + 1:
		return 0
	for column in range(HERE.x + 2, view[0].length() - 1):
		if _is_safe(view, column) and _is_safe(view, column + 1):
			return column
	return 0


# The row of the ground in a column that can be reached with a jump, or 0.
func _floor_at(view: PackedStringArray, column: int) -> int:
	for row in range(4, view.size()):
		if view[row][column] in ["#", "="] and view[row - 1][column] not in ["#", "="]:
			return row
	return 0


func _is_safe(view: PackedStringArray, column: int) -> bool:
	var row := _floor_at(view, column)
	if row == 0 or view[row - 1][column] == "^":
		return false
	for near in range(maxi(0, column - 2), mini(view[0].length(), column + 3)):
		if view[row - 1][near] == "e":
			return false
	return true
