extends Node
## Lets the slimes of one night come.

signal ended

const LENGTH := 20.0
const EVERY := 2.0
const FASTER := 5.0
const MIDDLE := Vector2(240, 135)

@export var small: SlimeKind
@export var big: SlimeKind

var _clock: SceneTreeTimer
var _current := 0

@onready var _slimes: Node2D = $"../Slimes"


func start(number: int) -> void:
	_current += 1
	var mine := _current
	_clock = get_tree().create_timer(LENGTH, false)
	var count := 0
	while _clock.time_left > 0.01:
		count += 1
		_come(big if count % 4 == 0 else small, FASTER * (number - 1))
		await get_tree().create_timer(EVERY, false).timeout
		if mine != _current:
			return
	while _slimes.get_child_count() > 0 or get_tree().paused:
		await get_tree().physics_frame
		if mine != _current:
			return
	ended.emit()


func stop() -> void:
	_current += 1


func time_left() -> float:
	return _clock.time_left if _clock else 0.0


func _come(kind: SlimeKind, faster: float) -> void:
	var slime := preload("res://slime.tscn").instantiate()
	slime.kind = kind
	slime.faster = faster
	slime.position = MIDDLE + Vector2.from_angle(randf() * TAU) * 260.0
	_slimes.add_child(slime)
