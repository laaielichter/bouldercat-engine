class_name BcCamera2D
extends Camera2D
## A camera that follows smoothly, looks ahead and can shake. See docs/gameplay.md.
##
## As a child of what it follows it keeps the distance that you gave it.

## What it follows. Empty: its parent.
@export var target: Node2D
## About so many seconds it stays behind. 0: not at all.
@export_range(0.0, 2.0) var smooth := 0.15
## It looks where the target will be in so many seconds. 0: at the target itself.
@export_range(0.0, 2.0) var ahead := 0.0
## How far the strongest shaking goes, in pixels.
@export var shake_size := 24.0
## Seconds from the strongest shaking to none.
@export var shake_seconds := 0.8

const JUMP := 200.0 # Further than this in one step isn't walking, so it doesn't look ahead of that.

var _shake := BcShake.new()
var _beside := Vector2.ZERO # From the target to the camera.
var _place := Vector2.ZERO # Where it is, without looking ahead.
var _lead := Vector2.ZERO # How far it looks ahead now.
var _seen := Vector2.ZERO # Where the target was.
var _shaken := Vector2.ZERO # What shaking added to the offset.
var _has_begun := false


func _init() -> void:
	process_priority = 100 # After what moves.
	process_physics_priority = 100


func _ready() -> void:
	if not target and get_parent() is Node2D:
		target = get_parent()
	if target and get_parent() == target:
		_beside = global_position - target.global_position
	top_level = true


## Goes to the target at once, for example when it jumped to another place.
func snap() -> void:
	_has_begun = false


## strength: 0.2 for a light hit, 1 for an explosion nearby. Several add up.
func shake(strength := 0.5) -> void:
	_shake.add(strength)


## For BcSave: after loading it is at the target at once.
func save_state() -> Dictionary:
	return {}


func load_state(_state: Dictionary) -> void:
	snap()


func _process(delta: float) -> void:
	if not _moves_in_physics():
		physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_OFF # It is moved in every frame already.
		move(delta)


func _physics_process(delta: float) -> void:
	if _moves_in_physics():
		physics_interpolation_mode = PHYSICS_INTERPOLATION_MODE_INHERIT
		move(delta)


## The camera has to move at the same moments as the target. Otherwise the target trembles on the screen.
func _moves_in_physics() -> bool:
	return is_instance_valid(target) and (target is PhysicsBody2D or target.is_physics_processing())


## One step. This goes by itself.
func move(delta: float) -> void:
	if is_instance_valid(target):
		var goal := _within_limits(target.global_position + _beside)
		if not _has_begun:
			_has_begun = true
			_place = goal
			_seen = goal
			_lead = Vector2.ZERO
		if goal.distance_to(_seen) > JUMP:
			_seen = goal
		var speed := (goal - _seen) / delta if delta > 0.0 else Vector2.ZERO
		if smooth > 0.0:
			# The exact answer for a target that moves in a straight line, so it is the same at every frame rate.
			var behind := speed * smooth
			_place = goal - behind + (_place - _seen + behind) * exp(-delta / smooth)
		else:
			_place = goal
		_lead = (speed * ahead).lerp(_lead, exp(-delta / 0.4)) # Slowly, because the target can turn at once.
		_seen = goal
		global_position = _within_limits(_place + _lead)
	_shake.seconds = shake_seconds
	var moved := _shake.step(delta) * shake_size
	offset += Vector2(moved.x, moved.y) - _shaken
	_shaken = Vector2(moved.x, moved.y)


## Behind a limit the picture stands still. The camera has to as well, or it comes back too late.
func _within_limits(place: Vector2) -> Vector2:
	if not limit_enabled or anchor_mode != ANCHOR_MODE_DRAG_CENTER:
		return place
	var half := get_viewport_rect().size / zoom / 2.0
	var from := Vector2(limit_left, limit_top) + half
	var to := Vector2(limit_right, limit_bottom) - half
	return Vector2(
		clampf(place.x, from.x, to.x) if from.x <= to.x else (from.x + to.x) / 2.0,
		clampf(place.y, from.y, to.y) if from.y <= to.y else (from.y + to.y) / 2.0)
