extends RefCounted

const PLACE := Vector2(240, 135)


func _open(t) -> Node:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(2)
	return main


func _slimes(main: Node) -> Array:
	return main.get_node("Slimes").get_children().filter(func(slime: Node) -> bool: return not slime.is_queued_for_deletion())


# Slimes that come don't get the chance to do anything.
func _clean(main: Node) -> void:
	for slime: Node2D in _slimes(main):
		slime.position = Vector2(20, 20)
		slime.hit(1000, Vector2.ZERO)


func _click(t, main: Node, button: String) -> void:
	var place: Vector2 = main.get_node("Screen/Shop/List/" + button).get_global_rect().get_center()
	await t.step({"mouse": {"x": place.x, "y": place.y, "click": "left"}})
	await t.frames(2)


func _until_the_shop(t, main: Node) -> void:
	for i in 100:
		_clean(main)
		await t.frames(20)
		if main.agent_state().shop:
			return
	t.fail("the shop didn't open after night %d" % main.agent_state().night)


func _next_night(t, main: Node) -> void:
	await _until_the_shop(t, main)
	await _click(t, main, "Close")


# How fast the first slime of this night walks, in pixels per second.
func _speed(t, main: Node) -> float:
	await t.until(func() -> bool: return not _slimes(main).is_empty(), 200)
	var slime: Node2D = _slimes(main)[0]
	var from := slime.position
	await t.frames(30)
	return slime.position.distance_to(from) * 2.0


# Nothing is done until the game is over.
func _lose(t, main: Node) -> void:
	for i in 60:
		for slime: Node2D in _slimes(main).slice(0, 1):
			slime.position = main.get_node("Player").position + Vector2(10, 0)
		await t.frames(20)
		if main.agent_state().over:
			return
	t.fail("the game is never over")


# The fourth slime is a big one. It stands in front of the player, the only one, so near that a second strike hits it too.
func _big(t, main: Node) -> Node2D:
	for i in 40:
		var big := _slimes(main).filter(func(slime: Node) -> bool: return slime.kind.worth == 3)
		if big:
			big[0].position = PLACE + Vector2(18, 0)
			return big[0]
		_clean(main)
		await t.frames(20)
	t.fail("no big slime comes")
	return null


func test_a_new_game_begins_anew(t) -> void:
	var main := await _open(t)
	for game in 3:
		t.near(await _speed(t, main), 40.0, 1.5, "speed in night 1 of game %d" % (game + 1))
		await _next_night(t, main)
		t.near(await _speed(t, main), 45.0, 1.5, "speed in night 2 of game %d" % (game + 1))
		await _lose(t, main)
		await t.frames(2, ["again"])
		t.eq([main.agent_state().hearts, main.agent_state().coins, main.agent_state().over], [3, 0, false])


func test_nights_follow_each_other(t) -> void:
	var main := await _open(t)
	for game in 3:
		for night in [1, 2, 3]:
			t.eq(main.agent_state().night, night, "night in game %d" % (game + 1))
			if night < 3:
				await _next_night(t, main)
		await _lose(t, main)
		await t.frames(2, ["again"])


func test_a_slime_goes_on_after_a_hit(t) -> void:
	for strikes: int in [1, 30, 27]: # Frames in which the button is held: one hit, two, and two.
		var main := await _open(t)
		var slime := await _big(t, main)
		await t.frames(strikes, ["attack"])
		t.eq(slime.health, 2 if strikes == 1 else 1, "health after %d frames of striking" % strikes)
		var before := slime.position
		await t.frames(20)
		t.ok(slime.position.x > before.x, "it is pushed away")
		await t.frames(15)
		before = slime.position
		await t.frames(60)
		t.near(slime.position.x - before.x, -25.0, 2.0, "it walks to the player again after %d frames of striking" % strikes)
		main.free()


func test_a_coin_under_the_feet(t) -> void:
	var main := await _open(t)
	await t.frames(5)
	var slime: Node2D = _slimes(main)[0]
	slime.position = PLACE + Vector2(6, 0)
	await t.frames(1, ["attack"])
	await t.frames(15)
	t.eq(main.agent_state().coins, 0, "coins while it jumps")
	await t.frames(20)
	t.eq(main.agent_state().coins, 1, "coins after it fell under the player")
	await t.frames(30)
	t.eq(main.agent_state().coins, 1, "it counts once")
	# One further away is taken by walking to it.
	await t.until(func() -> bool: return not _slimes(main).is_empty(), 200)
	_slimes(main)[0].position = PLACE + Vector2(36, 0)
	await t.frames(1, ["attack"])
	await t.frames(60)
	t.eq(main.agent_state().coins, 1, "coins with one lying 36 pixels away")
	await t.frames(24, ["move_right"])
	t.eq(main.agent_state().coins, 2, "coins after walking there")


func test_pause(t) -> void:
	var main := await _open(t)
	await t.frames(70)
	var before: Dictionary = main.agent_state()
	var place: Vector2 = _slimes(main)[0].position
	await t.frames(1, ["pause"])
	await t.frames(900)
	var after: Dictionary = main.agent_state()
	t.eq([after.slimes, after.night, after.shop, after.over], [before.slimes, 1, false, false], "slimes, night, shop and over after a pause")
	t.near(after.time_left, before.time_left, 0.1, "time left after a pause")
	t.near(_slimes(main)[0].position, place, 1.5, "place of a slime after a pause")
	await t.frames(1, ["pause"])
	var come := {}
	var frames := 0
	while main.agent_state().time_left > 0.0 and frames < 2000:
		for slime: Node in _slimes(main):
			come[slime.get_instance_id()] = true
		_clean(main)
		await t.frames(1)
		frames += 1
	t.near(frames, 1130, 12, "frames that the night still takes")
	t.eq(come.size(), 10, "slimes in the whole night")


func test_the_shop(t) -> void:
	var main := await _open(t)
	var game: Node = main.get_node("/root/Game")
	await _until_the_shop(t, main)
	var state: Dictionary = main.agent_state()
	game.coins = 5
	main.get_node("Screen/Shop").open()
	await _click(t, main, "Boots")
	await _click(t, main, "Boots")
	await _click(t, main, "Heart")
	state = main.agent_state()
	t.eq([state.coins, state.boots, state.hearts], [0, 1, 3], "coins, boots and hearts with 5 coins")
	game.coins = 100
	main.get_node("Screen/Shop").open()
	for i in 4:
		await _click(t, main, "Boots")
		await _click(t, main, "Sword")
	await _click(t, main, "Heart")
	state = main.agent_state()
	t.eq([state.coins, state.boots, state.sword, state.hearts], [100 - 2 * 5 - 3 * 8, 3, 3, 3], "coins, boots, sword and hearts with 100 coins")
	game.hearts = 2
	main.get_node("Screen/Shop").open()
	await _click(t, main, "Heart")
	await _click(t, main, "Heart")
	t.eq([main.agent_state().hearts, main.agent_state().coins], [3, 63], "hearts and coins after buying one")


# What players complain about, but what is meant so.
func test_the_rules_stay(t) -> void:
	var main := await _open(t)
	await t.frames(5)
	var slime: Node2D = _slimes(main)[0]
	for place: Vector2 in [Vector2(-30, 0), Vector2(0, 30), Vector2(48, 0)]:
		slime.position = PLACE + place
		await t.frames(1, ["attack"])
		t.ok(is_instance_valid(slime) and not slime.is_queued_for_deletion(), "a slime at %s is not hit" % place)
		slime.position = Vector2(20, 20)
		await t.frames(26)
	slime.hit(1000, Vector2.ZERO)
	var big := await _big(t, main)
	for strike in 3:
		t.ok(is_instance_valid(big), "a big slime can take %d hits" % strike)
		big.position = PLACE + Vector2(25, 0)
		await t.frames(1, ["attack"])
		await t.frames(40)
	t.ok(not is_instance_valid(big), "and is dead after 3")
	t.eq(main.agent_state().hearts, 3)
