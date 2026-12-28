extends RefCounted


func tower(t, mesh: Mesh) -> BcBreakable:
	var main: Node3D = await t.scene("res://main.tscn")
	var thing := BcBreakable.new()
	thing.mesh = mesh
	thing.position = Vector3(3, 2, 1)
	thing.pieces = 30
	main.add_child(thing)
	await t.frames(2)
	return thing


func test_pieces_fill_the_whole_shape(t) -> void:
	var box := BoxMesh.new()
	box.size = Vector3(1, 4, 2)
	var thing: BcBreakable = await tower(t, box)
	t.eq(thing.left(), 30)
	t.near(volume(thing), 8.0, 0.01, "together as large as the box")
	for part in thing._parts:
		t.ok(not part.neighbors.is_empty(), "every piece touches another")
		for other in part.neighbors:
			t.ok(thing._parts[other].neighbors.has(thing._parts.find(part)), "both ways")
		for point in part.shape.points:
			var place := (point + part.middle).abs()
			t.ok(place.x < 0.501 and place.y < 2.001 and place.z < 1.001, "inside the box")
		# Outside means clockwise to Godot, so the normal of each triangle has to look away from the middle.
		var faces := part.mesh.get_faces()
		for i in range(0, faces.size(), 3):
			t.ok((faces[i + 2] - faces[i]).cross(faces[i + 1] - faces[i]).dot(faces[i]) > 0.0, "seen from outside")
	# A mesh with its middle elsewhere, and one that isn't convex.
	var moved := SurfaceTool.new()
	moved.append_from(box, 0, Transform3D(Basis.IDENTITY, Vector3(50, 0, 0)))
	t.near(volume(await tower(t, moved.commit())), 8.0, 0.01, "far from its origin")
	var ball: BcBreakable = await tower(t, SphereMesh.new()) # The ball itself is 0.52.
	t.ok(volume(ball) > 0.5 and volume(ball) < 0.65, "around a ball: %s" % volume(ball))


func volume(thing: BcBreakable) -> float:
	thing._wait()
	var sum := 0.0
	for part in thing._parts:
		sum += part.volume
	return sum


func test_a_tower_without_a_foot_comes_down(t) -> void:
	var box := BoxMesh.new()
	box.size = Vector3(1, 4, 1)
	var thing: BcBreakable = await tower(t, box)
	var came: Array[RigidBody3D] = []
	thing.broken.connect(func(made: Array[RigidBody3D]) -> void: came.append_array(made))
	t.eq(thing.hit(Vector3(50, 0, 0), 1.0), 0, "missed")
	var top := thing.hit(Vector3(3, 4, 1), 0.3)
	t.ok(top > 0 and top < 12, "only the top: %d" % top)
	t.eq(thing.left(), 30 - top)
	await t.frames(30)
	t.eq(thing.left(), 30 - top, "the rest stands")
	var space := thing.get_world_3d().direct_space_state
	t.ok(not space.intersect_ray(PhysicsRayQueryParameters3D.create(Vector3(0, 0.5, 1), Vector3(6, 0.5, 1))).is_empty(), "and is solid")
	thing.hit(Vector3(3, 0, 1), 0.9)
	t.eq(came.size(), 30, "without its foot nothing stays")
	var height := came[-1].position.y
	await t.frames(30)
	t.ok(not is_instance_valid(thing), "nothing is left")
	t.ok(came[-1].position.y < height - 0.5, "it falls")
	await t.frames(60 * 21)
	t.ok(not is_instance_valid(came[0]), "and disappears")
