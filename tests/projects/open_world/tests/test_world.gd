extends RefCounted


func open(t) -> Array:
	var main: Node3D = await t.scene("res://main.tscn")
	var walker := Node3D.new()
	main.add_child(walker)
	return [main, walker]


func test_children_leave_and_come_back_as_they_were(t) -> void:
	var scene: Array = await open(t)
	var walker: Node3D = scene[1]
	var world := BcWorld.new()
	world.cell_size = 10.0
	world.load_distance = 20.0
	world.keep_distance = 5.0
	world.follow = [walker]
	var near := Node3D.new()
	near.position = Vector3(5, 1, 5)
	var far := Node3D.new()
	far.position = Vector3(105, 2, 5)
	world.add_child(near)
	world.add_child(far)
	scene[0].add_child(world)
	await t.frames(3)
	t.eq([near.is_inside_tree(), far.is_inside_tree()], [true, false])
	near.position.x = 7.0
	near.set_meta("health", 3)
	walker.position.x = 33.0 # The edge of the cell is 23 away: kept, but not loaded again.
	await t.frames(3)
	t.ok(near.is_inside_tree(), "no loading and unloading at the edge")
	walker.position.x = 100.0
	await t.frames(3)
	t.eq([near.is_inside_tree(), far.is_inside_tree()], [false, true])
	t.eq(far.global_position, Vector3(105, 2, 5))
	walker.position.x = 0.0
	await t.frames(3)
	t.eq([near.is_inside_tree(), near.global_position, near.get_meta("health")], [true, Vector3(7, 1, 5), 3])
	# What walks to another cell stays with the player when its first cell goes.
	near.position.x = 45.0
	walker.position.x = 50.0
	await t.frames(3)
	t.ok(near.is_inside_tree(), "it came along")
	t.eq(near.global_position, Vector3(45, 1, 5))
	var late := Node3D.new()
	late.position = Vector3(500, 0, 0)
	world.put(late)
	t.ok(not late.is_inside_tree(), "put far away")
	walker.position.x = 500.0
	await t.frames(3)
	t.ok(late.is_inside_tree() and not near.is_inside_tree(), "put works later too")
	late.queue_free()
	await t.frames(2)
	walker.position.x = 0.0
	await t.frames(3)
	walker.position.x = 500.0
	await t.frames(3)
	t.eq(world.cell_node(Vector2i(50, 0)).get_child_count(), 0, "what was freed stays away")


func test_cells_from_a_folder(t) -> void:
	for wait: bool in [true, false]:
		var scene: Array = await open(t)
		var walker: Node3D = scene[1]
		walker.position = Vector3(200, 0, -5)
		var world := BcWorld.new()
		world.cell_size = 10.0
		world.load_distance = 20.0
		world.far_distance = 100.0
		world.folder = "res://cells"
		world.follow = [walker]
		var came := []
		world.cell_loaded.connect(func(cell: Vector2i, _node: Node3D) -> void: came.append(cell))
		world.cell_unloading.connect(func(cell: Vector2i, _node: Node3D) -> void: came.append(-cell))
		scene[0].add_child(world)
		world._always_wait = wait
		await t.frames(3)
		t.eq(world.get_child_count(), 0, "nothing near")
		walker.position.x = 60.0
		await wait_for(t, func() -> bool: return world.get_child_count() > 0)
		t.eq(world.get_child(0).name, &"FarHouse")
		t.ok(world.get_child(0).visible, "the simple one is far away")
		walker.position.x = 5.0
		await wait_for(t, func() -> bool: return not came.is_empty())
		t.eq(came, [Vector2i(0, -1)])
		t.eq(world.cell_node(Vector2i(0, -1)).get_node("Scene/Door").global_position, Vector3(4, 0, -4))
		t.ok(not world.get_child(0).visible, "and hidden near by")
		walker.position.x = 90.0
		await t.frames(3)
		t.eq(came, [Vector2i(0, -1), Vector2i(0, 1)])
		t.ok(world.get_child(0).visible, "and back again")


func wait_for(t, ready: Callable) -> void:
	for i in 300:
		if ready.call():
			return
		OS.delay_msec(2)
		await t.frames(1)
	t.fail("it never came")


# Every place within sight has to be covered by exactly one visible piece.
func holes(ground: BcTerrain, around: Vector3) -> int:
	var wrong := 0
	for i in 200:
		var place := around + Vector3(sin(i * 2.4), 0, cos(i * 2.4)) * i * 4.0
		var count := 0
		for key: Vector3i in ground._shown:
			var width := ground.tile_size * (1 << key.z)
			if ground._shown[key].visible and floori(place.x / width) == key.x and floori(place.z / width) == key.y:
				count += 1
		wrong += int(count != 1)
	return wrong


func test_ground_has_no_holes_while_it_loads(t) -> void:
	var scene: Array = await open(t)
	var walker: Node3D = scene[1]
	var ground := BcTerrain.new()
	ground.view_distance = 1000.0
	ground.quads = 8
	ground.follow = [walker]
	scene[0].add_child(ground)
	ground._always_wait = false
	await t.frames(2)
	t.eq(holes(ground, walker.position), 0, "at the start")
	for step in 60:
		walker.position += Vector3(17, 0, 9)
		await t.frames(1)
		if step % 5 == 0:
			t.eq(holes(ground, walker.position), 0, "after step %d" % step)
	await wait_for(t, func() -> bool: return ground.describe().waiting == 0)
	t.eq(holes(ground, walker.position), 0, "at the end")
	t.eq(ground._shown.size(), ground._wanted.size(), "nothing old is left")
	walker.position = Vector3(-20000, 0, 8000) # A jump.
	ground.load_now()
	t.eq(holes(ground, walker.position), 0, "after a jump")


func test_standing_is_where_the_ground_is(t) -> void:
	for kind in ["noise", "shape", "picture"]:
		var scene: Array = await open(t)
		var walker: Node3D = scene[1]
		walker.position = Vector3(-130.3, 0, 77.7)
		var ground := BcTerrain.new()
		ground.follow = [walker]
		if kind == "shape":
			ground.shape = func(x: float, z: float) -> float: return x * 0.25 + z * 0.5
		elif kind == "picture":
			var picture := Image.create_empty(3, 3, false, Image.FORMAT_RF)
			picture.fill(Color.BLACK)
			picture.set_pixel(1, 1, Color.WHITE)
			ground.height_map = ImageTexture.create_from_image(picture)
		scene[0].add_child(ground)
		await t.frames(3)
		if kind == "shape":
			t.near(ground.height_at(8, 4), 4.0, 0.001)
			t.near(ground.normal_at(8, 4).x, Vector3(-0.25, 1, -0.5).normalized().x, 0.001)
		if kind == "picture":
			t.near(ground.height_at(0, 0), ground.height, 0.01, "the middle is white")
			t.near(ground.height_at(256, 0), ground.height * 0.5, 0.01, "halfway")
			t.near(ground.height_at(9999, 9999), 0.0, 0.1, "beyond the edge")
		for i in 20:
			var place := walker.position + Vector3(sin(i * 1.9), 0, cos(i * 1.9)) * i * 2.0
			var ray := PhysicsRayQueryParameters3D.create(Vector3(place.x, 500, place.z), Vector3(place.x, -500, place.z))
			var hit: Dictionary = ground.get_world_3d().direct_space_state.intersect_ray(ray)
			t.ok(not hit.is_empty(), "there is ground")
			if hit:
				t.near(hit.position.y, ground.height_at(place.x, place.z), 0.25, kind)
		ground.free() # The next one is in the same place.


func scatter(scene: Array) -> BcScatter:
	var things := BcScatter.new()
	things.mesh = BoxMesh.new()
	things.follow = [scene[1]]
	things.collision_shape = SphereShape3D.new()
	return things


func test_scatter_is_always_the_same_and_follows_the_rules(t) -> void:
	var scene: Array = await open(t)
	var ground := BcTerrain.new()
	ground.follow = [scene[1]]
	scene[0].add_child(ground)
	var things := scatter(scene)
	things.terrain = ground
	things.lowest = 0.0
	things.steepest = 15.0
	things.only = func(place: Vector3, _up: Vector3) -> bool: return absf(place.x) > 6.0
	scene[0].add_child(things)
	await t.frames(3)
	var count := 0
	for cell in things.loaded_cells():
		for thing in things.things_in(cell):
			count += 1
			var up := ground.normal_at(thing.origin.x, thing.origin.z)
			t.ok(thing.origin.y >= 0.0 and absf(thing.origin.x) > 6.0 and up.y >= cos(deg_to_rad(15.1)), "the rules hold")
			t.near(thing.origin.y, ground.height_at(thing.origin.x, thing.origin.z), 0.001)
	t.ok(count > 100, "%d things" % count)
	var again := scatter(scene)
	again.terrain = ground
	again.lowest = 0.0
	again.steepest = 15.0
	again.only = things.only
	scene[0].add_child(again) # Not loaded yet: things_in works before the cell is there.
	var cell := things.loaded_cells()[7]
	t.eq(again.things_in(cell), things.things_in(cell))


func test_scatter_cover(t) -> void:
	var scene: Array = await open(t)
	for clumps: float in [0.0, 30.0]:
		var things := scatter(scene)
		things.cover = 0.5
		things.clump_size = clumps
		scene[0].add_child(things)
		var count := 0
		for x in 20:
			for z in 20:
				count += things.things_in(Vector2i(x, z)).size()
		t.near(count / 14400.0, 0.5, 0.08, "half of the places, groups of %s m" % clumps) # 6 x 6 places in a cell.


func test_taking_a_thing_away(t) -> void:
	var scene: Array = await open(t)
	var things := scatter(scene)
	scene[0].add_child(things)
	await t.frames(3)
	var found := things.nearest(Vector3(3, 0, 3), 10.0)
	var place: Vector3 = found.transform.origin
	var ray := PhysicsRayQueryParameters3D.create(place + Vector3.UP * 9, place - Vector3.UP * 9)
	var space: PhysicsDirectSpaceState3D = scene[0].get_world_3d().direct_space_state
	t.ok(not space.intersect_ray(ray).is_empty(), "it is solid")
	var before := things.things_in(found.cell).size()
	t.eq(things.take(place, 1.0).number, found.number)
	await t.frames(2)
	t.eq(things.things_in(found.cell).size(), before - 1)
	t.ok(space.intersect_ray(ray).is_empty(), "nothing is left to walk into")
	scene[1].position.x = 5000.0
	await t.frames(2)
	scene[1].position.x = 0.0
	await t.frames(2)
	t.eq(things.things_in(found.cell).size(), before - 1, "it stays away")
	t.eq(things.nearest(Vector3(3, 50, 3), 0.01), {}, "nothing that near")
