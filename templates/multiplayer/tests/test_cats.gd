extends RefCounted
## The rules of the game, in one game. What several players see is in the .play.json files: `play` made those.


# A round that has begun, with only you and Domino, who stands still.
func two(t, place: Vector3, other: Vector3) -> Game:
	var game: Game = await t.scene("res://main.tscn")
	game.hud.close_menu()
	game.play()
	game.starts_at = 0
	game._next_sink = 1 << 30
	for cat in game.cats:
		cat.wet = true
		cat.position = Vector3(18, 0, cat.number)
		cat.bot = Still.new()
	game.cats[0].begin(place, 0.0)
	game.cats[1].begin(other, 0.0)
	await t.until(func() -> bool: return game.cats[0].is_on_floor(), 30)
	return game


func test_a_pounce_pushes(t) -> void:
	var game: Game = await two(t, Vector3(0, 2.4, 3), Vector3(0, 2.4, 1))
	var you := game.cats[0]
	var other := game.cats[1]
	await t.frames(30, ["move_forward", "pounce"])
	t.ok(other.position.z < -1.0, "Domino is at %s" % other.position)
	t.ok(other.dizzy > 0.0)
	t.ok(you.position.z > other.position.z + 1.0, "you stay behind it")
	t.ok(game.agent_reward() > 0.0)


func test_a_jump_reaches_the_next_tile(t) -> void:
	var game: Game = await two(t, Vector3(0, 2.4, 0), Vector3(8, 2.4, 0))
	var you := game.cats[0]
	var gap := game.island.tile_at(Vector3(2.6, 0, 0))
	game.island.sinks[gap] = 0
	await t.frames(12, ["move_right"])
	await t.frames(12, ["move_right", "jump"])
	await t.until(func() -> bool: return you.is_on_floor(), 60, ["move_right"])
	t.ok(you.position.x > 3.6 and not you.wet, "landed at %s" % you.position)


func test_a_tile_sinks_in_the_tick_that_was_told(t) -> void:
	var game: Game = await two(t, Vector3(0, 2.4, 0), Vector3(8, 2.4, 0))
	var you := game.cats[0]
	var tile := game.island.tile_at(you.position)
	game.island.sinks[tile] = BcNet.it.tick + 20
	await t.frames(18)
	t.ok(you.is_on_floor())
	await t.until(func() -> bool: return you.wet, 60)
	t.ok(game.agent_reward() < 0.0)
	await t.until(func() -> bool: return game.winner >= 0, 2)
	t.eq(game.agent_state().winner, "Domino")


func test_every_place_is_on_its_tile(t) -> void:
	var game: Game = await t.scene("res://main.tscn")
	for tile in game.island.places.size():
		for side in 6:
			t.eq(game.island.tile_at(game.island.places[tile] + Shapes.corner(side) * Island.SIZE * 0.95), tile)
	t.eq(game.island.tile_at(Vector3(0, 0, 14)), -1)


func test_bots_play_a_round_to_the_end(t) -> void:
	var game: Game = await t.scene("res://main.tscn")
	await t.until(func() -> bool: return game.winner >= 0, 90 * 60)
	var fallen := game.cats.filter(func(cat: Cat) -> bool: return cat.wet).size()
	t.ok(fallen >= 7)
	t.eq(game.wins[game.winner], 1)
	t.ok(game.island.sinks.count(Island.NEVER) < 60, "it took a while")
	await t.until(func() -> bool: return game.round_number == 2, 6 * 60)
	await t.frames(100)
	t.eq(game.agent_state().dry, 8, "all are in again")
	t.eq(game.agent_state().tiles, 91)


func test_the_menu(t) -> void:
	var game: Game = await t.scene("res://main.tscn")
	await t.frames(5)
	await t.layout()
	t.eq(game.my_cat(), null)
	await t.frames(2, ["ui_accept"])
	t.ok(not game.hud.is_menu())
	t.eq(game.my_cat(), game.cats[0])
	await t.frames(2, ["menu"])
	t.ok(game.hud.is_menu())


class Still:
	extends Bot

	func think(_cat: Cat, _delta: float) -> Dictionary:
		return {"way": Vector2.ZERO, "jump": false, "pounce": false}
