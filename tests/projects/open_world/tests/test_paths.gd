extends RefCounted


## A walker with an agent, on ground, with ways around it.
class Walker:
	extends CharacterBody3D
	var agent := NavigationAgent3D.new()
	var speed := 20.0
	var stood_still := 0

	func _init() -> void:
		var shape := CollisionShape3D.new()
		shape.shape = CapsuleShape3D.new()
		(shape.shape as CapsuleShape3D).radius = 0.4
		(shape.shape as CapsuleShape3D).height = 1.8
		shape.position.y = 0.9
		add_child(shape)
		agent.path_desired_distance = 1.0
		agent.target_desired_distance = 1.5
		add_child(agent)

	func _physics_process(delta: float) -> void:
		if agent.is_navigation_finished():
			velocity = Vector3(0, velocity.y - 20.0 * delta, 0)
		else:
			var way := (agent.get_next_path_position() - global_position) * Vector3(1, 0, 1)
			velocity = way.normalized() * speed + Vector3.UP * (velocity.y - 20.0 * delta)
		var before := position
		move_and_slide()
		stood_still += int((position - before).length() < speed * delta * 0.2)


func open(t, ground: BcTerrain = null, change := Callable()) -> Array:
	var main: Node3D = await t.scene("res://main.tscn")
	var walker := Walker.new()
	if ground:
		ground.follow = [walker]
		main.add_child(ground)
		walker.position = ground.on_ground(Vector3.ZERO)
	main.add_child(walker)
	var paths := BcPaths.new()
	paths.follow = [walker]
	if change.is_valid():
		change.call(main, paths)
	main.add_child(paths)
	await t.frames(3)
	return [main, walker, paths]


func block(main: Node3D, place: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	(shape.shape as BoxShape3D).size = size
	body.add_child(shape)
	body.position = place
	main.add_child(body)
	return body


func length(way: PackedVector3Array) -> float:
	var sum := 0.0
	for i in range(1, way.size()):
		sum += way[i].distance_to(way[i - 1])
	return sum


func test_walking_over_ten_pieces_of_hills(t) -> void:
	var ground := BcTerrain.new()
	ground.noise_seed = 3
	ground.height = 60.0
	var scene: Array = await open(t, ground)
	var walker: Walker = scene[1]
	var goal := ground.on_ground(Vector3(350, 0, 60))
	walker.agent.target_position = goal
	var crossed := {}
	for i in 1800:
		await t.frames(1)
		crossed[floori(walker.position.x / 32.0)] = true
		if walker.position.distance_to(goal) < 3.0:
			break
	t.near(walker.position.distance_to(goal), 0.0, 3.0, "there")
	t.ok(crossed.size() > 10, "%d pieces" % crossed.size())
	t.ok(walker.stood_still < 20, "never stuck: %d" % walker.stood_still)
	t.ok(scene[2].describe().pieces < 60, "what is behind is forgotten: %s" % scene[2].describe())


func test_every_edge_connects(t) -> void:
	var ground := BcTerrain.new()
	ground.noise_seed = 5
	ground.height = 70.0
	var scene: Array = await open(t, ground)
	var paths: BcPaths = scene[2]
	var asked := 0
	for edge: float in [-32.0, 0.0, 32.0]:
		for i in range(-60, 61, 3):
			for turned in 2:
				var from := ground.on_ground(Vector3(edge - 1.5, 0, i) if turned else Vector3(i, 0, edge - 1.5))
				var to := ground.on_ground(Vector3(edge + 1.5, 0, i) if turned else Vector3(i, 0, edge + 1.5))
				if minf(ground.normal_at(from.x, from.z).y, ground.normal_at(to.x, to.z).y) < 0.85:
					continue
				asked += 1
				var way := paths.way(from, to)
				if not paths.can_reach(from, to) or length(way) > 6.0:
					t.fail("no way from %s to %s: %s" % [from, to, way])
	t.ok(asked > 150, "%d places" % asked)


func test_around_trees(t) -> void:
	var ground := BcTerrain.new()
	ground.height = 20.0
	var forest := BcScatter.new()
	forest.mesh = BoxMesh.new()
	forest.spacing = 4.0
	forest.collision_shape = CylinderShape3D.new()
	(forest.collision_shape as CylinderShape3D).radius = 0.6
	(forest.collision_shape as CylinderShape3D).height = 4.0
	forest.collision_height = 2.0
	var scene: Array = await open(t, ground, func(main: Node3D, paths: BcPaths) -> void:
		forest.terrain = ground
		forest.follow = paths.follow
		main.add_child(forest))
	var paths: BcPaths = scene[2]
	var trees: Array[Transform3D] = []
	for x in range(-2, 2):
		for z in range(-2, 2):
			trees.append_array(forest.things_in(Vector2i(x, z)))
	t.ok(trees.size() > 200, "%d trees" % trees.size())
	var least := INF
	for i in 12:
		var way := paths.way(ground.on_ground(Vector3(-50, 0, i * 8 - 48)), ground.on_ground(Vector3(50, 0, 40 - i * 7)))
		t.ok(way.size() > 2 and length(way) < 160.0, "way %d: %d places, %.0f m" % [i, way.size(), length(way)])
		for k in range(1, way.size()):
			for tree in trees:
				var near := Geometry2D.get_closest_point_to_segment(Vector2(tree.origin.x, tree.origin.z), Vector2(way[k - 1].x, way[k - 1].z), Vector2(way[k].x, way[k].z))
				least = minf(least, near.distance_to(Vector2(tree.origin.x, tree.origin.z)))
	t.ok(least > 0.85, "%.2f m from the nearest tree" % least) # 1.1 minus one square.
	# Where a tree was cut one can walk.
	var tree := forest.nearest(Vector3.ZERO, 20.0)
	var place: Vector3 = tree.transform.origin
	t.ok(not paths.can_reach(ground.on_ground(Vector3(-50, 0, -48)), place, 0.7), "a tree stands there")
	forest.take(place, 1.0)
	await t.frames(3)
	t.ok(paths.can_reach(ground.on_ground(Vector3(-50, 0, -48)), place, 0.7), "it was cut")


func test_what_is_built_and_broken(t) -> void:
	var scene: Array = await open(t, null, func(main: Node3D, _paths: BcPaths) -> void: block(main, Vector3(0, -0.5, 0), Vector3(200, 1, 200)))
	var paths: BcPaths = scene[2]
	var from := Vector3(-5, 0, 3)
	var to := Vector3(5, 0, 3)
	t.near(length(paths.way(from, to)), 10.0, 0.5, "straight on")
	var told := [0]
	paths.ways_changed.connect(func() -> void: told[0] += 1)
	var wall := block(scene[0], Vector3(0, 1.5, 0), Vector3(1, 3, 30))
	await t.frames(60)
	t.ok(told[0] > 0, "ways_changed")
	t.ok(length(paths.way(from, to)) > 20.0, "around the wall: %.1f" % length(paths.way(from, to)))
	wall.position.z = 40.0
	await t.frames(60)
	t.near(length(paths.way(from, to)), 10.0, 0.5, "the wall went away")
	wall.position.z = 0.0
	await t.frames(60)
	t.ok(length(paths.way(from, to)) > 20.0, "and came back")
	(wall.get_child(0) as CollisionShape3D).disabled = true
	await t.frames(60)
	t.near(length(paths.way(from, to)), 10.0, 0.5, "its shape is off")
	wall.queue_free()
	var crate := RigidBody3D.new()
	crate.add_child(CollisionShape3D.new())
	(crate.get_child(0) as CollisionShape3D).shape = BoxShape3D.new()
	crate.position = Vector3(0, 0.5, 3)
	scene[0].add_child(crate)
	told[0] = 0
	await t.frames(60)
	t.near(length(paths.way(from, to)), 10.0, 0.5, "what can be pushed aside is no wall")


func test_through_caves(t) -> void:
	var ground := BcTerrain.new()
	ground.shape = func(x: float, z: float) -> float: return 24.0 * smoothstep(14.0, 6.0, absf(x)) # A steep ridge.
	var caves := BcCaves.new()
	var scene: Array = await open(t, ground, func(main: Node3D, paths: BcPaths) -> void:
		caves.terrain = ground
		caves.cave_width = 0.0
		caves.area = AABB(Vector3(-20, -6, -20), Vector3(40, 40, 40))
		caves.follow = paths.follow
		main.add_child(caves)
		paths.distance = 40.0)
	var paths: BcPaths = scene[2]
	var from := Vector3(-18, 0, 0)
	var to := Vector3(18, 0, 0)
	t.ok(not paths.can_reach(from, to), "a ridge between them")
	for x in range(-14, 15):
		caves.dig(Vector3(x, 1.6, 0), 2.2)
	await t.frames(5)
	t.ok(paths.can_reach(from, to), "through the tunnel")
	t.near(length(paths.way(from, to)), 36.0, 3.0)
	caves.fill(Vector3(0, 1.6, 0), 3.5)
	await t.frames(5)
	t.ok(not paths.can_reach(from, to), "it was filled")


func test_the_sea_and_a_bridge(t) -> void:
	var ground := BcTerrain.new()
	ground.shape = func(x: float, _z: float) -> float: return -3.0 * smoothstep(12.0, 4.0, absf(x)) # A river, not steep.
	var scene: Array = await open(t, ground, func(_main: Node3D, paths: BcPaths) -> void:
		paths.lowest = -0.5
		paths.distance = 40.0)
	var paths: BcPaths = scene[2]
	var from := Vector3(-20, 0, 0)
	var to := Vector3(20, 0, 0)
	t.ok(not paths.can_reach(from, to), "a river between them")
	block(scene[0], Vector3(0, 0.0, 8), Vector3(26, 0.4, 3))
	await t.frames(60)
	t.ok(paths.can_reach(from, to), "over the bridge")


func test_somebody_larger_has_a_map_for_itself(t) -> void:
	var scene: Array = await open(t, null, func(main: Node3D, _paths: BcPaths) -> void:
		block(main, Vector3(0, -0.5, 0), Vector3(60, 1, 60))
		block(main, Vector3(0, 1.5, -16), Vector3(1, 3, 28))
		block(main, Vector3(0, 1.5, 16), Vector3(1, 3, 28))) # A gate of 4 m between them.
	var paths: BcPaths = scene[2]
	var giant := BcPaths.new()
	giant.follow = paths.follow
	giant.radius = 2.5
	giant.height = 6.0
	giant.own_map = true
	scene[0].add_child(giant)
	await t.frames(3)
	t.ok(giant.map() != paths.map())
	t.near(length(paths.way(Vector3(-10, 0, 0), Vector3(10, 0, 0))), 20.0, 0.5, "through the gate")
	t.ok(not giant.can_reach(Vector3(-10, 0, 0), Vector3(10, 0, 0)), "it doesn't fit")
	t.ok(giant.can_reach(Vector3(-10, 0, 0), Vector3(-10, 0, 15)), "but it walks elsewhere")
	giant.queue_free()
	await t.frames(2)


func test_ways_are_there_right_after_a_jump(t) -> void:
	var ground := BcTerrain.new()
	ground.height = 30.0
	var scene: Array = await open(t, ground)
	var walker: Walker = scene[1]
	var paths: BcPaths = scene[2]
	for part: Node in [ground, paths]:
		part.set("_always_wait", false) # As in a real game, where the map takes in new pieces on other threads.
	NavigationServer3D.map_set_use_async_iterations(paths.map(), true)
	walker.set_physics_process(false)
	for i in 4:
		walker.position = ground.on_ground(Vector3(i * 37.0, 0, i * 200.0))
		if i % 2:
			await t.frames(2) # Now other threads are at it.
		paths.load_now()
		t.ok(paths.can_reach(walker.position, ground.on_ground(walker.position + Vector3(2, 0, 2)), 2.0), "jump %d" % i)
	NavigationServer3D.map_force_update(paths.map())
	t.ok(NavigationServer3D.map_get_use_async_iterations(paths.map()), "and later as before")


func test_changes_while_other_threads_are_busy(t) -> void:
	var ground := BcTerrain.new()
	ground.height = 30.0
	var forest := BcScatter.new()
	forest.mesh = BoxMesh.new()
	forest.collision_shape = CylinderShape3D.new()
	forest.collision_height = 1.0
	var caves := BcCaves.new()
	var scene: Array = await open(t, ground, func(main: Node3D, paths: BcPaths) -> void:
		forest.terrain = ground
		forest.follow = paths.follow
		main.add_child(forest)
		caves.terrain = ground
		caves.area = AABB(Vector3(-20, -40, -20), Vector3(40, 80, 40))
		caves.follow = paths.follow
		main.add_child(caves))
	var walker: Walker = scene[1]
	var paths: BcPaths = scene[2]
	for part: Node in [ground, forest, caves, paths]:
		part.set("_always_wait", false) # As in a real game.
	NavigationServer3D.map_set_use_async_iterations(paths.map(), true)
	walker.set_physics_process(false)
	for i in 60:
		walker.position = ground.on_ground(Vector3(sin(i * 0.4) * 80.0, 0, i * 3.0))
		if i % 7 == 0:
			ground.noise.set("seed", i)
			ground.rebuild()
		if i % 5 == 0:
			caves.dig(ground.on_ground(Vector3(i % 11, 0, 0)), 2.0)
		if i % 3 == 0:
			forest.take(walker.position, 20.0)
		await t.frames(1)
	forest.queue_free()
	caves.queue_free()
	await t.frames(2)
	paths.get_parent().remove_child(paths)
	scene[0].add_child(paths)
	await t.frames(2)
	paths.load_now()
	await t.frames(2)
	t.ok(paths.is_made(walker.position), "made")
	t.ok(paths.can_reach(walker.position, ground.on_ground(walker.position + Vector3(2, 0, 2)), 2.0))
	ground.queue_free()
	paths.queue_free()
	await t.frames(2)
