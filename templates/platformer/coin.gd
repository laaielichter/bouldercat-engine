extends Area2D

var _time := 0.0


func _ready() -> void:
	_time = position.x * 0.02 # So that a row of coins makes a wave.


func _process(delta: float) -> void:
	_time += delta
	queue_redraw()


func save_state() -> Dictionary: # For BcSave, see docs/gameplay.md.
	return {"position": position}


func _draw() -> void:
	var middle := Vector2(0, sin(_time * 4.0) * 1.5)
	draw_circle(middle, 9.0, Color(1.0, 0.8, 0.3, 0.12))
	draw_set_transform(middle, 0.0, Vector2(0.35 + 0.65 * absf(cos(_time * 2.5)), 1.0))
	draw_circle(Vector2.ZERO, 5.5, Color("e39a2d"), true, -1.0, true)
	draw_circle(Vector2.ZERO, 4.0, Color("ffd45e"), true, -1.0, true)
	draw_rect(Rect2(-0.8, -2.5, 1.6, 5.0), Color("fff3c4"))
