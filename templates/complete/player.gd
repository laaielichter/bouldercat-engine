extends CharacterBody2D

const SPEED := 230.0
const GRIP := 9.0 # How fast it takes over another direction.

var _looks := Vector2.RIGHT


func _physics_process(delta: float) -> void:
	var way := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	velocity = velocity.lerp(way * SPEED, 1.0 - exp(-GRIP * delta))
	move_and_slide()
	if way:
		_looks = way.normalized()
	queue_redraw()


func save_state() -> Dictionary: # For BcSave, see docs/gameplay.md.
	return {"position": position, "velocity": velocity}


func _draw() -> void:
	draw_circle(Vector2(0, 4), 13.0, Color(0, 0, 0, 0.25))
	draw_circle(Vector2.ZERO, 13.0, Color("5ad1c8"), true, -1.0, true)
	for side: float in [-0.5, 0.5]:
		var eye := _looks.rotated(side) * 6.5
		draw_circle(eye, 3.6, Color.WHITE, true, -1.0, true)
		draw_circle(eye + _looks * 1.2, 1.8, Color("1c2136"), true, -1.0, true)
