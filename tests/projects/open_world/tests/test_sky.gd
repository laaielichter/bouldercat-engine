extends RefCounted


func sky(t, change := Callable()) -> BcSky:
	var main: Node3D = await t.scene("res://main.tscn")
	var made := BcSky.new()
	if change.is_valid():
		change.call(made)
	main.add_child(made)
	await t.frames(1)
	return made


func test_the_sun_goes_from_east_to_west(t) -> void:
	var air: BcSky = await sky(t)
	air.hour = 7.0
	t.ok(air.to_sun().x > 0.8, "in the morning in the east")
	air.hour = 12.0
	var summer := air.to_sun()
	t.ok(summer.z > 0.1 and absf(summer.x) < 0.001, "at noon in the south")
	air.season = -23.0
	t.ok(air.to_sun().y < summer.y, "lower in winter")
	air.hour = 17.0
	t.ok(air.to_sun().x < -0.8, "in the evening in the west")
	air.hour = 24.0
	t.eq(air.hour, 0.0)
	t.ok(air.to_sun().y < -0.5, "below the ground at midnight")


func test_there_is_one_shadow_by_day_and_by_night(t) -> void:
	var air: BcSky = await sky(t)
	for moment: Array in [[12.0, true, false], [0.0, false, true]]:
		air.hour = moment[0]
		await t.frames(1)
		t.eq([air.sun.visible and air.sun.shadow_enabled, air.moon.visible and air.moon.shadow_enabled], [moment[1], moment[2]], str(moment[0]))
	t.ok(-air.moon.global_basis.z.y < 0.0, "the light of the moon goes down")


func test_a_day_passes(t) -> void:
	var air: BcSky = await sky(t, func(made: BcSky) -> void:
		made.hour = 23.5
		made.day_minutes = 0.4) # An hour each second.
	await t.frames(60)
	t.near(air.hour, 0.5, 0.05)


func test_weather_changes_gradually(t) -> void:
	var air: BcSky = await sky(t, func(made: BcSky) -> void: made.weather = "clear")
	t.eq(air.now("rain"), 0.0)
	air.change_weather("storm", 2.0)
	await t.frames(60)
	t.near(air.now("rain"), 0.5, 0.05, "halfway")
	air.change_weather("clear", 1.0) # Another change halfway doesn't jump.
	t.near(air.now("rain"), 0.5, 0.05)
	await t.frames(61)
	t.eq(air.now("rain"), 0.0)
	air.change_weather("fog", 0.0)
	t.eq(air.now("fog"), 1.0)


func test_ground_gets_wet_and_white_and_as_it_was(t) -> void:
	var ground := StandardMaterial3D.new()
	ground.albedo_color = Color(0.5, 0.4, 0.3)
	var other := ShaderMaterial.new()
	var air: BcSky = await sky(t, func(made: BcSky) -> void:
		made.weather = "storm"
		made.outside = [ground, other])
	await t.frames(120)
	t.ok(air.wet > 0.04, str(air.wet))
	t.ok(ground.roughness < 1.0 and ground.albedo_color.r < 0.5, "dark and shiny")
	t.ok(ground.next_pass == null, "no snow")
	air.weather = "snow"
	await t.frames(60)
	t.ok(air.white > 0.0 and ground.next_pass != null and other.next_pass == ground.next_pass, "a layer of snow")
	air.weather = "clear"
	air.wet = 0.001
	air.white = 0.001
	await t.frames(30)
	t.eq([air.wet, air.white], [0.0, 0.0])
	t.ok(ground.next_pass == null and other.next_pass == null, "the snow is gone")
	t.eq([ground.roughness, ground.albedo_color], [1.0, Color(0.5, 0.4, 0.3)])


func test_a_storm_goes_on_after_loading(t) -> void:
	var strokes := []
	var air: BcSky = await sky(t, func(made: BcSky) -> void:
		made.weather = "storm"
		made.day_minutes = 10.0)
	await t.frames(100)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(air.save_state()))
	air.lightning.connect(func(meters: float) -> void: strokes.append([Engine.get_process_frames(), meters]))
	var start := Engine.get_process_frames()
	await t.frames(1500)
	var first := strokes.map(func(stroke: Array) -> Array: return [stroke[0] - start, snappedf(stroke[1], 0.1)])
	t.ok(first.size() >= 1, "it thunders")
	t.ok(first.all(func(stroke: Array) -> bool: return stroke[1] > 300.0 and stroke[1] < 4000.0), str(first))
	var after := [snappedf(air.hour, 0.001), snappedf(air.wet, 0.001)]
	strokes.clear()
	air.load_state(saved)
	start = Engine.get_process_frames()
	await t.frames(1500)
	t.eq(strokes.map(func(stroke: Array) -> Array: return [stroke[0] - start, snappedf(stroke[1], 0.1)]), first, "the same strokes")
	t.eq([snappedf(air.hour, 0.001), snappedf(air.wet, 0.001)], after)
