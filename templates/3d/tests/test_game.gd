extends RefCounted


func test_player_stands_on_the_ground(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(60)
	t.ok(main.player.is_on_floor(), "the player stands on the ground")
	t.near(main.player.position.y, 0.9, 0.05, "half of the height of the player")


func test_player_walks_and_jumps(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(30)
	var before: float = main.player.position.z
	await t.frames(60, ["move_forward"])
	t.near(before - main.player.position.z, 6.0, 0.3, "one second at 6 m/s")
	await t.frames(10, ["jump"])
	t.ok(main.player.position.y > 1.2, "the player is in the air")
