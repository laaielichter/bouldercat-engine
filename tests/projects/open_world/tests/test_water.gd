extends RefCounted


func sea(t, height: float) -> BcWater:
	var main: Node3D = await t.scene("res://main.tscn")
	var water := BcWater.new()
	water.position.y = 5.0
	water.wave_height = height
	main.add_child(water)
	await t.frames(1)
	return water


func thing(water: BcWater, under: float) -> RigidBody3D:
	var body := RigidBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new() # A cube of 1 m.
	body.add_child(shape)
	var floater := BcFloater.new()
	floater.water = water
	floater.under = under
	body.add_child(floater)
	body.position = Vector3(3, 7, 3)
	water.get_parent().add_child(body)
	return body


func test_the_height_is_that_of_the_picture(t) -> void:
	var water := await sea(t, 2.0)
	water.time = 12.3
	var lowest := INF
	var highest := -INF
	for i in 300:
		# As the shader does it: from water at rest to where it ends up.
		var rest := Vector2(i * 1.37, i * -0.71)
		var place := Vector3(rest.x, 5.0, rest.y)
		for k in BcWater.WAVES:
			var wave: Vector4 = water.material.get_shader_parameter("bc_waves")[k]
			var phase: float = rest.dot(Vector2(wave.x, wave.y)) * wave.z - water.material.get_shader_parameter("bc_speeds")[k] * water.time
			place += Vector3(wave.x * cos(phase) * water.choppy, sin(phase), wave.y * cos(phase) * water.choppy) * wave.w
		t.near(water.height_at(place.x, place.z), place.y, 0.03)
		lowest = minf(lowest, place.y)
		highest = maxf(highest, place.y)
	t.ok(highest - lowest > 1.0 and highest - lowest <= 2.0, "waves of %.2f m" % (highest - lowest))


func test_things_float_and_sink(t) -> void:
	var water := await sea(t, 0.0)
	var wood := thing(water, 0.6)
	var stone := thing(water, 1.5)
	stone.position.x = 9.0
	await t.frames(600)
	t.near(wood.position.y, 4.9, 0.03, "60 percent under water")
	t.near(wood.get_child(1).wet, 0.6, 0.03)
	t.ok(stone.position.y < 0.0, "a stone sinks")


func test_floating_on_waves(t) -> void:
	var water := await sea(t, 2.0)
	var wood := thing(water, 0.5)
	await t.frames(300)
	var furthest := 0.0
	var tilt := 0.0
	for i in 600:
		await t.frames(1)
		furthest = maxf(furthest, absf(water.depth_of(wood.position)))
		tilt = maxf(tilt, wood.basis.y.angle_to(Vector3.UP))
	t.ok(furthest < 0.45, "it stays on the water, at most %.2f m from it" % furthest)
	t.ok(tilt > 0.02, "it moves with the waves: %.2f" % tilt)


func test_a_lake_ends(t) -> void:
	var water := await sea(t, 0.0)
	water.area = Rect2(0, 0, 10, 10)
	t.eq([water.height_at(5, 5), water.height_at(11, 5), water.depth_of(Vector3(5, 3, 5))], [5.0, -INF, 2.0])
	t.eq([water.normal_at(5, 5), water.normal_at(0.1, 5), water.normal_at(20, 5)], [Vector3.UP, Vector3.UP, Vector3.UP])
