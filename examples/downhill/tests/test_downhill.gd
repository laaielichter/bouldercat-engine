extends RefCounted


func test_waits_for_the_player(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(60)
	t.eq(main.at.x, 0.0, "nothing moves before the first press")
	await t.frames(30, ["dive"])
	t.ok(main.at.x > 50.0, "the boulder rolls after it")


func test_letting_go_jumps(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(60, ["dive"])
	t.ok(main.on_ground, "it rolls while the button is held")
	await t.frames(20)
	t.ok(main.agent_state().height > 60.0, "letting go gives a jump that can be seen")
	await t.frames(4, ["dive"])
	var fall: float = main.speed.y
	await t.frames(1)
	t.ok(main.speed.y > fall, "no second jump in the air")


func test_never_under_the_ground(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var deepest := 0.0
	for i in 400:
		await t.frames(1, ["dive"] if i % 50 < 25 else [])
		deepest = maxf(deepest, main.at.y + main.SIZE - main.hills.y(main.at.x))
	t.ok(deepest < 0.01, "it stays on or above the hills")


func test_playing_well_pays(t) -> void:
	var lazy: int = await _play(t, false)
	var good: int = await _play(t, true)
	t.ok(good > lazy * 2, "rolling heavy only downhill comes further: %d meters against %d" % [good, lazy])
	t.ok(lazy > 0, "the avalanche gives everyone some time")


func test_same_number_same_hills(t) -> void:
	t.eq(Hills.new(4).y(5000.0), Hills.new(4).y(5000.0))
	t.ok(Hills.new(4).y(5000.0) != Hills.new(5).y(5000.0), "another number, other hills")


func test_words_can_be_read(t) -> void:
	await t.scene("res://main.tscn")
	await t.layout()


func _play(t, well: bool) -> int:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(2, ["dive"])
	for i in 3600:
		if main.agent_done():
			break
		var state: Dictionary = main.agent_state()
		await t.frames(2, ["dive"] if well and state.slope_ahead > 0.05 else [])
	return main.agent_state().meters
