extends RefCounted


func crowd(t, change: Callable) -> BcCrowd:
	var main: Node3D = await t.scene("res://main.tscn")
	var made := BcCrowd.new()
	made.count = 600
	made.area = Rect2(-30, -30, 60, 60)
	change.call(made)
	main.add_child(made)
	await t.frames(2)
	return made


func places(made: BcCrowd) -> PackedVector3Array:
	var found := PackedVector3Array()
	for i in made.count:
		found.append(made.place_of(i))
	return found


func test_they_walk_to_their_goals_around_walls(t) -> void:
	# A wall along x = 0 with one gate. Everybody begins on the left and has to get to the right.
	var wall := func(place: Vector3) -> bool: return absf(place.x) < 1.0 and absf(place.z - 20.0) > 4.0
	var made := await crowd(t, func(made: BcCrowd) -> void:
		made.count = 100
		made.goals = [Vector3(20, 0, -20)]
		made.blocked = func(place: Vector3) -> bool: return place.x > -1.0 or wall.call(place))
	made.blocked = wall
	made.find_ways()
	var through_wall := 0
	for second in 90:
		await t.frames(60)
		for place in places(made):
			through_wall += int(wall.call(place))
	t.eq(through_wall, 0, "nobody walks through the wall")
	var there := made.near(Vector3(20, 0, -20), 12.0).size()
	t.ok(there > 95, "%d of 100 came around it" % there)


func test_they_keep_apart_and_go_the_same_way_each_time(t) -> void:
	var goals: PackedVector3Array = [Vector3(-25, 0, 0), Vector3(25, 0, 0), Vector3(0, 0, 25)]
	var one := await crowd(t, func(made: BcCrowd) -> void: made.goals = goals)
	var other := await crowd(t, func(made: BcCrowd) -> void: made.goals = goals)
	var before := places(one)
	await t.frames(600)
	var after := places(one)
	var walked := 0.0
	var close := 0
	for i in after.size():
		walked += before[i].distance_to(after[i]) / after.size()
		for j in i:
			close += int(after[i].distance_to(after[j]) < 0.35)
	t.ok(walked > 4.0, "they walk: %.1f m" % walked)
	t.ok(close < 12, "%d of 600 stand in each other" % close) # 0.7 m is their width.
	await t.frames(one._frame - other._frame) # It began a little later.
	t.ok(places(other) == after, "the same, whatever the threads do")


func test_the_picture_never_jumps(t) -> void:
	var made := await crowd(t, func(made: BcCrowd) -> void: made.goals = [Vector3(-25, 0, 0), Vector3(25, 0, 0)])
	var last := places(made)
	var most := 0.0
	for frame in 120:
		await t.frames(1)
		# What the shader does with what it got.
		for group in made._groups:
			var age: float = made._clock - group.shown_time
			for i in range(0, group.places.size(), 7):
				var there: Vector3 = group.node.multimesh.get_instance_transform(i).origin if DisplayServer.get_name() != "headless" else Vector3(group.buffer[i * 20 + 3], 0, group.buffer[i * 20 + 11])
				if group.time != group.shown_time:
					continue
				there += Vector3(group.buffer[i * 20 + 16], 0, group.buffer[i * 20 + 18]) * age
				most = maxf(most, there.distance_to(last[group.first + i]))
				last[group.first + i] = there
	t.ok(most > 0.01 and most < 0.13, "at most %.3f m in a frame" % most) # Aside at most a little faster than walking.


func test_taking_scaring_and_the_ground(t) -> void:
	var ground := BcTerrain.new()
	ground.shape = func(x: float, z: float) -> float: return x * 0.1 + z * 0.2
	var made := await crowd(t, func(made: BcCrowd) -> void:
		made.add_child(ground)
		made.terrain = ground)
	t.eq(made.alive(), 600)
	var here := made.place_of(300)
	t.near(here.y, here.x * 0.1 + here.z * 0.2, 0.001)
	t.ok(made.near(here, 0.1).has(300), "near")
	var where := made.take(300)
	t.ok(where.origin.distance_to(here) < 0.01, "where it stood")
	t.eq([made.alive(), made.near(here, 0.01).has(300)], [599, false])
	await t.frames(20)
	t.eq(made.alive(), 599)
	made.put_back(300, Transform3D(Basis.IDENTITY, Vector3(100, 0, 100)))
	t.ok(made.place_of(300).distance_to(Vector3(100, 30, 100)) < 0.01, "elsewhere")
	var before := made.near(Vector3.ZERO, 8.0).size()
	made.scare(Vector3.ZERO, 15.0, 4.0)
	await t.frames(300)
	t.ok(before > 10 and made.near(Vector3.ZERO, 8.0).size() < before / 4.0, "they ran")
