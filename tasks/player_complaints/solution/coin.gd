extends Area2D

const JUMP := 12.0
const JUMP_TIME := 0.4

var worth := 1
var _lies := false
var _height := 0.0


func _ready() -> void:
	body_entered.connect(_on_body_entered)
	var jump := create_tween().set_process_mode(Tween.TWEEN_PROCESS_PHYSICS)
	jump.tween_method(_rise, 0.0, PI, JUMP_TIME)
	jump.tween_callback(_land)


func _rise(turn: float) -> void:
	_height = sin(turn) * JUMP
	queue_redraw()


func _land() -> void:
	_lies = true
	if has_overlapping_bodies(): # The player who already stands here doesn't enter any more.
		_take()


func _on_body_entered(_player: Node2D) -> void:
	if _lies:
		_take()


func _take() -> void:
	if not is_queued_for_deletion():
		Game.coins += worth
		queue_free()


func _draw() -> void:
	draw_circle(Vector2(0, -_height), 3.0 + worth, Color.GOLD)
