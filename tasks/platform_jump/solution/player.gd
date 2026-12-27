extends CharacterBody2D

const SPEED := 200.0
const JUMP := 450.0
const GRAVITY := 1000.0
const COYOTE := 0.1

var since_floor := 0.0


func _physics_process(delta: float) -> void:
	velocity.x = Input.get_axis("move_left", "move_right") * SPEED
	velocity.y += GRAVITY * delta
	since_floor = 0.0 if is_on_floor() else since_floor + delta
	if Input.is_action_just_pressed("jump") and since_floor <= COYOTE:
		velocity.y = -JUMP
		since_floor = COYOTE + 1.0
	move_and_slide()
