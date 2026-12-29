class_name Level
extends Node2D
## A level written as text. Change MAP and run `check` and `test`: one test plays the whole level.

const TILE := 16
## # ground, = a platform to jump on from below, ^ spikes, o coin, e enemy, S start, C a lantern to go on from, F finish.
const MAP := """
............................................................................................................................................................
............................................................................................................................................................
............................................................................................................................................................
............................................................................................................................................................
............................................................................................................................................................
............................................................................................................................................................
#..........................................................................................................................................................#
#..........................................................................................................................................................#
#....................................................................................o.....................................................................#
#.............................................................................................................#######...............oo.....................#
#........................................................................C......o...===...o..........o........#######......................................#
#....................................................o.................######.................................#######...........oo.....oo..................#
#..............................oooo.................o.o................######..===.......===.....o.......o....#######...............##.....................#
#...............o...........................................oo......#########......................e....e.....#######...............##.....................#
#.........................o....====.....oo..........................#########.................#############...#######.....o.....##..##..............ooo....#
#........................o.o.....................................############.................#############.....................##..##.......^...e......F..#
#.......ooo....###.........................########.........^^...############.................#############.................##..##..##....##################
#..S...........###.................e.......########.....#####################.................#############.C..o.o.o........##..##..##....##################
#########################...###########....########.....#####################.................###########################...##..##..##....##################
#########################...###########....########.....#####################.................###########################...##..##..##....##################
#########################...###########....########.....#####################.................###########################...##..##..##....##################
#########################...###########....########.....#####################.................###########################^^^##..##..##....##################
#########################...###########....########.....#####################.................################################..##..##....##################
"""

const EARTH := Color("2a1f3d")
const EARTH_LIGHT := Color("3a2b52")
const GRASS := Color("4fc08d")
const GRASS_LIGHT := Color("8be3a8")
const WOOD := Color("c98a4b")
const IRON := Color("cfd3e6")

var rows := MAP.strip_edges().split("\n")
var size := Vector2i(rows[0].length(), rows.size())


func _ready() -> void:
	_add_body("#", 1)
	_add_body("=", 2) # On a layer of its own, so that the player can let go and fall through.


## What is written at a cell. Outside the level there is nothing.
func at(cell: Vector2i) -> String:
	return rows[cell.y][cell.x] if Rect2i(Vector2i.ZERO, size).has_point(cell) else "."


func cell_of(place: Vector2) -> Vector2i:
	return Vector2i((place / TILE).floor())


## The middle of the lower edge of a cell: where feet are.
func feet_in(cell: Vector2i) -> Vector2:
	return Vector2(cell.x + 0.5, cell.y + 1.0) * TILE


func cells_with(sign_: String) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	for y in size.y:
		for x in size.x:
			if rows[y][x] == sign_:
				found.append(Vector2i(x, y))
	return found


func can_stand_on(cell: Vector2i) -> bool:
	return at(cell) in ["#", "="]


# Boxes as large as possible: with one box for each tile, characters trip over the seams.
func _boxes_of(sign_: String) -> Array[Rect2i]:
	var boxes: Array[Rect2i] = []
	for y in size.y:
		var x := 0
		while x < size.x:
			var width := 0
			while at(Vector2i(x + width, y)) == sign_:
				width += 1
			if width > 0:
				var above := boxes.find_custom(func(box: Rect2i) -> bool: return box.position.x == x and box.size.x == width and box.end.y == y)
				if above >= 0:
					boxes[above].size.y += 1
				else:
					boxes.append(Rect2i(x, y, width, 1))
			x += maxi(width, 1)
	return boxes


func _add_body(sign_: String, layer: int) -> void:
	var body := StaticBody2D.new()
	body.collision_layer = layer
	body.collision_mask = 0
	for box in _boxes_of(sign_):
		var shape := CollisionShape2D.new()
		var form := RectangleShape2D.new()
		var one_way := sign_ == "="
		form.size = Vector2(box.size * TILE) if not one_way else Vector2(box.size.x * TILE, 5.0)
		shape.shape = form
		shape.position = Vector2(box.position * TILE) + form.size / 2.0
		shape.one_way_collision = one_way
		body.add_child(shape)
	add_child(body)


func _draw() -> void:
	var dice := RandomNumberGenerator.new()
	dice.seed = 3
	for y in size.y:
		for x in size.x:
			var place := Vector2(x, y) * TILE
			match rows[y][x]:
				"#":
					var deep := y == size.y - 1
					draw_rect(Rect2(place, Vector2(TILE, TILE + (600 if deep else 0))), EARTH)
					if dice.randf() < 0.3:
						draw_rect(Rect2(place + Vector2(dice.randi_range(1, 10), dice.randi_range(6, 12)), Vector2(dice.randi_range(2, 5), 2)), EARTH_LIGHT)
				"^":
					for i in 2:
						draw_colored_polygon([place + Vector2(i * 8, 16), place + Vector2(i * 8 + 4, 5), place + Vector2(i * 8 + 8, 16)], IRON)
				"=":
					draw_rect(Rect2(place, Vector2(TILE, 5)), WOOD)
					draw_rect(Rect2(place, Vector2(TILE, 1.5)), WOOD.lightened(0.35))
					if at(Vector2i(x - 1, y)) != "=" or at(Vector2i(x + 1, y)) != "=":
						draw_rect(Rect2(place + Vector2(6, 5), Vector2(3, 5)), WOOD.darkened(0.4))
	# Grass last, so that it hangs over the edges.
	var blades := PackedVector2Array()
	for cell in cells_with("#"):
		if at(cell + Vector2i.UP) != "#":
			var place := Vector2(cell * TILE)
			var left := 2.0 if at(cell + Vector2i.LEFT) != "#" else 0.0
			var right := 2.0 if at(cell + Vector2i.RIGHT) != "#" else 0.0
			draw_rect(Rect2(place - Vector2(left, 0), Vector2(TILE + left + right, 5)), GRASS)
			draw_rect(Rect2(place - Vector2(left, 0), Vector2(TILE + left + right, 1.5)), GRASS_LIGHT)
			for i in 3:
				var at_x := dice.randf_range(1, TILE - 3)
				draw_rect(Rect2(place + Vector2(at_x, 5), Vector2(2, dice.randf_range(1, 4))), GRASS)
				if dice.randf() < 0.5:
					blades.append_array([place + Vector2(at_x, 0), place + Vector2(at_x + dice.randf_range(-2, 2), -dice.randf_range(2, 5))])
	draw_multiline(blades, GRASS_LIGHT, 1.0)
