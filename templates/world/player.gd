extends CharacterBody3D

const SPEED := 9.0
const JUMP := 6.0
const WATER := -6.0


func _physics_process(delta: float) -> void:
	if position.y < WATER - 0.5: # Deep water carries.
		velocity.y = 2.0
	elif not is_on_floor():
		velocity += get_gravity() * delta
	elif Input.is_action_just_pressed("jump"):
		velocity.y = JUMP
	var input := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	velocity.x = input.x * SPEED
	velocity.z = input.y * SPEED
	move_and_slide()
