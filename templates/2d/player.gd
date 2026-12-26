extends CharacterBody2D

const SPEED := 220.0


func _physics_process(_delta: float) -> void:
	velocity = Input.get_vector("move_left", "move_right", "move_up", "move_down") * SPEED
	move_and_slide()
	position = position.clamp(Vector2(12, 12), Vector2(628, 348))
