extends CharacterBody2D

const SPEED := 90.0
const STEP_TIME := 0.12
## The row of people.png for each way to walk.
const ROWS := {"down": 0, "left": 1, "right": 2, "up": 3}

var way := "down"
var _walked := 0.0

@onready var _sprite: Sprite2D = $Sprite


func _physics_process(delta: float) -> void:
	velocity = Input.get_vector("walk_left", "walk_right", "walk_up", "walk_down") * SPEED
	if velocity:
		_walked += delta
		if absf(velocity.x) >= absf(velocity.y):
			way = "right" if velocity.x > 0.0 else "left"
		else:
			way = "down" if velocity.y > 0.0 else "up"
	else:
		_walked = 0.0
	_sprite.frame_coords = Vector2i(int(_walked / STEP_TIME) % 4, ROWS[way])
	move_and_slide()


func agent_state() -> Dictionary:
	return {"x": position.x, "y": position.y, "way": way}
