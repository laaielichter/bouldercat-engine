extends RefCounted
# What the pictures show was written down here by whoever drew them.

const PICTURES := {"goods.png": "e6d27736fb77d17dc212cfd4d6cfedd1", "people.png": "5abf4c69f794a52dbbe01d7bd06925b1", "square.png": "e57a431cedd5bfad362028c709f6c0d2"}
const ROWS := {"right": 0, "up": 1, "left": 2, "down": 3}
const GOODS := [["key", "bread", "crown", "mushroom"], ["fish", "candle", "apple", "hammer"], ["cheese", "sword", "carrot", "potion"]]
const HOUSES := {"Fishmonger": Rect2(16, 64, 136, 44), "Alchemist": Rect2(176, 64, 136, 44), "Baker": Rect2(336, 64, 136, 44), "Smith": Rect2(496, 64, 128, 44)}
# The middle and half the size. The first number is 1 for a round thing and 0 for a square one.
const THINGS := {"fountain": [1, Vector2(170, 238), Vector2(46, 42)], "cart": [0, Vector2(434, 298), Vector2(52, 31)], "well": [1, Vector2(560, 212), Vector2(27, 25)]}


func _open(t) -> Node:
	var main: Node = await t.scene("res://main.tscn")
	for picture: String in PICTURES:
		t.eq(FileAccess.get_md5("res://" + picture), PICTURES[picture], picture + " is as it was")
	await t.frames(3)
	return main


func test_the_hero_looks_where_it_goes(t) -> void:
	var main := await _open(t)
	var sprite: Sprite2D = main.get_node("Hero/Sprite")
	for way: String in ["left", "up", "right", "down"]:
		var seen := {}
		var wrong := 0
		for i in 50:
			await t.frames(1, ["walk_" + way] if i < 40 else [])
			var row: String = ROWS.find_key(sprite.frame_coords.y)
			if sprite.flip_h:
				row = {"left": "right", "right": "left"}.get(row, row)
			wrong += int(i > 1 and row != way)
			seen[sprite.frame_coords.x] = true
		t.eq(wrong, 0, "frames in which someone who goes %s looks elsewhere" % way)
		t.eq(seen.size(), 4, "pictures of a step to go %s" % way)


func test_every_good_has_its_picture(t) -> void:
	var main := await _open(t)
	for y in 3:
		for x in 4:
			var good: String = GOODS[y][x]
			var item: Node = main.get_node_or_null("Stall/List/" + good)
			if not item:
				t.fail("%s is not in the stall any more" % good)
				continue
			var picture := item.get_node("Picture").texture as AtlasTexture
			t.ok(picture and picture.region.position.is_equal_approx(Vector2(x, y) * 32.0), "%s has the picture of another good" % good)
			t.ok(good.capitalize() in item.get_node("Text").text, "%s has its name" % good)


func test_every_house_has_its_name(t) -> void:
	var main := await _open(t)
	for who: String in HOUSES:
		var label: Label = main.get_node("Names/" + who)
		t.eq([label.text, label.is_visible_in_tree()], [who, true])
		t.ok(HOUSES[who].grow(0.5).encloses(_letters(label)), "%s has its name on the wall, between the sign and the windows" % who)


# Where the letters are, because a label can be larger than its text.
func _letters(label: Label) -> Rect2:
	var all := Rect2()
	for i in label.get_total_character_count():
		var letter := label.get_character_bounds(i)
		all = letter if i == 0 else all.merge(letter)
	return label.get_global_transform() * all


func _light(color: Color) -> float:
	color = color.srgb_to_linear()
	return 0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b + 0.05


func test_every_name_can_be_read(t) -> void:
	var main := await _open(t)
	var square: Image = (load("res://square.png") as Texture2D).get_image()
	for who: String in HOUSES:
		var label: Label = main.get_node("Names/" + who)
		var place := Rect2i(_letters(label)).intersection(Rect2i(0, 0, 640, 360))
		var text := _light(label.get_theme_color("font_color") * label.modulate * label.self_modulate)
		var bad := 0
		for y in range(place.position.y, place.end.y):
			for x in range(place.position.x, place.end.x):
				var wall := _light(square.get_pixel(x, y))
				bad += int(maxf(text, wall) / minf(text, wall) < 4.5)
		t.ok(place.has_area() and bad < place.get_area() * 0.05, "%s: %d of %d pixels have too little contrast" % [who, bad, place.get_area()])
		t.near(label.get_theme_color("font_color").a, 1.0, 0.05, "%s isn't see-through" % who)


func _is_in(thing: Array, place: Vector2, more: float) -> bool:
	var from: Vector2 = ((place - thing[1]) / (thing[2] + Vector2(more, more))).abs()
	return from.length() <= 1.0 if thing[0] else maxf(from.x, from.y) <= 1.0


func test_things_are_where_they_seem_to_be(t) -> void:
	var main := await _open(t)
	var space: PhysicsDirectSpaceState2D = main.get_world_2d().direct_space_state
	var hero: CollisionObject2D = main.get_node("Hero")
	var open := {"yes": 0, "wrong": 0}
	var closed := {}
	for y in range(152, 356, 4):
		for x in range(4, 640, 4):
			var ask := PhysicsPointQueryParameters2D.new()
			ask.position = Vector2(x, y)
			ask.collision_mask = hero.collision_mask
			ask.exclude = [hero.get_rid()]
			var hit := not space.intersect_point(ask, 1).is_empty()
			if not THINGS.values().any(func(thing: Array) -> bool: return _is_in(thing, ask.position, 9.0)):
				open.yes += 1
				open.wrong += int(hit)
			for name: String in THINGS:
				if _is_in(THINGS[name], ask.position, -7.0):
					var count: Array = closed.get_or_add(name, [0, 0])
					count[0] += 1
					count[1] += int(not hit)
	t.ok(open.wrong <= open.yes * 0.002, "%d of %d places on the open square can't be walked on" % [open.wrong, open.yes])
	for name: String in closed:
		t.ok(closed[name][1] <= closed[name][0] * 0.03, "%d of %d places in the %s are open" % [closed[name][1], closed[name][0], name])
