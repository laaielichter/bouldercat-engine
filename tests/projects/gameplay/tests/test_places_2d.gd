extends RefCounted
# What test_places.gd says of BcSpot and BcSearch, for what is different in 2D.


func body(main: Node, at: Vector2, size: Vector2) -> void:
	var made := StaticBody2D.new()
	var shape := CollisionShape2D.new()
	shape.shape = RectangleShape2D.new()
	(shape.shape as RectangleShape2D).size = size
	made.position = at
	made.add_child(shape)
	main.add_child(made)


func actor(main: Node, at: Vector2) -> CharacterBody2D:
	var made := CharacterBody2D.new()
	var shape := CollisionShape2D.new()
	shape.shape = CircleShape2D.new()
	made.position = at
	made.add_child(shape)
	main.add_child(made)
	return made


func spot(main: Node, at: Vector2) -> BcSpot2D:
	var made := BcSpot2D.new()
	made.kind = &"sit"
	made.position = at
	main.add_child(made)
	return made


func test_one_character_for_each_spot(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var near := spot(main, Vector2(20, 0))
	var further := spot(main, Vector2(50, 0))
	var in_space := BcSpot.new() # A spot for 3D of the same kind doesn't get in the way.
	in_space.kind = &"sit"
	main.add_child(in_space)
	var anna := actor(main, Vector2.ZERO)
	var bob := actor(main, Vector2.ZERO)
	var said: Array[String] = []
	near.claimed.connect(func(_who: Node) -> void: said.append("claimed"))
	near.left.connect(func(_who: Node) -> void: said.append("left"))
	near.rest = 0.5
	t.ok(BcSpot2D.nearest(&"sit", anna) == near and near.claim(anna) and near.user == anna)
	t.ok(not near.claim(bob), "it is taken")
	t.eq([BcSpot2D.nearest(&"sit", bob), BcSpot2D.nearest(&"sit", bob, 40.0)], [further, null])
	anna.queue_free()
	await t.frames(2)
	t.eq([near.user, near.is_free(), said], [null, false, ["claimed", "left"] as Array[String]], "gone, and it rests")
	await t.frames(32)
	t.ok(near.is_free(), "and comes back")
	t.eq([BcSpot2D.all(&"sit", main.get_tree()).size(), BcSpot.all(&"sit", main.get_tree()).size()], [2, 1])


func test_cover_seen_from_above(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	body(main, Vector2(0, 0), Vector2(200, 20))
	var guard := actor(main, Vector2(260, 60))
	await t.frames(2)
	var eye := Vector2(0, 300)
	var search := BcSearch2D.new(guard).grid(Vector2.ZERO, 320.0).near(guard.position).room(12.0).unseen_from(eye)
	var found := search.best()
	t.ok(found != null and found.place.y <= -22.0, "behind the wall: %s" % search.why)
	var all := BcSearch2D.new(guard).grid(Vector2.ZERO, 320.0).room(12.0).unseen_from(eye).run()
	t.near(found.place.distance_to(guard.position), all.map(func(one: BcSearch2D._Found) -> float: return one.place.distance_to(guard.position)).min(), 0.001)
	t.ok(all.size() > 20 and all.size() < 200, str(all.size()))


func test_places_on_the_floors_of_a_game_from_the_side(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	body(main, Vector2(0, 210), Vector2(800, 20)) # The ground, at y = 200.
	body(main, Vector2(0, 110), Vector2(200, 20)) # A floor above it, at y = 100, from x = -100 to 100.
	body(main, Vector2(300, 170), Vector2(20, 60)) # A wall on the ground.
	body(main, Vector2(-300, 160), Vector2(100, 20)) # A low roof, 30 above the ground.
	var guard := actor(main, Vector2(0, 80))
	await t.frames(2)
	var search := BcSearch2D.new(guard)
	for place: Vector2 in [Vector2(50, 60), Vector2(50, 150), Vector2(300, 160), Vector2(-300, 180), Vector2(900, 0), Vector2(200, 150)]:
		search.add(place)
	search.on_ground().room(12.0, 48.0)
	var places := search.run().map(func(one: BcSearch2D._Found) -> Vector2: return one.place.round())
	t.eq(places, [Vector2(50, 100), Vector2(50, 200), Vector2(200, 200)], "each on the floor below it")
	t.eq(search.why, {"places": 6, "on_ground": 2, "room": 1} as Dictionary[String, int], "in the wall, over nothing, and below the low roof")
	search = BcSearch2D.new(guard).add(Vector2(200, 200)).add(Vector2(360, 200))
	search.eye_height = 30.0
	t.eq(search.unseen_from(Vector2(0, 170)).run().map(func(one: BcSearch2D._Found) -> Vector2: return one.place), [Vector2(360, 200)], "behind the wall")


func test_a_free_seat_that_can_be_reached(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var region := NavigationRegion2D.new()
	region.navigation_polygon = NavigationPolygon.new()
	region.navigation_polygon.vertices = PackedVector2Array([Vector2(-200, -200), Vector2(200, -200), Vector2(200, 200), Vector2(-200, 200)])
	region.navigation_polygon.add_polygon(PackedInt32Array([0, 1, 2, 3]))
	main.add_child(region)
	var guard := actor(main, Vector2(180, 0))
	spot(main, Vector2(260, 0)) # Nearer, but not to be reached.
	var good := spot(main, Vector2(-60, 0))
	var map := guard.get_world_2d().navigation_map
	NavigationServer2D.map_set_use_async_iterations(map, false)
	NavigationServer2D.region_set_use_async_iterations(region.get_rid(), false)
	await t.frames(4)
	var search := BcSearch2D.new(guard).spots(&"sit").near(guard.position).reachable()
	var found := search.best()
	t.ok(found != null and found.spot == good, str(search.why))
	t.eq(search.why, {"places": 2, "reachable": 1} as Dictionary[String, int])
