class_name BcCamera3D
extends Camera3D
## A camera behind a character: it follows smoothly, looks ahead, stays out of walls and can shake. See docs/gameplay.md.

## What it follows. Empty: its parent.
@export var target: Node3D
@export var distance := 5.0
## It looks at this many meters above the target.
@export var height := 1.5
## The direction it looks in, in degrees. 0: to -z. Change it with the mouse or a stick.
@export var yaw := 0.0
## How far it looks up, in degrees. Below 0: down.
@export_range(-89.0, 89.0) var pitch := -20.0
## About so many seconds it stays behind. 0: not at all.
@export_range(0.0, 2.0) var smooth := 0.12
## It looks where the target will be in so many seconds. 0: at the target itself.
@export_range(0.0, 2.0) var ahead := 0.0
## It turns to where the target goes, in about so many seconds, as for a car. 0: only when you change yaw.
@export_range(0.0, 10.0) var turn_behind := 0.0
## What it doesn't go through. 0: it goes through everything.
@export_flags_3d_physics var walls := 1
## This far it stays from a wall.
@export var wall_distance := 0.25
## How far the strongest shaking turns it, in degrees.
@export var shake_angle := 4.0
## Seconds from the strongest shaking to none.
@export var shake_seconds := 0.8

const JUMP := 5.0 # Further than this in one step isn't walking, so it doesn't look ahead of that.

var _shake := BcShake.new()
var _place := Vector3.ZERO # What it looks at, without looking ahead.
var _lead := Vector3.ZERO
var _seen := Vector3.ZERO
var _away := 0.0 # How far it is from there now.
var _has_begun := false
var _followed: Node3D
var _bodies: Array[RID] = [] # Of the target: the camera isn't behind those.


func _init() -> void:
	process_priority = 100 # After what moves.
	process_physics_priority = 100


func _ready() -> void:
	if not target and get_parent() is Node3D:
		target = get_parent()
	top_level = true


## Goes to the target at once, for example when it jumped to another place.
func snap() -> void:
	_has_begun = false


## strength: 0.2 for a light hit, 1 for an explosion nearby. Several add up.
func shake(strength := 0.5) -> void:
	_shake.add(strength)


## For BcSave: after loading it is at the target at once.
func save_state() -> Dictionary:
	return {"yaw": yaw, "pitch": pitch, "distance": distance}


func load_state(state: Dictionary) -> void:
	yaw = state.get("yaw", yaw)
	pitch = state.get("pitch", pitch)
	distance = state.get("distance", distance)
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
	return is_instance_valid(target) and (target is PhysicsBody3D or target.is_physics_processing())


## One step. This goes by itself.
func move(delta: float) -> void:
	if not is_instance_valid(target):
		return
	var is_first := not _has_begun
	var goal := target.global_position + Vector3.UP * height
	if is_first:
		_has_begun = true
		_place = goal
		_seen = goal
		_lead = Vector3.ZERO
	if is_first or target != _followed:
		_followed = target
		_bodies = _bodies_of(target)
	if goal.distance_to(_seen) > JUMP:
		_seen = goal
	var speed := (goal - _seen) / delta if delta > 0.0 else Vector3.ZERO
	if smooth > 0.0:
		# The exact answer for a target that moves in a straight line, so it is the same at every frame rate.
		var behind := speed * smooth
		_place = goal - behind + (_place - _seen + behind) * exp(-delta / smooth)
	else:
		_place = goal
	_lead = (speed * ahead).lerp(_lead, exp(-delta / 0.4)) # Slowly, because the target can turn at once.
	_seen = goal
	if turn_behind > 0.0 and Vector2(speed.x, speed.z).length() > 0.5:
		yaw += rad_to_deg(angle_difference(deg_to_rad(yaw), atan2(-speed.x, -speed.z))) * (1.0 - exp(-delta / turn_behind))
	var look := Basis.from_euler(Vector3(deg_to_rad(clampf(pitch, -89.0, 89.0)), deg_to_rad(yaw), 0.0))
	var middle := _place + _lead
	var free := _free_way(goal, middle, look.z)
	middle = goal + (middle - goal) * free.x
	# In at once, so that it never shows the inside of a wall. Out again slowly.
	_away = free.y if is_first or free.y < _away else lerpf(free.y, _away, exp(-delta / 0.25))
	_shake.seconds = shake_seconds
	var turned := _shake.step(delta) * deg_to_rad(shake_angle)
	global_transform = Transform3D(look * Basis.from_euler(turned), middle + look.z * _away)
	if is_first:
		reset_physics_interpolation()


## How much of the way from the target to what it looks at is free, and how many meters behind that.
func _free_way(goal: Vector3, middle: Vector3, back: Vector3) -> Vector2:
	if walls == 0:
		return Vector2(1.0, distance)
	var ball := SphereShape3D.new()
	ball.radius = wall_distance
	var question := PhysicsShapeQueryParameters3D.new()
	question.shape = ball
	question.collision_mask = walls
	question.exclude = _bodies
	var space := get_world_3d().direct_space_state
	question.transform.origin = goal
	question.motion = middle - goal
	var aside := space.cast_motion(question)[0] if question.motion.length_squared() > 0.0001 else 1.0
	question.transform.origin = goal + question.motion * aside
	question.motion = back * distance
	return Vector2(aside, space.cast_motion(question)[0] * distance)


static func _bodies_of(node: Node) -> Array[RID]:
	var found: Array[RID] = []
	if node is CollisionObject3D:
		found.append((node as CollisionObject3D).get_rid())
	for child in node.find_children("*", "CollisionObject3D", true, false):
		found.append((child as CollisionObject3D).get_rid())
	return found
