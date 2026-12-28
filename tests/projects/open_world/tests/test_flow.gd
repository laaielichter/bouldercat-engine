extends RefCounted


func flow(main: Node3D, ground: Callable, size := 24.0, terrain: BcTerrain = null) -> BcFlow:
	var made := BcFlow.new()
	made.area = Rect2(-size / 2, -size / 2, size, size)
	made.open_sides = false
	made.ground = ground
	made.terrain = terrain
	main.add_child(made)
	return made


func test_water_finds_its_level_and_none_is_lost(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	# Two hollows with a ridge between them. The left one gets more than fits in it.
	var water := flow(main, func(x: float, z: float) -> float: return 3.0 - 3.0 * exp(-(Vector2(absf(x) - 6.0, z).length_squared()) / 12.0) if absf(z) < 11.0 else 4.0)
	water.friction = 0.5
	water.pour(Vector3(-6, 0, 0), 60.0)
	await t.frames(4)
	t.near(water.volume(), 60.0, 0.1)
	await t.frames(900)
	t.near(water.volume(), 60.0, 0.1, "nothing is lost")
	var left := water.height_at(-6, 0)
	t.ok(left > 1.0, str(left))
	t.near(water.height_at(-4.5, 0.5), left, 0.02, "flat")
	t.near(water.height_at(-6.5, 2.0), left, 0.02, "flat")
	t.ok(water.flow_at(-6, 0).length() < 0.1, "still")
	t.eq(water.height_at(0.5, 10.5), -INF, "dry")
	t.eq(water.height_at(100, 0), -INF, "outside")
	t.near(water.depth_of(Vector3(-6, 0.5, 0)), left - 0.5, 0.001)


func test_a_dam_breaks(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var dam := [true]
	# A channel that goes down to +x, with a dam at x = 0.
	var water := flow(main, func(x: float, z: float) -> float:
		if absf(z) > 3.0:
			return 6.0
		return 5.0 if dam[0] and absf(x) < 1.0 else 2.0 - x * 0.05)
	water.pour(Vector3(-8, 0, 0), 100.0)
	await t.frames(600)
	t.ok(water.height_at(-6, 0) > 2.5)
	t.eq(water.height_at(6, 0), -INF, "dry behind the dam")
	dam[0] = false
	water.ground_changed(Vector3.ZERO, 5.0)
	await t.frames(60)
	t.ok(water.flow_at(0.5, 0.5).x > 1.0, "it streams through: %s" % water.flow_at(0.5, 0.5))
	await t.frames(300)
	t.ok(water.height_at(6, 0) > 1.7, "and arrives")
	t.near(water.volume(), 100.0, 0.1)


func test_springs_and_open_sides(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var water := flow(main, func(x: float, z: float) -> float: return absf(z) * 0.5 - x * 0.1)
	water.open_sides = true
	water.springs = [Vector4(-9, 0, 0, 1.5)]
	await t.frames(60)
	t.near(water.volume(), 1.5, 0.1, "after a second")
	await t.frames(1800)
	var some := water.volume()
	await t.frames(300)
	t.near(water.volume(), some, some * 0.03, "as much goes out as comes in")
	t.ok(water.flow_at(5, 0).x > 0.3, "a brook: %s" % water.flow_at(5, 0))
	var saved := water.get_depths()
	water.springs = []
	water.drying = 0.05
	await t.frames(1200)
	t.ok(water.volume() < 0.05, "all gone: %.3f" % water.volume())
	water.drying = 0.0
	water.put_depths(saved)
	await t.frames(3)
	t.near(water.volume(), some, some * 0.05, "as it was saved")


func test_the_same_each_time_and_asleep_when_still(t) -> void:
	var ends: Array[PackedFloat32Array] = []
	for attempt in 2:
		var main: Node3D = await t.scene("res://main.tscn")
		var water := flow(main, func(x: float, z: float) -> float: return sin(x * 0.7) + cos(z * 0.6), 80.0)
		water.pour(Vector3(1, 0, 2), 30.0)
		await t.frames(200)
		ends.append(water.get_depths())
		if attempt == 1:
			t.ok(not water._awake.has(water._bands[0]) and water._awake.size() > 0, "where it stays dry it costs nothing")
	t.eq(ends[0], ends[1])


func test_digging_lets_water_in_and_things_float_along(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var ground := BcTerrain.new()
	ground.shape = func(_x: float, _z: float) -> float: return 0.0
	main.add_child(ground)
	var caves := BcCaves.new()
	caves.terrain = ground
	caves.cave_width = 0.0
	caves.area = AABB(Vector3(-16, -12, -16), Vector3(32, 24, 32))
	main.add_child(caves)
	var water := flow(main, Callable(), 24.0, ground)
	await t.frames(3)
	caves.dig(Vector3(-5, 0, 0), 4.0)
	t.near(ground.surface_at(-5, 0), -4.0, 0.3)
	t.near(ground.surface_at(8, 3), 0.0, 0.05)
	water.pour(Vector3(-5, 0, 0), 60.0)
	await t.frames(300)
	var before := water.height_at(-5, 0)
	t.ok(before > -2.5 and before < 0.0, "a pond in the hole: %s" % before)
	var ball := RigidBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = SphereShape3D.new()
	ball.add_child(shape)
	var floater := BcFloater.new()
	floater.water = water
	ball.add_child(floater)
	ball.position = Vector3(-5, before, 0)
	main.add_child(ball)
	await t.frames(120)
	t.near(ball.position.y, water.height_at(ball.position.x, ball.position.z), 0.25, "it floats")
	# A second hole beside the first, lower than the water.
	caves.dig(Vector3(0, -2, 0), 4.0)
	await t.frames(300)
	t.ok(water.height_at(1, 0) > -6.0, "the water runs into it")
	t.ok(water.height_at(-5, 0) < before - 0.2, "and is lower here")
	t.near(water.volume(), 60.0, 0.2)
