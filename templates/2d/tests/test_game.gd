extends RefCounted


func test_player_moves_right(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var before: float = main.player.position.x
	await t.frames(30, ["move_right"])
	t.near(main.player.position.x - before, 110.0, 12.0, "half a second at 220 per second")


func test_coin_gives_a_point(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	main.player.position = main.coins.get_child(0).position
	await t.frames(3)
	t.ok(main.score >= 1, "the score goes up when the player touches a coin")
