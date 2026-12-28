class_name BcFloater
extends Node
## Lets a RigidBody3D float on a BcWater or a BcFlow. Make it a child of the body. See docs/open-worlds.md.

## A BcWater or a BcFlow. A flow takes the body along.
@export var water: Node3D
## Which part of the body is under water when it lies still. Above 1 it sinks.
@export_range(0.05, 2.0) var under := 0.5
## How much the water slows it down.
@export_range(0.0, 20.0) var drag := 2.0
## The box that floats, seen from the body. Without a size: the box around its collision shapes.
@export var box := AABB()

## Which part is under water now, from 0 to 1.
var wet := 0.0

var _body: RigidBody3D
var _before := PackedFloat32Array([-INF, -INF, -INF, -INF]) # The height of the water at each corner in the previous frame.


func _ready() -> void:
	_body = get_parent() as RigidBody3D
	if not _body:
		push_error("BcFloater '%s' has to be a child of a RigidBody3D." % name)
		set_physics_process(false)
		return
	if not box.has_volume():
		box = _box_of(_body)


static func _box_of(body: RigidBody3D) -> AABB:
	var found := AABB()
	var first := true
	for shape: Node in body.get_children():
		if shape is CollisionShape3D and (shape as CollisionShape3D).shape:
			var own := (shape as CollisionShape3D).transform * (shape as CollisionShape3D).shape.get_debug_mesh().get_aabb()
			found = own if first else found.merge(own)
			first = false
	return found


func _physics_process(delta: float) -> void:
	var sea := water as BcWater
	var flow := water as BcFlow
	if not sea and not flow or _body.freeze:
		return
	# Four columns below the corners. Each pushes up by how far it is under water, so the body tilts with the waves.
	var up := _body.global_basis.y.normalized()
	var tall := box.size.x * absf(_body.global_basis.x.normalized().y) + box.size.y * absf(up.y) + box.size.z * absf(_body.global_basis.z.normalized().y)
	var weight := _body.get_gravity() * _body.mass * _body.gravity_scale
	# Up and down it slows more, or it would bounce like a ball on every wave.
	var calm := maxf(drag, 2.0 * sqrt(_body.get_gravity().length() / maxf(under * tall, 0.01)))
	wet = 0.0
	const CORNERS: Array[Vector2] = [Vector2(-0.35, -0.35), Vector2(0.35, -0.35), Vector2(-0.35, 0.35), Vector2(0.35, 0.35)]
	for i in 4:
		var corner := CORNERS[i]
		var place := _body.global_transform * (box.get_center() + Vector3(box.size.x * corner.x, 0.0, box.size.z * corner.y))
		var height := sea.height_at(place.x, place.z) if sea else flow.height_at(place.x, place.z)
		var rise := (height - _before[i]) / delta if is_finite(height) and is_finite(_before[i]) else 0.0
		_before[i] = height
		var part := clampf((height - place.y) / maxf(tall, 0.001) + 0.5, 0.0, 1.0)
		if part <= 0.0:
			continue
		wet += part / 4.0
		var arm := place - _body.global_position
		var stream := flow.flow_at(place.x, place.z) if flow else Vector3.ZERO
		var speed := _body.linear_velocity - stream + _body.angular_velocity.cross(arm - _body.global_basis * _body.center_of_mass) - Vector3(0.0, clampf(rise, -10.0, 10.0), 0.0) # Against the water, which moves itself.
		_body.apply_force((-weight / under - speed * Vector3(drag, calm, drag) * _body.mass) * part / 4.0, arm)
