extends Node2D

var cell := Vector2i.ZERO
var reach := 4
var damage := 3
var target := -1

@onready var _main: Node2D = $"../.."
@onready var _field: Node2D = $"../../Field"


## Shoots the monster that is nearest to the gate. Of those the weakest, and of those the one that came first.
func act() -> void:
	target = -1
	var near: Array = _main.monsters().filter(func(monster: Node2D) -> bool: return (monster.cell - cell).length_squared() <= reach * reach)
	if near.is_empty():
		return
	near.sort_custom(_goes_first)
	var monster: Node2D = near[0]
	target = monster.number
	monster.health -= damage
	if monster.health <= 0:
		_main.gold += 1
		_main.remove(monster)


func _goes_first(a: Node2D, b: Node2D) -> bool:
	var a_steps: int = _field.steps_to_gate(a.cell)
	var b_steps: int = _field.steps_to_gate(b.cell)
	if a_steps != b_steps:
		return a_steps < b_steps
	if a.health != b.health:
		return a.health < b.health
	return a.number < b.number


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	draw_rect(Rect2(-6, -6, 12, 12), Color.STEEL_BLUE)
