extends Node2D
## The cells of the field, the walls on it, and the way to the gate.

const CELL := 16
const SIDES: Array[Vector2i] = [Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT, Vector2i.UP]

var size := Vector2i(40, 24)
var gate := Vector2i(39, 12)
var walls: Array[Vector2i] = []


func is_free(cell: Vector2i) -> bool:
	return Rect2i(Vector2i.ZERO, size).has_point(cell) and not walls.has(cell)


## How many steps it is from here to the gate, around the walls. -1 when there is no way.
func steps_to_gate(from: Vector2i) -> int:
	var steps := {from: 0}
	var line: Array[Vector2i] = [from]
	while not line.is_empty():
		var cell: Vector2i = line.pop_front()
		if cell == gate:
			return steps[cell]
		for side in SIDES:
			var next := cell + side
			if is_free(next) and not steps.has(next):
				steps[next] = steps[cell] + 1
				line.append(next)
	return -1


func middle_of(cell: Vector2i) -> Vector2:
	return (Vector2(cell) + Vector2(0.5, 0.5)) * CELL


func _process(_delta: float) -> void:
	queue_redraw()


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
