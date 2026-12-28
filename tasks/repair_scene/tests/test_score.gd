extends RefCounted


func test_message_at_the_start(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	t.eq(main.get_node("Message").text, "Reach the goal")


func test_player_walks(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var before: float = main.get_node("Player").position.x
	await t.frames(30, ["move_right"])
	t.near(main.get_node("Player").position.x - before, 100.0, 10.0, "half a second at 200 per second")


func test_wall_stops_the_player(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(90, ["move_left"])
	var x: float = main.get_node("Player").position.x
	t.ok(x > 100.0 and x < 190.0, "the player stands at x = %.1f, the wall is at 100" % x)


func test_goal_wins(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(30, ["move_right"])
	t.eq(main.get_node("Message").text, "Reach the goal", "halfway")
	await t.frames(75, ["move_right"])
	t.eq(main.get_node("Message").text, "You win", "at the goal")
