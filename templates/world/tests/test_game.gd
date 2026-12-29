extends RefCounted


func test_player_stands_on_the_ground(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(60)
	var player: CharacterBody3D = main.get_node("Player")
	t.ok(player.is_on_floor(), "the player stands")
	t.near(player.position.y, main.get_node("Ground").height_at(player.position.x, player.position.z) + 0.9, 0.3, "on the ground")


func test_walking_brings_new_ground_and_trees(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(5)
	var before: Array[Vector2i] = main.get_node("Trees").loaded_cells()
	await t.frames(600, ["move_forward"])
	var player: CharacterBody3D = main.get_node("Player")
	t.ok(player.position.z < -50.0, "it got further")
	t.ok(player.position.y > main.get_node("Ground").height_at(player.position.x, player.position.z), "it never fell through")
	var after: Array[Vector2i] = main.get_node("Trees").loaded_cells()
	t.ok(after.any(func(cell: Vector2i) -> bool: return not before.has(cell)), "new cells came")
	t.ok(before.any(func(cell: Vector2i) -> bool: return not after.has(cell)), "old cells went")


func test_a_light_counts_when_reached(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	main.get_node("Player").position = main._places[0] + Vector3.UP
	await t.frames(3)
	t.eq(main.found, 1)
	t.ok(main.sky.outside.all(func(material: Material) -> bool: return material != null), "everything outside gets wet")
	await t.frames(600)
	t.near(main.get_node("Sky").now("clouds"), 0.635, 0.02, "the weather changes, and is halfway")
