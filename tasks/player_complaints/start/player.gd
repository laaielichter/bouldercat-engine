extends CharacterBody2D

signal died

const SAFE := 1.0
const FIELD := Rect2(10, 10, 460, 250)

var facing := Vector2.RIGHT
var _safe := 0.0

@onready var _sword: Node2D = $Sword


func start(place: Vector2) -> void:
	position = place
	facing = Vector2.RIGHT
	_safe = SAFE


func _physics_process(delta: float) -> void:
	_safe -= delta
	modulate.a = 0.5 if _safe > 0.0 else 1.0
	if Game.hearts <= 0:
		return
	var way := Input.get_vector("move_left", "move_right", "move_up", "move_down")
	if way:
		facing = way.normalized()
	velocity = way * Game.walking_speed()
	move_and_slide()
	position = position.clamp(FIELD.position, FIELD.end)
	if Input.is_action_pressed("attack"):
		_sword.strike(position, facing)


func hurt() -> void:
	if _safe > 0.0 or Game.hearts <= 0:
		return
	_safe = SAFE
	Game.hearts -= 1
	if Game.hearts == 0:
		died.emit()


func _draw() -> void:
	draw_circle(Vector2.ZERO, 8.0, Color.WHEAT)
