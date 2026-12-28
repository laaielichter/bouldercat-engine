extends RefCounted


func world(t, change := Callable()) -> Array:
	var main: Node3D = await t.scene("res://main.tscn")
	var walker := Node3D.new()
	main.add_child(walker)
	var ground := BcTerrain.new()
	ground.height = 12.0
	ground.follow = [walker]
	main.add_child(ground)
	var caves := BcCaves.new()
	caves.terrain = ground
	caves.area = AABB(Vector3(-33, -30, -20), Vector3(60, 45, 50)) # Not on the squares of the ground, and over several pieces.
	caves.follow = [walker]
	caves.collision_distance = 200.0
	if change.is_valid():
		change.call(ground, caves)
	main.add_child(caves)
	await t.frames(3)
	return [main, walker, ground, caves]


func hits(main: Node3D, from: Vector3, to: Vector3) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var space := main.get_world_3d().direct_space_state
	var way := from.direction_to(to)
	while found.size() < 50:
		var ray := PhysicsRayQueryParameters3D.create(from, to)
		var hit := space.intersect_ray(ray)
		if hit.is_empty():
			return found
		found.append(hit)
		from = hit.position + way * 0.02
	return found


func test_the_surface_is_where_ground_becomes_air(t) -> void:
	var scene: Array = await world(t)
	var caves: BcCaves = scene[3]
	t.ok(caves.area.position.x == -34.0 or caves.area.position.x == -32.0, "on the squares of the ground")
	var tunnels := 0
	var wrong := 0
	for i in 300:
		var x := caves.area.position.x + 1.0 + fposmod(i * 7.31, caves.area.size.x - 2.0)
		var z := caves.area.position.z + 1.0 + fposmod(i * 3.77, caves.area.size.z - 2.0)
		var found := hits(scene[0], Vector3(x, 60, z), Vector3(x, -29, z))
		tunnels += int(found.size() > 1)
		for hit in found:
			# A ray only finds what it meets from the air side. The points are 1 m apart, so look a little further.
			wrong += int(hit.normal.y > 0.4 and (not caves.is_solid(hit.position - hit.normal * 0.6) or caves.is_solid(hit.position + hit.normal * 0.6)))
	t.ok(wrong < 6, "%d of 300 are wrong" % wrong)
	t.ok(tunnels > 20, "%d places have a tunnel below" % tunnels)


func test_it_fits_in_the_ground_around_it(t) -> void:
	var scene: Array = await world(t, func(_ground: BcTerrain, caves: BcCaves) -> void: caves.cave_width = 0.0)
	var ground: BcTerrain = scene[2]
	var area: AABB = scene[3].area
	var worst := 0.0
	var missing := 0
	for i in 800:
		# Along the four sides, from 3 m outside to 3 m inside.
		var along := fposmod(i * 0.619, 1.0)
		var out := -3.0 + 6.0 * fposmod(i * 0.377, 1.0)
		var place: Vector3 = [Vector3(area.position.x - out, 0, area.position.z + along * area.size.z), Vector3(area.end.x + out, 0, area.position.z + along * area.size.z),
			Vector3(area.position.x + along * area.size.x, 0, area.position.z - out), Vector3(area.position.x + along * area.size.x, 0, area.end.z + out)][i % 4]
		var ray := PhysicsRayQueryParameters3D.create(place + Vector3.UP * 60, place - Vector3.UP * 60)
		var hit: Dictionary = scene[0].get_world_3d().direct_space_state.intersect_ray(ray)
		if hit.is_empty():
			missing += 1
		else:
			worst = maxf(worst, absf(hit.position.y - ground.height_at(place.x, place.z)))
	t.eq(missing, 0, "no holes along the edge")
	t.ok(worst < 0.35, "no step along the edge: %.2f m" % worst)
	var inside := hits(scene[0], Vector3(area.get_center().x, 60, area.get_center().z), Vector3(area.get_center().x, -29, area.get_center().z))
	t.eq(inside.size(), 1, "the terrain itself isn't there")


func test_the_triangles_look_to_the_air_and_have_no_cracks(t) -> void:
	var scene: Array = await world(t)
	var caves: BcCaves = scene[3]
	var wrong := 0
	var count := 0
	var sides := {}
	for block: BcCaves.Block in caves._blocks.values():
		var corner := caves._corner(block)
		for i in range(0, block.faces.size(), 3):
			var a := block.faces[i]
			var b := block.faces[i + 1]
			var c := block.faces[i + 2]
			var normal := (c - a).cross(b - a)
			count += 1
			if normal.length() > 0.05:
				var middle := corner + (a + b + c) / 3.0
				wrong += int(caves.is_solid(middle + normal.normalized() * 0.4) and not caves.is_solid(middle - normal.normalized() * 0.4))
			for pair: Array in [[a, b], [b, c], [c, a]]:
				var from: Vector3 = (corner + pair[0]).snappedf(0.001)
				var to: Vector3 = (corner + pair[1]).snappedf(0.001)
				var key := [from, to] if from < to else [to, from]
				sides[key] = sides.get(key, 0) + 1
	t.ok(count > 5000 and wrong < count / 500.0, "%d of %d look the wrong way" % [wrong, count])
	var open := 0
	for key: Array in sides:
		if sides[key] == 1 and caves.area.grow(-0.6).has_point(key[0]):
			open += 1
	t.eq(open, 0, "every side of a triangle has a neighbor, also between blocks")


func test_digging_and_filling(t) -> void:
	var scene: Array = await world(t, func(_ground: BcTerrain, caves: BcCaves) -> void: caves.cave_width = 0.0)
	var main: Node3D = scene[0]
	var caves: BcCaves = scene[3]
	var top: float = scene[2].height_at(0, 0)
	t.eq(hits(main, Vector3(0, 60, 0), Vector3(0, -29, 0)).size(), 1)
	caves.dig(Vector3(0, top - 10, 0), 4.0)
	t.ok(not caves.is_solid(Vector3(0, top - 10, 0)) and caves.is_solid(Vector3(0, top - 3, 0)), "at once")
	await t.frames(3)
	var found := hits(main, Vector3(0, 60, 0), Vector3(0, -29, 0))
	t.eq(found.size(), 2, "a hollow below the ground")
	t.near(found[-1].position.y, top - 14, 0.4, "its floor")
	found = hits(main, Vector3(0, top - 10, 0), Vector3(0, 60, 0))
	t.near(found[0].position.y, top - 6, 0.4, "its ceiling")
	caves.fill(Vector3(0, top - 10, 0), 5.0)
	await t.frames(3)
	t.eq(hits(main, Vector3(0, 60, 0), Vector3(0, -29, 0)).size(), 1, "filled")
	caves.dig(Vector3(caves.area.end.x, 0, 0), 9.0)
	caves.dig(Vector3(0, -30, 0), 9.0)
	t.ok(caves.is_solid(Vector3(0, -29, 0)) and caves.is_solid(Vector3(caves.area.end.x - 1.0, -15, 0)), "not through the edge")
	# A saved game: the same changes in new caves.
	var other: Array = await world(t, func(_ground: BcTerrain, again: BcCaves) -> void:
		again.cave_width = 0.0
		again.changes = caves.changes.duplicate(true))
	var same := true
	for key in caves._blocks:
		same = same and caves._blocks[key].numbers == other[3]._blocks[key].numbers
	t.ok(same, "the same ground after loading")


func test_no_trees_above_a_cave_mouth(t) -> void:
	var scene: Array = await world(t)
	var ground: BcTerrain = scene[2]
	var caves: BcCaves = scene[3]
	var open := 0
	for x in range(-30, 25):
		for z in range(-17, 27):
			open += int(not ground.is_ground(x, z))
	t.ok(open > 5, "%d places are open" % open)
	var trees := BcScatter.new()
	trees.mesh = BoxMesh.new()
	trees.terrain = ground
	trees.steepest = 90.0
	trees.spacing = 1.0
	trees.load_distance = 40.0
	trees.follow = [scene[1]]
	scene[0].add_child(trees)
	await t.frames(3)
	var floating := 0
	for cell in trees.loaded_cells():
		for thing in trees.things_in(cell):
			floating += int(caves.covers(thing.origin.x, thing.origin.z) and not caves.is_solid(thing.origin - Vector3(0, 1.0, 0)))
	t.ok(floating < 4, "%d trees float" % floating)
	caves.queue_free()
	await t.frames(3)
	t.eq(hits(scene[0], Vector3(0.3, 60, 0.3), Vector3(0.3, -29, 0.3)).size(), 1, "without the caves the terrain closes")
