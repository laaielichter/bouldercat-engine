extends RefCounted


func after_each() -> void:
	BcShake.amount = 1.0


## Where the camera is after some seconds behind a target that runs, stops and turns, in steps of one frame.
func after_a_run(camera: Node, target: Node, frames: int) -> Variant:
	camera.snap()
	if target is Node2D:
		target.position = Vector2.ZERO
	else:
		target.position = Vector3.ZERO
	camera.move(1.0 / frames)
	for i in frames * 3:
		var time := (i + 1.0) / frames
		if target is Node2D:
			target.position = Vector2(300.0 * minf(time, 2.0), 80.0 * maxf(time - 1.0, 0.0))
		else:
			target.position = Vector3(6.0 * minf(time, 2.0), 0.0, 3.0 * maxf(time - 1.0, 0.0))
		camera.move(1.0 / frames)
	return camera.global_position


func test_the_same_at_every_frame_rate(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	for kind: Array in [[Node2D.new(), BcCamera2D.new(), 1.0], [Node3D.new(), BcCamera3D.new(), 0.02]]:
		main.add_child(kind[0])
		kind[0].add_child(kind[1])
		kind[1].ahead = 0.3
		var slow: Variant = after_a_run(kind[1], kind[0], 30)
		t.near(after_a_run(kind[1], kind[0], 144), slow, kind[2])
		t.near(after_a_run(kind[1], kind[0], 1000), slow, kind[2])


func test_following_in_two_dimensions(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var player := CharacterBody2D.new()
	player.position = Vector2(500, 300)
	var camera := BcCamera2D.new()
	camera.position = Vector2(0, -40)
	player.add_child(camera)
	main.add_child(player)
	await t.frames(1)
	t.eq(camera.global_position, Vector2(500, 260)) # At once, and with the distance it was given.
	player.position.x = 600.0
	await t.frames(1)
	t.ok(camera.global_position.x > 500.0 and camera.global_position.x < 590.0)
	await t.frames(90)
	t.near(camera.global_position, Vector2(600, 260), 0.1)
	# A target with a steady speed: smooth seconds behind it.
	for i in 90:
		player.position.x += 5.0
		await t.frames(1)
	t.near(camera.global_position.x, player.position.x - 300.0 * 0.15, 6.0)
	camera.ahead = 0.5
	for i in 120:
		player.position.x += 5.0
		await t.frames(1)
	t.near(camera.global_position.x, player.position.x + 300.0 * (0.5 - 0.15), 6.0)
	# It waits at a limit, and comes back from there at once.
	camera.ahead = 0.0
	camera.limit_right = int(player.position.x)
	var half := camera.get_viewport_rect().size.x / 2.0
	player.position.x += 2000.0
	await t.frames(90)
	t.near(camera.global_position.x, camera.limit_right - half, 0.1)
	camera.snap()
	player.position.x = 0.0
	await t.frames(1)
	t.near(camera.global_position.x, 0.0)
	player.free()
	await t.frames(2) # Without a target it stays where it is.


func test_shaking(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var camera := BcCamera2D.new()
	camera.offset = Vector2(7, 0)
	main.add_child(camera)
	await t.frames(2)
	t.eq(camera.offset, Vector2(7, 0))
	var furthest := {}
	for amount: float in [1.0, 0.3, 0.0]:
		BcShake.amount = amount
		camera.shake(0.7)
		camera.shake(0.7)
		furthest[amount] = 0.0
		for i in 70:
			camera.move(1.0 / 60.0)
			furthest[amount] = maxf(furthest[amount], camera.offset.distance_to(Vector2(7, 0)))
		t.near(camera.offset, Vector2(7, 0), 0.01) # Over after shake_seconds.
	t.ok(furthest[1.0] > 6.0 and furthest[1.0] <= 24.0 * sqrt(2.0), str(furthest))
	t.ok(furthest[0.3] < furthest[1.0] * 0.6 and furthest[0.3] > 0.0, str(furthest))
	t.near(furthest[0.0], 0.0, 0.01)


func test_a_wall_behind_the_player(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var player := CharacterBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = CapsuleShape3D.new()
	shape.position.y = 1.0
	player.add_child(shape)
	player.position = Vector3(200, 0, 0)
	var camera := BcCamera3D.new()
	camera.pitch = 0.0
	player.add_child(camera)
	main.add_child(player)
	await t.frames(2)
	t.near(camera.global_position, Vector3(200, 1.5, 5), 0.01)
	var wall := StaticBody3D.new()
	var box := CollisionShape3D.new()
	box.shape = BoxShape3D.new()
	(box.shape as BoxShape3D).size = Vector3(10, 10, 1)
	wall.add_child(box)
	wall.position = Vector3(200, 0, 3.5)
	main.add_child(wall)
	await t.frames(2)
	t.near(camera.global_position.z, 2.75, 0.05) # 25 cm in front of the wall, at once.
	wall.free()
	await t.frames(5)
	t.ok(camera.global_position.z > 2.8 and camera.global_position.z < 4.5) # Back slowly.
	await t.frames(120)
	t.near(camera.global_position.z, 5.0, 0.05)
	camera.yaw = 90.0
	await t.frames(1)
	t.near(camera.global_position, Vector3(205, 1.5, 0), 0.05)
	camera.turn_behind = 0.2
	for i in 90:
		player.position.z -= 0.1
		await t.frames(1)
	t.near(camera.yaw, 0.0, 1.0)


# With physics interpolation Godot would draw a camera that is moved in every frame at a place between two old ones.
func test_what_moves_in_every_frame_is_not_interpolated(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	for kind: Array in [[Node3D.new(), CharacterBody3D.new(), BcCamera3D.new()], [Node2D.new(), CharacterBody2D.new(), BcCamera2D.new()]]:
		var camera: Node = kind[2]
		for i in 2:
			main.add_child(kind[i])
		main.add_child(camera)
		camera.target = kind[0]
		await t.frames(2)
		t.eq(camera.is_physics_interpolated(), false)
		camera.target = kind[1]
		await t.frames(2)
		t.eq(camera.physics_interpolation_mode, Node.PHYSICS_INTERPOLATION_MODE_INHERIT)
