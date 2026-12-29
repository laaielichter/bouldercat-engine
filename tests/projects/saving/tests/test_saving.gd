extends RefCounted


func before_each() -> void:
	for slot in BcSave.slots():
		BcSave.remove(slot.slot)
	BcSave.version = 1
	BcSave.upgrade = Callable()


## Loads a slot and gives the new scene.
func load_game(t, slot := "a") -> Node:
	var error := BcSave.load_game(slot)
	t.eq(error, OK)
	if error == OK:
		await t.tree.scene_changed
	return t.tree.current_scene


func enemies(main: Node) -> Array:
	return main.get_children().filter(func(node: Node) -> bool: return node.scene_file_path == "res://enemy.tscn" and node.name != &"Boss")


func broken(slot: String, text: String) -> void:
	var file := FileAccess.open(BcSave.FOLDER + "/" + slot + ".json", FileAccess.WRITE)
	file.store_string(text)
	file.close()


func test_everything_is_as_it_was(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var player: Node = main.get_node("Player")
	player.position = Vector2(12.3, 4)
	player.velocity = Vector2(0.1, -3)
	player.health = 41.7
	player.bag = {&"apple": 3} as Dictionary[StringName, int]
	player.way = [Vector2(1, 2)] as Array[Vector2]
	main.get_node("Coins/Coin1").free()
	var three := enemies(main)
	three[0].free()
	three[1].health = 4
	var fourth: Node = main.make_enemy(Vector2(900, 900))
	fourth.target = three[2]
	fourth.get_node("Shield").free()
	main.crates.get_child(1).position.x = 77.0
	main.crates.get_child(0).free()
	var game: Node = t.tree.root.get_node("Game")
	game.score = 7
	t.eq(BcSave.save_game("a", {"place": "Mill", "level": 3}), OK)
	t.tree.paused = true
	game.score = 0
	player.health = 0.0
	fourth.free()

	main = await load_game(t)
	t.eq(t.tree.paused, false)
	t.eq(game.score, 7)
	player = main.get_node("Player")
	t.eq([player.position, player.velocity, player.health], [Vector2(12.3, 4), Vector2(0.1, -3), 41.7])
	t.eq([player.bag, player.way], [{&"apple": 3}, [Vector2(1, 2)]])
	t.ok(player.bag.is_typed() and player.way.is_typed(), "they keep their type")
	t.eq(main.get_node("Coins").get_child_count(), 1)
	three = enemies(main)
	t.eq(three.map(func(enemy: Node) -> Array: return [enemy.position, enemy.health]), [[Vector2(100, 50), 4], [Vector2(200, 50), 10], [Vector2(900, 900), 10]])
	t.eq(three[2].target, three[1])
	t.eq(three.map(func(enemy: Node) -> int: return enemy.get_child_count()), [1, 1, 0])
	t.eq(main.crates.get_children().map(func(crate: Node) -> float: return crate.position.x), [77.0])
	t.eq(main.get_node("Boss").position, Vector2(700, 0))
	t.eq(BcSave.slots().map(func(slot: Dictionary) -> Array: return [slot.slot, slot.about]), [["a", {"place": "Mill", "level": 3}]])

	# And once more, from what was loaded.
	BcSave.save_game("b")
	main = await load_game(t, "b")
	t.eq(enemies(main).size(), 3)
	t.eq(main.get_node("Player").health, 41.7)


func test_levels_that_were_put_in(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var level: Node = load("res://level.tscn").instantiate()
	main.add_child(level)
	level.get_node("Guard").free()
	level.get_node("Coin").free()
	BcSave.save_game("a")
	main = await load_game(t)
	t.ok(main.has_node("Level"))
	t.eq(main.get_node("Level").get_child_count(), 0)


func test_a_broken_file_does_no_harm(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	t.eq(BcSave.load_game("a"), ERR_FILE_NOT_FOUND)
	main.get_node("Player").health = 1.0
	BcSave.save_game("a")
	main.get_node("Player").health = 2.0
	BcSave.save_game("a")
	var good := FileAccess.get_file_as_string(BcSave.FOLDER + "/a.json")
	for text: String in ["", "{", good.left(good.length() / 2), "[1]", "{}", "{\"bouldercat_save\": 1}", good.replace("\"nodes\": {", "\"nodes\": 5, \"x\": {")]:
		broken("a", text)
		main = await load_game(t)
		t.eq(main.get_node("Player").health, 1.0) # The one before it.
	BcSave.save_game("a") # Doesn't put the broken one in the place of the good one.
	broken("a", "nothing")
	main = await load_game(t)
	t.eq(main.get_node("Player").health, 1.0)
	broken("b", "nothing")
	t.eq(BcSave.load_game("b"), ERR_FILE_CORRUPT)
	t.eq(BcSave.slots().size(), 1)


func test_a_file_of_somebody_else_makes_only_what_is_in_the_game(t) -> void:
	await t.scene("res://main.tscn")
	BcSave.save_game("a")
	var good := FileAccess.get_file_as_string(BcSave.FOLDER + "/a.json")
	var script := "extends Node2D\nfunc _init():\n\tEngine.set_meta(&\"harm\", true)\nfunc save_state():\n\treturn {}\n"
	broken("evil", script)
	DirAccess.rename_absolute(BcSave.FOLDER + "/evil.json", BcSave.FOLDER + "/evil.gd")
	for file: String in ["user://saves/evil.gd", "res://../evil.gd", "res://main.tscn::1", "res://level.gd", "res://game.gd", ""]:
		var made := "\"made\": {\"Evil\": %s, " % JSON.stringify(file)
		broken("a", good.replace("\"made\": {", made))
		var main := await load_game(t)
		t.eq(main.has_node("Evil"), file == "res://game.gd", file) # That one is of the game, and has save_state().
	t.ok(not Engine.has_meta(&"harm"))
	for scene: String in ["user://saves/evil.tscn", "res://gone.tscn", "res://game.gd"]:
		broken("a", good.replace("\"scene\": \"res://main.tscn\"", "\"scene\": %s" % JSON.stringify(scene)))
		t.eq(BcSave.load_game("a"), ERR_FILE_MISSING_DEPENDENCIES, scene)
	# Another kind of value than the game has: it stays as it is.
	broken("a", good.replace("\"health\": \"f:100.0\"", "\"health\": \"s:many\"").replace("\"health\":\"f:100.0\"", "\"health\":\"s:many\""))
	t.eq((await load_game(t)).get_node("Player").health, 100.0)
	DirAccess.remove_absolute(BcSave.FOLDER + "/evil.gd")


func test_files_of_an_older_and_a_newer_version(t) -> void:
	await t.scene("res://main.tscn")
	BcSave.save_game("a")
	BcSave.version = 3
	BcSave.upgrade = func(nodes: Dictionary, from: int) -> void:
		nodes["Player"].health = 5.0 + from
	t.eq((await load_game(t)).get_node("Player").health, 6.0)
	BcSave.save_game("a")
	BcSave.version = 2
	t.eq(BcSave.load_game("a"), ERR_FILE_UNRECOGNIZED)


func test_all_building_blocks(t) -> void:
	var world: Node = await t.scene("res://world.tscn")
	await t.frames(5)
	var scatter: BcScatter = world.get_node("Scatter")
	var tree := scatter.take(Vector3(20, 0, 20), 30.0)
	var caves: BcCaves = world.get_node("Caves")
	var ground: float = world.terrain.height_at(0.0, 0.0)
	var hole := Vector3(0, ground - 3.0, 0)
	caves.dig(hole, 2.5)
	var flow: BcFlow = world.get_node("Flow")
	flow.pour(Vector3(56, 0, 56), 30.0)
	var wall: BcBreakable = world.get_node("Wall")
	wall.hit(wall.global_position + Vector3(0, 2, 0), 0.8)
	var knight: Node3D = world.get_node("Knight")
	var abilities: BcAbilities = knight.get_node("Abilities")
	var poison := BcEffect.new()
	poison.duration = 10.0
	poison.period = 1.0
	poison.add = {&"health": -5.0}
	poison.tags = [&"state.poisoned"]
	abilities.apply(poison)
	abilities.change(&"health", -10.0)
	var seat: BcSpot = world.get_node("Seat")
	seat.claim(knight)
	var cells: BcWorld = world.get_node("Cells")
	cells.cell_node(Vector2i.ZERO).get_node("Scene/Chest").is_open = true
	cells.cell_node(Vector2i.ZERO).get_node("Scene/Barrel").free()
	cells.own_children().filter(func(node: Node) -> bool: return node.name == &"Far")[0].is_open = true
	await t.frames(30)
	var crowd: BcCrowd = world.get_node("Crowd")
	crowd.take(7)
	var strike: Node = knight.get_node("Mind/Strike")

	var seen := func(of: Node) -> Dictionary:
		var own: BcWorld = of.get_node("Cells")
		var places := []
		for i in 300:
			places.append(of.get_node("Crowd").place_of(i).snappedf(0.01))
		return {
			"trees": of.get_node("Scatter").nearest(tree.transform.origin, 0.1),
			"hole": of.get_node("Caves").is_solid(hole),
			"depths": of.get_node("Flow").volume() > 25.0,
			"waves": of.get_node("Water").time,
			"wall": of.get_node("Wall").left(),
			"values": of.get_node("Knight/Abilities").describe(),
			"seat": of.get_node("Seat").user == of.get_node("Knight"),
			"mind": [of.get_node("Knight/Mind").current(), of.get_node("Knight/Mind/Strike").left],
			"crowd": of.get_node("Crowd").alive(),
			"places": places,
			"cell": [own.cell_node(Vector2i.ZERO).get_node("Scene/Chest").is_open, own.cell_node(Vector2i.ZERO).has_node("Scene/Barrel")],
			"far": own.own_children().filter(func(node: Node) -> bool: return node.name == &"Far")[0].is_open,
		}
	t.eq(BcSave.save_game("a"), OK)
	var before: Dictionary = seen.call(world)
	t.eq([before.trees, before.hole, before.depths, before.seat, before.crowd, before.cell, before.far], [{}, false, true, true, 299, [true, false], true])
	t.ok(before.values.values.health < 95.0 and before.mind[1] < 0.6, str(before))
	world = await load_game(t)
	# One frame, so that every block has made itself again.
	await t.tree.physics_frame
	await t.tree.process_frame
	var after: Dictionary = seen.call(world)
	var tick := 1.0 / 60.0
	t.near(after.waves, before.waves, tick * 2.1)
	t.near(after.mind[1], before.mind[1], tick * 2.1)
	var furthest := 0.0
	for i in 300:
		furthest = maxf(furthest, before.places[i].distance_to(after.places[i]))
	t.ok(furthest < 0.2, "a figure is %.2f m away" % furthest)
	for what: String in ["waves", "mind", "places"]:
		before.erase(what)
		after.erase(what)
	t.eq(after, before)
	t.eq(world.get_node("Knight/Mind/Strike").begun, 0) # It went on, and didn't begin again.
	# The poison goes on, and the same one given again is one, not two.
	abilities = world.get_node("Knight/Abilities")
	var health := abilities.value(&"health")
	abilities.apply(poison)
	await t.frames(61)
	t.eq(abilities.value(&"health"), health - 5.0)


func test_a_cell_stays_as_it_was_left(t) -> void:
	var world: Node = await t.scene("res://world.tscn")
	await t.frames(2)
	var cells: BcWorld = world.get_node("Cells")
	var knight: Node3D = world.get_node("Knight")
	var here := knight.position
	cells.cell_node(Vector2i.ZERO).get_node("Scene/Chest").is_open = true
	cells.cell_node(Vector2i.ZERO).get_node("Scene/Barrel").free()
	knight.position.x = 500.0
	await t.frames(3)
	t.eq(cells.cell_node(Vector2i.ZERO), null)
	BcSave.save_game("a")
	for loaded: bool in [false, true]:
		if loaded:
			world = await load_game(t)
			cells = world.get_node("Cells")
			knight = world.get_node("Knight")
		knight.position = here
		await t.frames(3)
		t.eq(cells.cell_node(Vector2i.ZERO).get_node("Scene/Chest").is_open, true)
		t.ok(not cells.cell_node(Vector2i.ZERO).has_node("Scene/Barrel"))


## What a developer does wrong is an error. The rest is saved.
func test_what_cannot_be_saved(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var wrong := GDScript.new()
	wrong.source_code = "extends Node2D\nvar health := 3\nvar target: Node = self\nfunc save_state(): return {\"health\": health, \"target\": target, \"colour\": 1}\n"
	wrong.reload()
	main.get_node("Coins").set_script(wrong)
	t.eq(BcSave.save_game("a"), OK)
	t.eq((BcSave.states_of(main.get_node("Player")).nodes["."] as Dictionary).size(), 6)
	t.ok(FileAccess.get_file_as_string("user://saves/a.json").contains("\"health\":\"i:3\""))
