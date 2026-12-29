extends CharacterBody2D

var paused := false
var _jumps := [1]


func _physics_process(delta: float) -> void:
	if Input.is_action_just_pressed("pause"):
		paused = not paused
		if not is_on_floor():
			_jumps.clear() # Forgotten: who pauses in the air.
	if paused:
		return
	velocity.y += 900.0 * delta
	velocity.x = Input.get_axis("left", "right") * 260.0
	if is_on_floor() and Input.is_action_just_pressed("jump"):
		velocity.y = -380.0 * _jumps[0]
	move_and_slide() # And nothing stops whoever walks off the end of the floor.
