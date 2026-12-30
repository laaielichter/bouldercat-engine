extends Area2D
## Goes to and fro between its place and `to`.

@export var to := Vector2.ZERO
@export var seconds := 3.0 # From one side to the other.

var time := 0.0

@onready var _from := position


func _physics_process(delta: float) -> void:
	time += delta
	position = _from.lerp(to, 0.5 - 0.5 * cos(time * PI / seconds))
	queue_redraw()


func save_state() -> Dictionary: # For BcSave, see docs/gameplay.md.
	return {"time": time}


func _draw() -> void:
	var points := PackedVector2Array()
	for i in 24:
		points.append(Vector2.RIGHT.rotated(i * TAU / 24.0 + time * 6.0) * (17.0 if i % 2 == 0 else 13.0))
	draw_colored_polygon(points, Color("e0566f"))
	draw_circle(Vector2.ZERO, 5.0, Color("7c2338"), true, -1.0, true)
