extends RefCounted
# How the weather goes over into another is the same as in BcSky: see test_sky.gd.


func body(main: Node, at: Vector2, size: Vector2, made: CollisionObject2D = StaticBody2D.new()) -> CollisionObject2D:
	var shape := CollisionShape2D.new()
	shape.shape = RectangleShape2D.new()
	(shape.shape as RectangleShape2D).size = size
	made.position = at
	made.add_child(shape)
	main.add_child(made)
	return made


func open(t, change := Callable()) -> BcSky2D:
	var main: Node = await t.scene("res://main.tscn")
	var camera := Camera2D.new()
	camera.name = "Eye"
	main.add_child(camera)
	camera.make_current()
	body(main, Vector2(0, 210), Vector2(8000, 20)) # The ground, at y = 200.
	body(main, Vector2(0, -110), Vector2(200, 20)) # A roof from x = -100 to 100, at y = -120.
	var sky := BcSky2D.new()
	sky.weather = "rain"
	if change.is_valid():
		change.call(sky)
	main.add_child(sky)
	await t.frames(3)
	return sky


# How far down the rain comes at x, as the picture shows it. The columns lie aslant in the wind.
func reaches(sky: BcSky2D, x: float, y: float) -> float:
	return sky._hits.get_pixel(posmod(sky._column_of(Vector2(x, y)), BcSky2D._COLUMNS), 0).r


func test_rain_stays_out_from_under_a_roof(t) -> void:
	var sky := await open(t)
	t.ok(sky._slope > 0.1, "aslant in the wind")
	t.near(reaches(sky, -300, 100), 200.0, 0.1, "on the ground")
	t.near(reaches(sky, 0, 100), -120.0, 0.1, "not below the roof")
	t.eq([-300, -90, 0, 105, 300].map(func(x: int) -> bool: return sky.is_dry(Vector2(x, 190))), [false, false, true, true, false], "the wind blows it in from the left")
	t.eq([sky.is_dry(Vector2(0, -130)), sky.is_dry(Vector2(0, -100))], [false, true])
	# Somebody who walks around is no roof, and one that is built is seen within a moment.
	var main := sky.get_parent()
	body(main, Vector2(-300, 100), Vector2(20, 40), CharacterBody2D.new())
	body(main, Vector2(-250, -50), Vector2(20, 10), RigidBody2D.new())
	body(main, Vector2(300, 0), Vector2(60, 10))
	await t.frames(20)
	t.near(reaches(sky, -300, 100), 200.0, 0.1)
	t.near(reaches(sky, -255, 0), 200.0, 0.1)
	t.near(reaches(sky, 305, 50), -5.0, 0.1)
	# Also when the camera goes on, at any speed.
	for i in 40:
		(main.get_node("Eye") as Camera2D).position.x = i * 47.0
		await t.frames(1)
		var x := i * 47.0 + 500.0
		if absf(reaches(sky, x, 100) - 200.0) > 0.1:
			t.fail("at x = %s it comes down to %s" % [x, reaches(sky, x, 100)])
			return


func test_deep_below_a_hill_it_is_dry(t) -> void:
	var sky := await open(t, func(new: BcSky2D) -> void: new.surface = func(_x: float) -> float: return 200.0)
	t.ok(not sky.is_dry(Vector2(300, 190)))
	(sky.get_parent().get_node("Eye") as Camera2D).position.y = 5000.0
	await t.frames(3)
	t.ok(reaches(sky, 300, 5000) < -1e8 and sky.is_dry(Vector2(300, 5000)), "in a cave of which the roof isn't loaded")


func test_seen_from_above(t) -> void:
	var sky := await open(t, func(new: BcSky2D) -> void:
		new.from_above = true
		new.wind_direction = 90.0
		new.dry = [Rect2(100, 100, 200, 100)] as Array[Rect2])
	t.eq([sky.is_dry(Vector2(150, 150)), sky.is_dry(Vector2(0, 0)), sky._sky], [true, false, null], "only in the house")
	t.near(sky.wind().y, 7.0, 0.001, "down the screen")


func test_the_light_goes_along_with_the_day(t) -> void:
	var sky := await open(t, func(new: BcSky2D) -> void: new.weather = "clear")
	var light := func(hour: float, weather: String) -> Color:
		sky.hour = hour
		sky.weather = weather
		await t.frames(1)
		return sky._light.color
	var noon: Color = await light.call(12.0, "clear")
	var evening: Color = await light.call(18.3, "clear")
	var night: Color = await light.call(0.0, "clear")
	var storm: Color = await light.call(12.0, "storm")
	t.ok(noon.is_equal_approx(Color.WHITE), "by day the game has its own colors: %s" % noon)
	t.ok(evening.r > evening.b * 1.2, "warm in the evening: %s" % evening)
	t.ok(night.b > night.r and night.get_luminance() < 0.4 and night.get_luminance() > 0.1, "blue and dark at night, but not black: %s" % night)
	t.ok(storm.get_luminance() < 0.8, "paler below dark clouds: %s" % storm)
	t.ok(not sky._falls[0].visible or sky.now("rain") > 0.0)
	await light.call(12.0, "clear")
	t.eq(sky._falls.map(func(falls: Polygon2D) -> bool: return falls.visible), [false, false], "nothing is drawn in clear weather")


func test_a_storm_goes_on_after_loading(t) -> void:
	var sky := await open(t, func(new: BcSky2D) -> void:
		new.weather = "storm"
		new.day_minutes = 10.0)
	await t.frames(60)
	sky.change_weather("snow", 5.0)
	await t.frames(60)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(sky.save_state()))
	var after := func() -> Array: return [snappedf(sky.hour, 0.001), snappedf(sky.wet, 0.0001), snappedf(sky.white, 0.0001), snappedf(sky.now("snow"), 0.001), sky._blown.round()]
	await t.frames(300)
	var first: Array = after.call()
	t.ok(first[2] > 0.0 and first[3] > 0.7, "it snows: %s" % [first])
	sky.load_state(saved)
	await t.frames(300)
	t.eq(after.call(), first)
