extends RefCounted


func body(main: Node3D, at: Vector3, size: Vector3) -> StaticBody3D:
	var made := StaticBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	shape.shape.size = size
	made.position = at
	made.add_child(shape)
	main.add_child(made)
	return made


func actor(main: Node3D, at: Vector3) -> CharacterBody3D:
	var made := CharacterBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = CapsuleShape3D.new()
	shape.position.y = 1.0
	made.position = at
	made.add_child(shape)
	main.add_child(made)
	return made


func spot(main: Node3D, at: Vector3, kind := &"sit") -> BcSpot:
	var made := BcSpot.new()
	made.kind = kind
	made.position = at
	main.add_child(made)
	return made


func test_one_character_for_each_spot(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var near := spot(main, Vector3(2, 0, 0))
	var further := spot(main, Vector3(5, 0, 0))
	spot(main, Vector3(1, 0, 0), &"lever")
	var anna := actor(main, Vector3.ZERO)
	var bob := actor(main, Vector3.ZERO)
	var said: Array[String] = []
	near.claimed.connect(func(_who: Node) -> void: said.append("claimed"))
	near.left.connect(func(_who: Node) -> void: said.append("left"))

	t.eq(BcSpot.nearest(&"sit", anna), near)
	t.ok(near.claim(anna) and near.claim(anna), "claiming twice is fine")
	t.ok(not near.claim(bob), "it is taken")
	t.eq(BcSpot.nearest(&"sit", anna), near, "her own")
	t.eq(BcSpot.nearest(&"sit", bob), further)
	t.eq(BcSpot.nearest(&"sit", bob, 4.0), null, "too far away")
	near.leave(bob)
	t.eq(near.user, anna, "only she can leave it")
	near.leave(anna)
	near.leave(anna)
	t.eq(said, ["claimed", "left"] as Array[String])
	t.ok(near.claim(bob))
	bob.queue_free()
	await t.frames(2)
	t.ok(near.user == null and near.claim(anna), "free again when a character is gone")
	near.leave(anna)
	t.ok(near.claim(anna), "a third time")
	near.leave(anna)
	t.eq(anna.tree_exiting.get_connections().size(), 0, "nothing stays behind")

	near.rest = 0.5
	near.claim(anna)
	near.leave(anna)
	t.ok(not near.is_free(), "it rests")
	await t.frames(32)
	t.ok(near.is_free(), "and comes back")
	near.kind = &"sleep"
	t.eq([BcSpot.all(&"sit", main.get_tree()).size(), BcSpot.all(&"sleep", main.get_tree()).size()], [1, 1])


func test_cover_behind_a_wall(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	body(main, Vector3(0, -0.5, 0), Vector3(60, 1, 60))
	body(main, Vector3(0, 1.5, 0), Vector3(6, 3, 0.5))
	var guard := actor(main, Vector3(8, 0, 2))
	await t.frames(2)
	var eye := Vector3(0, 1.6, 10)
	var search := BcSearch.new(guard).grid(Vector3.ZERO, 12.0, 1.0).on_ground().near(guard.position).room().unseen_from(eye)
	var found := search.best()
	t.ok(found != null, str(search.why))
	t.ok(found.place.z < -0.25 and absf(found.place.y) < 0.01, "behind the wall, on the ground: %s" % found.place)
	# It has to be the nearest of all places that are good, also with the shortcut that best() takes.
	var all := BcSearch.new(guard).grid(Vector3.ZERO, 12.0, 1.0).on_ground().room().unseen_from(eye).run()
	var least := INF
	for one in all:
		least = minf(least, one.place.distance_to(guard.position))
		t.ok(one.place.z < 0.7, "%s is no cover" % one.place)
	t.near(found.place.distance_to(guard.position), least, 0.001)
	t.ok(all.size() > 20 and all.size() < 300, str(all.size()))
	var open := BcSearch.new(guard).grid(Vector3.ZERO, 12.0, 1.0).on_ground().seen_from(eye).room().run()
	t.ok(open.size() > 200, "most places are in sight: %s" % open.size())


func test_why_nothing_was_found(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	body(main, Vector3(0, -0.5, 0), Vector3(10, 1, 10))
	var guard := actor(main, Vector3.ZERO)
	await t.frames(2)
	var search := BcSearch.new(guard).ring(Vector3.ZERO, 3.0, 9.0, 2, 8).on_ground().unseen_from(Vector3(0, 5, 0))
	t.eq(search.best(), null)
	t.eq(search.why, {"places": 16, "on_ground": 8, "unseen_from": 8} as Dictionary[String, int])
	var again: WeakRef = weakref(search)
	search = null
	t.eq(again.get_ref(), null, "a search doesn't stay in memory")


func test_what_is_better(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var guard := actor(main, Vector3.ZERO)
	var search := BcSearch.new(guard).add(Vector3(1, 0, 0)).add(Vector3(5, 0, 0)).add(Vector3(9, 0, 0))
	search.near(Vector3.ZERO, 1.0).far(Vector3.ZERO, 3.0).only(func(place: Vector3) -> bool: return place.x < 8.0, "x")
	var found := search.run()
	t.eq(found.map(func(one: BcSearch.Found) -> float: return one.place.x), [5.0, 1.0])
	t.near(found[0].score, 2.0, 0.001)
	t.eq(search.why.x, 1)
	var asked: Array[int] = [0]
	var many := BcSearch.new(guard).grid(Vector3.ZERO, 10.0, 1.0).near(Vector3(3, 0, 3)).only(func(_place: Vector3) -> bool:
		asked[0] += 1
		return true)
	t.eq(many.best().place, Vector3(3, 0, 3))
	t.eq(asked[0], 1, "looks no further than the first good place")


func test_a_free_seat_that_can_be_reached(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var region := NavigationRegion3D.new()
	region.navigation_mesh = NavigationMesh.new()
	region.navigation_mesh.vertices = PackedVector3Array([Vector3(-10, 0, -10), Vector3(10, 0, -10), Vector3(10, 0, 10), Vector3(-10, 0, 10)])
	region.navigation_mesh.add_polygon(PackedInt32Array([0, 1, 2, 3]))
	main.add_child(region)
	var guard := actor(main, Vector3(8, 0, 0))
	var island := spot(main, Vector3(14, 0, 0))
	var taken := spot(main, Vector3(6, 0, 0))
	var good := spot(main, Vector3(-3, 0, 0))
	taken.claim(actor(main, Vector3(6, 0, 0)))
	# By itself Godot makes the map of ways on other threads, and how many frames that takes depends on the computer.
	var map := main.get_world_3d().navigation_map
	NavigationServer3D.map_set_use_async_iterations(map, false)
	NavigationServer3D.region_set_use_async_iterations(region.get_rid(), false)
	await t.frames(4)
	t.ok(not NavigationServer3D.map_get_path(map, guard.position, good.position, true).is_empty(), "the map is ready")
	var search := BcSearch.new(guard).spots(&"sit").near(guard.position).reachable()
	var found := search.best()
	t.ok(found != null and found.spot == good, str(search.why))
	t.eq(search.why, {"places": 2, "reachable": 1} as Dictionary[String, int])
	t.eq(BcSpot.nearest(&"sit", guard), island, "nearest() doesn't look at the way")
