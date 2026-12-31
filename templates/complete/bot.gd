class_name Bot
extends RefCounted
## Plays the example level, for agent_play(): along the shortest way to the nearest star, around the walls and the saws.

const CELL := 20

var _ways := AStarGrid2D.new()


func _init(area: Rect2, walls: Array[Rect2], wide: float) -> void:
	_ways.region = Rect2i(Vector2i.ZERO, Vector2i(area.size / CELL))
	_ways.cell_size = Vector2(CELL, CELL)
	_ways.offset = Vector2(CELL, CELL) / 2.0
	_ways.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	_ways.update()
	for wall in walls:
		for cell in _cells_near(wall.grow(wide)):
			_ways.set_point_solid(cell, true)


# With a strength for each direction, so that it can walk at any angle.
func play(from: Vector2, star: Vector2, saws: Array[Vector2]) -> Dictionary:
	_ways.fill_weight_scale_region(_ways.region, 1.0)
	for saw in saws:
		for cell in _cells_near(Rect2(saw, Vector2.ZERO).grow(70.0)):
			_ways.set_point_weight_scale(cell, 12.0)
	var way := _ways.get_point_path(_cell_of(from), _cell_of(star), true)
	var to := star if way.size() < 3 else way[2] # The next one is nearly here already.
	var push := (to - from).limit_length(CELL) / CELL
	for saw in saws:
		var away := from - saw
		if away.length() < 60.0:
			push = (push + away.normalized() * 1.5).limit_length()
	return {"move_left": maxf(-push.x, 0.0), "move_right": maxf(push.x, 0.0), "move_up": maxf(-push.y, 0.0), "move_down": maxf(push.y, 0.0)}


func _cell_of(place: Vector2) -> Vector2i:
	return Vector2i(place / CELL).clamp(Vector2i.ZERO, _ways.region.size - Vector2i.ONE)


# Those of which the middle is in it.
func _cells_near(box: Rect2) -> Array[Vector2i]:
	var found: Array[Vector2i] = []
	for y in _ways.region.size.y:
		for x in _ways.region.size.x:
			if box.has_point(_ways.get_point_position(Vector2i(x, y))):
				found.append(Vector2i(x, y))
	return found
