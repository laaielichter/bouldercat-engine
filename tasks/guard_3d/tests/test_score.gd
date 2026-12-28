extends RefCounted


func _distance(a: Node3D, b: Node3D) -> float:
	return Vector2(a.global_position.x - b.global_position.x, a.global_position.z - b.global_position.z).length()


# How close the guard comes to a node while this many frames pass.
func _closest(t, guard: Node3D, target: Node3D, frames: int) -> float:
	var best := INF
	for i in frames:
		await t.frames(1)
		best = minf(best, _distance(guard, target))
	return best


func test_round(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var guard: Node3D = main.get_node("Guard")
	t.ok(await _closest(t, guard, main.get_node("PointB"), 200) <= 0.5, "it reaches PointB")
	t.ok(await _closest(t, guard, main.get_node("PointA"), 220) <= 0.5, "then PointA")
	t.ok(await _closest(t, guard, main.get_node("PointB"), 220) <= 0.5, "and PointB again")


func test_speed_of_the_round(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var guard: Node3D = main.get_node("Guard")
	await t.frames(20)
	var from := guard.position
	await t.frames(60)
	t.near(guard.position.distance_to(from), 3.0, 0.3, "metres in one second")
	t.near(guard.position.y, 1.0, 0.15, "height above the floor")


func test_chase(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var guard: Node3D = main.get_node("Guard")
	var player: Node3D = main.get_node("Player")
	await t.frames(20)
	player.position = guard.position + Vector3(0, -guard.position.y, 4.5)
	await t.frames(5)
	for i in 120: # The player runs away more slowly.
		player.position.z += 2.0 / 60.0
		await t.frames(1)
	await t.frames(60)
	t.ok(_distance(guard, player) <= 1.5, "it stands %.1f from the player" % _distance(guard, player))
	var from := guard.position
	player.position.z += 6.5 # Between 5 and 8: still chasing.
	await t.frames(60)
	t.near(guard.position.distance_to(from), 4.0, 0.5, "metres in one second of chasing")


func test_doesnt_chase_from_afar(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var guard: Node3D = main.get_node("Guard")
	main.get_node("Player").position = Vector3(0, 0, 6.5)
	await t.frames(100)
	t.near(guard.position.z, 0.0, 0.3, "it stays on its round")
	t.ok(guard.position.x > -2.0, "and walks")


func test_gives_up(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var guard: Node3D = main.get_node("Guard")
	var player: Node3D = main.get_node("Player")
	player.position = Vector3(-4, 0, 4)
	await t.frames(60)
	t.ok(guard.position.z > 1.0, "it chases")
	player.position = Vector3(0, 0, 40)
	var a: float = await _closest(t, guard, main.get_node("PointA"), 300)
	var b: float = await _closest(t, guard, main.get_node("PointB"), 300)
	t.ok(a <= 0.5 or b <= 0.5, "back on its round")
	t.near(guard.position.z, 0.0, 0.6, "between the points")
