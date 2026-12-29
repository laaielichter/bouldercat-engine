extends Node2D
## The cells of the field, the walls on it, and the way to the gate. Every cell has a number. Around the field is a border of
## cells that are never free, so nobody has to look whether a cell is on the field.

const CELL := 16

var size := Vector2i.ZERO
var gate := Vector2i.ZERO
## How many steps it is from each cell to the gate. -1 when there is no way, or when it isn't free.
var steps := PackedInt32Array()
## Right, down, left and up, as differences between numbers.
var sides := PackedInt32Array()

var _free := PackedByteArray()
var _width := 0


func begin(of_size: Vector2i, with_gate: Vector2i) -> void:
	size = of_size
	gate = with_gate
	_width = size.x + 2
	sides = PackedInt32Array([1, _width, -1, -_width])
	_free.clear()
	_free.resize(_width * (size.y + 2))
	for y in size.y:
		for x in size.x:
			_free[number_of(Vector2i(x, y))] = 1
	find_ways()


func number_of(cell: Vector2i) -> int:
	return (cell.y + 1) * _width + cell.x + 1


func is_free(cell: Vector2i) -> bool:
	return Rect2i(Vector2i.ZERO, size).has_point(cell) and _free[number_of(cell)] == 1


func set_free(cell: Vector2i, free: bool) -> void:
	_free[number_of(cell)] = 1 if free else 0
	find_ways()


## All ways at once, from the gate back. Only needed when a wall comes or goes.
func find_ways() -> void:
	steps.resize(_free.size())
	steps.fill(-1)
	var line := PackedInt32Array([number_of(gate)])
	steps[line[0]] = 0
	var at := 0
	while at < line.size():
		var cell := line[at]
		var next_steps := steps[cell] + 1
		at += 1
		for side in sides:
			var next := cell + side
			if steps[next] < 0 and _free[next]:
				steps[next] = next_steps
				line.append(next)
	queue_redraw()


## Also from a cell with a wall on it: then it is about leaving that cell.
func has_way_from(cell: Vector2i) -> bool:
	var number := number_of(cell)
	if steps[number] >= 0:
		return true
	for side in sides:
		if steps[number + side] >= 0:
			return true
	return false


func middle_of(cell: Vector2i) -> Vector2:
	return (Vector2(cell) + Vector2(0.5, 0.5)) * CELL


func middle_of_number(number: int) -> Vector2:
	return Vector2(number % _width - 0.5, number / _width - 0.5) * CELL


func cell_of(number: int) -> Vector2i:
	return Vector2i(number % _width - 1, number / _width - 1)


func _draw() -> void:
	for x in size.x:
		for y in size.y:
			var cell := Vector2i(x, y)
			var color := Color(0.16, 0.2, 0.18) if (x + y) % 2 else Color(0.18, 0.22, 0.2)
			if cell == gate:
				color = Color.GOLD
			elif not is_free(cell):
				color = Color(0.45, 0.42, 0.4)
			draw_rect(Rect2(Vector2(cell) * CELL, Vector2(CELL, CELL)), color)
