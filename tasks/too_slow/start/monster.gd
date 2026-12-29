extends Node2D

const MOST_IN_A_CELL := 2

var number := 0
var cell := Vector2i.ZERO
var health := 10

@onready var _main: Node2D = $"../.."
@onready var _field: Node2D = $"../../Field"


## Goes one cell nearer to the gate, if there is room.
func act() -> void:
	if cell == _field.gate:
		_main.lives -= 1
		_main.remove(self)
		return
	var best := cell
	var best_steps: int = _field.steps_to_gate(cell)
	for side: Vector2i in _field.SIDES:
		var next := cell + side
		if not _field.is_free(next):
			continue
		var steps: int = _field.steps_to_gate(next)
		if steps >= 0 and steps < best_steps and _count_in(next) < MOST_IN_A_CELL:
			best = next
			best_steps = steps
	cell = best
	position = _field.middle_of(cell)


func _count_in(place: Vector2i) -> int:
	return _main.monsters().filter(func(monster: Node2D) -> bool: return monster.cell == place).size()


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	draw_circle(Vector2.ZERO, 5.0, Color.CRIMSON.lerp(Color.LIGHT_PINK, health / 40.0))
