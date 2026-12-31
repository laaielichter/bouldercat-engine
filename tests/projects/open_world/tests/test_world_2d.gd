extends RefCounted


class Coin:
	extends Node2D


func picture(size: int, color: Color) -> Texture2D:
	var image := Image.create_empty(size, size, false, Image.FORMAT_RGBA8)
	image.fill(color)
	return ImageTexture.create_from_image(image)


# Hills of dirt with a floor of rock, and caves.
func hills(place: Vector2i) -> int:
	var top := roundi(sin(place.x * 0.07) * 6.0)
	if place.y < top or absf(sin(place.x * 0.31) * cos(place.y * 0.27)) > 0.8:
		return -1
	return 0 if place.y < top + 5 else 1


func open(t, change := Callable()) -> BcWorld2D:
	var main: Node = await t.scene("res://main.tscn")
	var camera := Camera2D.new()
	camera.name = "Eye"
	main.add_child(camera)
	camera.make_current()
	var world := BcWorld2D.new()
	var pictures: Array[Texture2D] = [picture(16, Color.SADDLE_BROWN), picture(64, Color.GRAY)]
	world.tile_set = BcWorld2D.tiles_from(pictures)
	world.rule = hills
	world.cell_tiles = 32
	if change.is_valid():
		change.call(world)
	main.add_child(world)
	await t.frames(3)
	return world


# How many tiles that can be seen are not there, or not the right ones.
func holes(world: BcWorld2D) -> int:
	var wrong := 0
	var seen: Rect2 = world.get_global_transform_with_canvas().affine_inverse() * world.get_viewport().get_visible_rect()
	var first := world.tile_place(seen.position)
	var last := world.tile_place(seen.end)
	for y in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var cell := world.cell_at(world.middle_of(Vector2i(x, y)))
			var node := world.cell_node(cell)
			if not node or (node.get_node("Tiles") as TileMapLayer).get_cell_source_id(Vector2i(x, y) - cell * world.cell_tiles) != world.tile_at(Vector2i(x, y)):
				wrong += 1
	return wrong


func eye(world: BcWorld2D) -> Camera2D:
	return world.get_parent().get_node("Eye")


func test_no_hole_is_ever_seen(t) -> void:
	var world := await open(t)
	world._always_wait = false # As in a real game: what is far away comes when it is ready.
	t.eq(holes(world), 0, "at the start")
	var most := 0
	for speed: Vector2 in [Vector2(40, 7), Vector2(-300, 90), Vector2(2500, -1700)]: # The last one is 180,000 points per second.
		for i in 40:
			eye(world).position += speed
			await t.frames(1)
			var wrong := holes(world)
			if wrong:
				t.fail("%d holes at a speed of %s" % [wrong, speed])
				return
			most = maxi(most, world.loaded_cells().size())
	t.ok(most < 90, "only what is near is there, not %d cells" % most)
	eye(world).position = Vector2(-400000, 3000)
	eye(world).zoom = Vector2(0.4, 0.4)
	await t.frames(2)
	t.eq(holes(world), 0, "after a jump, and further away")
	await t.frames(2)
	t.eq(world.get_child_count(), world.loaded_cells().size(), "nothing old is left")


func test_the_same_seed_gives_the_same_world(t) -> void:
	var found := []
	for seed_now: int in [5, 5, 6]:
		var coins := []
		var world: BcWorld2D = await open(t, func(new: BcWorld2D) -> void:
			new.world_seed = seed_now
			var noise := FastNoiseLite.new()
			noise.seed = seed_now
			new.rule = func(place: Vector2i) -> int: return 0 if noise.get_noise_2d(place.x, place.y) > 0.0 else -1
			new.fill = func(cell: Vector2i, _things: Node2D, random: RandomNumberGenerator) -> void: coins.append([cell, random.randi()]))
		coins.sort()
		found.append([coins, (world.cell_node(Vector2i.ZERO).get_node("Tiles") as TileMapLayer).tile_map_data])
	t.eq(found[0], found[1])
	t.ok(found[0][0] != found[2][0] and found[0][1] != found[2][1], "another seed is another world")
	t.ok(found[0][0].size() > 5, "there are cells")


func test_bodies_stand_on_it(t) -> void:
	var world := await open(t, func(new: BcWorld2D) -> void: new.rule = func(place: Vector2i) -> int: return 1 if place.y >= 2 else -1)
	var ball := CharacterBody2D.new()
	var shape := CollisionShape2D.new()
	shape.shape = CircleShape2D.new()
	(shape.shape as CircleShape2D).radius = 6.0
	ball.add_child(shape)
	world.get_parent().add_child(ball)
	# Far away from the screen, where the world comes only because of the ball. It is there in the first step already.
	ball.position = Vector2(90000, 25.5)
	world.follow = [ball]
	for i in 30:
		ball.velocity = Vector2(1500, 200)
		await t.tree.physics_frame
		ball.move_and_slide()
	t.ok(ball.is_on_floor() and absf(ball.position.y - 26.0) < 0.2, "it stands on the ground at %s" % ball.position)
	t.ok(ball.position.x > 90600, "and nothing stops it at the edges of cells and tiles: %s" % ball.position)
	t.eq([world.is_solid(Vector2i(5, 1)), world.is_solid(Vector2i(5, 2))], [false, true])


func test_tiles_from_pictures(t) -> void:
	var pictures: Array[Texture2D] = [picture(16, Color.RED), picture(64, Color.BLUE), picture(32, Color.GREEN)]
	var world := await open(t, func(new: BcWorld2D) -> void:
		new.tile_set = BcWorld2D.tiles_from(pictures, 16, [2], [0])
		new.rule = func(place: Vector2i) -> Variant:
			if place.y == 3:
				return Vector2i(0, 0)
			return posmod(place.x, 4) - 1)
	var tiles: TileMapLayer = world.cell_node(Vector2i(-1, 0)).get_node("Tiles")
	t.eq(tiles.get_cell_source_id(Vector2i(0, 0)), -1)
	t.eq([tiles.get_cell_source_id(Vector2i(2, 5)), tiles.get_cell_atlas_coords(Vector2i(2, 5))], [1, Vector2i(2 + 4 * 2, 1)], "a large picture goes on over the tiles, with an edge on the right")
	t.eq([tiles.get_cell_source_id(Vector2i(2, 3)), tiles.get_cell_atlas_coords(Vector2i(2, 3))], [0, Vector2i(0, 0)], "a place in the first picture")
	t.eq([0, 1, 2, 3].map(func(x: int) -> bool: return world.is_solid(Vector2i(x, 0))), [false, true, true, false])
	t.ok((world.tile_set.get_source(0) as TileSetAtlasSource).get_tile_data(Vector2i.ZERO, 0).is_collision_polygon_one_way(0, 0), "one way")


func test_edges_go_along_with_what_is_dug(t) -> void:
	var world: BcWorld2D = await open(t, func(new: BcWorld2D) -> void: new.rule = func(_place: Vector2i) -> int: return 0)
	var free := func(place: Vector2i) -> int:
		var tiles: TileMapLayer = world.cell_node(world.cell_at(world.middle_of(place))).get_node("Tiles")
		var at := tiles.get_cell_atlas_coords(place - world.cell_at(world.middle_of(place)) * world.cell_tiles)
		return at.x + at.y * 4 # The picture is one tile, so this is which of the 16 it is.
	t.eq(free.call(Vector2i(0, 5)), 0, "all around it is ground")
	world.set_tile(Vector2i(-1, 5), -1) # Just over the line to another cell.
	t.eq([free.call(Vector2i(0, 5)), free.call(Vector2i(-2, 5)), free.call(Vector2i(-1, 6)), free.call(Vector2i(-1, 4))], [8, 2, 1, 4], "left, right, above, below")
	eye(world).position.x = 90000.0
	await t.frames(3)
	eye(world).position.x = 0.0
	await t.frames(3)
	t.eq([free.call(Vector2i(0, 5)), free.call(Vector2i(-2, 5))], [8, 2], "also when the cells come back")
	world.set_tile(Vector2i(-1, 5), 1)
	t.eq(free.call(Vector2i(0, 5)), 0, "and closed again")
	var sheet := ((world.tile_set.get_source(0) as TileSetAtlasSource).texture).get_image()
	t.eq([sheet.get_size(), sheet.get_pixel(0, 0).a, sheet.get_pixel(15 * 4 - 12 - 48 + 48, 48).a], [Vector2i(64, 64), 1.0, 0.0], "round corners where nothing is around it")


func test_what_was_dug_and_taken_stays_away(t) -> void:
	var world: BcWorld2D = await open(t, func(new: BcWorld2D) -> void:
		new.fill = func(_cell: Vector2i, things: Node2D, random: RandomNumberGenerator) -> void:
			for i in 3:
				var coin := Coin.new()
				coin.position = Vector2(random.randf(), random.randf()) * 512.0
				things.add_child(coin))
	var cell := Vector2i(0, 0)
	var places := func() -> Array: return world.cell_node(cell).get_node("Things").get_children().map(func(coin: Node2D) -> Vector2: return coin.position)
	var before: Array = places.call()
	t.eq(before.size(), 3)
	world.cell_node(cell).get_node("Things").get_child(1).queue_free()
	world.set_tile(Vector2i(3, 20), -1)
	world.set_tile(Vector2i(4, -20), 1)
	world.set_tile(Vector2i(100000, 4), 0) # Where nobody is.
	var tile := func(place: Vector2i) -> int: return (world.cell_node(world.cell_at(world.middle_of(place))).get_node("Tiles") as TileMapLayer).get_cell_source_id(Vector2i(posmod(place.x, 32), posmod(place.y, 32)))
	t.eq([tile.call(Vector2i(3, 20)), tile.call(Vector2i(4, -20)), world.tile_at(Vector2i(3, 20)), world.is_solid(Vector2i(3, 20))], [-1, 1, -1, false])
	eye(world).position = Vector2(1600000, 0)
	await t.frames(3)
	t.eq(world.cell_node(cell), null, "it is away")
	t.eq(tile.call(Vector2i(100000, 4)), 0)
	eye(world).position = Vector2.ZERO
	await t.frames(3)
	t.eq([tile.call(Vector2i(3, 20)), tile.call(Vector2i(4, -20))], [-1, 1], "dug and built")
	t.eq(places.call(), [before[0], before[2]], "the coin that was taken")
	# And in a saved game.
	var saved: Variant = str_to_var(var_to_str(world.save_state()))
	var other := await open(t, func(new: BcWorld2D) -> void: new.fill = world.fill)
	t.eq(other.tile_at(Vector2i(3, 20)), hills(Vector2i(3, 20)))
	other.set_tile(Vector2i(9, 9), 1)
	other.load_state(saved)
	t.eq([other.tile_at(Vector2i(3, 20)), other.tile_at(Vector2i(9, 9)), other.cell_node(cell).get_node("Things").get_child_count()], [-1, hills(Vector2i(9, 9)), 2])
	t.eq(holes(other), 0)


func test_children_go_along_with_their_cell(t) -> void:
	var near := Node2D.new()
	var far := Node2D.new()
	far.position = Vector2(20000, 40)
	var world := await open(t, func(new: BcWorld2D) -> void:
		new.add_child(near)
		new.add_child(far))
	t.eq([near.is_inside_tree(), far.is_inside_tree(), far.position], [true, false, Vector2(20000, 40)])
	near.position.x = 700.0 # It walked to another cell.
	eye(world).position.x = 20000.0
	await t.frames(3)
	t.eq([near.is_inside_tree(), far.is_inside_tree(), world.own_children().size()], [false, true, 2])
	eye(world).position.x = 1900.0 # Its first cell is away now, and the one it walked to is not.
	await t.frames(3)
	t.eq([near.is_inside_tree(), near.global_position], [true, Vector2(700, 0)])


func test_a_background_that_moves_slower(t) -> void:
	var world := await open(t)
	var parallax := Parallax2D.new()
	parallax.scroll_scale = Vector2(0.25, 0.25)
	var behind := BcWorld2D.new()
	behind.tile_set = world.tile_set
	behind.rule = hills
	parallax.add_child(behind)
	world.get_parent().add_child(parallax)
	for i in 30:
		eye(world).position += Vector2(1100, 40)
		await t.frames(1)
		t.eq([holes(world), holes(behind)], [0, 0], "step %d" % i)
	var here := func(one: BcWorld2D) -> float: return (one.get_global_transform_with_canvas().affine_inverse() * Vector2.ZERO).x
	t.ok(here.call(behind) < here.call(world) * 0.35, "it moves slower")
