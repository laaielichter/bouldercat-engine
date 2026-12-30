extends Area2D

var _time := 0.0


func _process(delta: float) -> void:
	_time += delta
	queue_redraw()


func save_state() -> Dictionary: # For BcSave, see docs/gameplay.md.
	return {"position": position}


func _draw() -> void:
	var points := PackedVector2Array()
	for i in 10:
		points.append(Vector2.UP.rotated(i * TAU / 10.0 + sin(_time * 2.0 + position.x) * 0.2) * (11.0 if i % 2 == 0 else 5.0))
	draw_circle(Vector2.ZERO, 16.0 + sin(_time * 3.0) * 2.0, Color(1.0, 0.79, 0.35, 0.12))
	draw_colored_polygon(points, Color("ffca5a"))
	points.append(points[0])
	draw_polyline(points, Color("ffe9b0"), 1.5, true)
