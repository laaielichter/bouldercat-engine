class_name Player
extends CharacterBody3D
## You: running, jumping, dashing and looking around. Below each number is what it does to how the game feels.

signal landed(speed: float)
signal hurt(from: Vector3)

const SPEED := 7.6
const PUSH := 75.0 # On the ground it stands or runs within a tenth of a second.
const PUSH_IN_AIR := 24.0
const GRAVITY := 21.0
const JUMP := 7.6 # 1.37 m high, so just onto the low walls.
const PAD := 14.0 # What a pad gives: 4.6 m.
const DASH := 19.0
const DASH_TIME := 0.16
const DASH_PAUSE := 1.1
const LATE := 0.1 # So long after an edge a jump still counts,
const EARLY := 0.12 # and so long before landing.
const EYES := 1.62
const TURN := 3.4 # Radians per second with a stick all the way. Halfway it is a quarter of that, for aiming.
const MOST := 100.0
const HEALS_AFTER := 4.0 # Seconds without a hit until health comes back, up to HEALS_TO.
const HEALS_TO := 40.0

## Radians for each pixel of the mouse.
var mouse := 0.0022
var yaw := 0.0
var pitch := 0.0
var health := MOST
var touch_move := Vector2.ZERO # From the fingers, see hud.gd.
var weapons := Weapons.new()
var camera := Camera3D.new()
var shake := BcShake.new()
var dash_left := 0.0
var since_hit := 100.0

var _dash_way := Vector3.ZERO
var _dash_pause := 0.0
var _late := 0.0
var _early := 0.0
var _fall := 0.0
var _dip := 0.0
var _turned := Vector2.ZERO
var _drawn := Vector2.ZERO


func _ready() -> void:
	collision_layer = 4
	collision_mask = 1 | 2
	floor_max_angle = deg_to_rad(50)
	floor_snap_length = 0.35
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.38
	capsule.height = 1.8
	shape.shape = capsule
	shape.position.y = 0.9
	add_child(shape)
	# The camera goes on its own, so that the mouse is felt at once and not in the next step of the physics.
	camera.top_level = true
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	camera.near = 0.05
	camera.far = 3000.0
	add_child(camera)
	camera.add_child(weapons)
	camera.make_current()


func place_at(where: Vector3, turned := 0.0) -> void:
	velocity = Vector3.UP # Off the floor for a moment. Otherwise it still knows how it stood in the game before.
	move_and_slide()
	position = where + Vector3.UP * 0.05
	velocity = Vector3.ZERO
	_late = 0.0
	_early = 0.0
	weapons.aiming = 0.0
	yaw = turned
	pitch = 0.0
	health = MOST
	since_hit = 100.0
	dash_left = 0.0
	_dash_pause = 0.0
	weapons.fill()
	reset_physics_interpolation()
	_process(1.0) # So that the first picture is right, also when the game stands still.


func eyes() -> Vector3:
	return position + Vector3.UP * EYES


func facing() -> Basis:
	return Basis.from_euler(Vector3(pitch, yaw, 0))


func looking() -> Vector3:
	return facing() * Vector3.FORWARD


func turn(by: Vector2) -> void:
	yaw = wrapf(yaw - by.x, -PI, PI)
	pitch = clampf(pitch - by.y, -1.5, 1.5)
	_turned += by


func hit(damage: float, from: Vector3) -> void:
	if health <= 0.0:
		return
	health = maxf(health - damage, 0.0)
	since_hit = 0.0
	shake.add(0.2 + damage * 0.008)
	hurt.emit(from)


## slow: from 0 to 1, how much a stick turns slower because it is nearly on a robot.
func step(delta: float, slow: float) -> void:
	var stick := Input.get_vector("look_left", "look_right", "look_up", "look_down")
	turn(stick * stick.length() * TURN * delta * Vector2(1.0, 0.7) * (1.0 - 0.55 * slow) * lerpf(1.0, 0.55, weapons.aiming))
	var wish := Input.get_vector("move_left", "move_right", "move_forward", "move_back") + touch_move
	var way := (Basis(Vector3.UP, yaw) * Vector3(wish.x, 0, wish.y)).limit_length(1.0)

	# The kick of a weapon goes up fast, and is yours to pull down again.
	var up := weapons.kick * minf(1.0, 18.0 * delta)
	weapons.kick -= up
	pitch = clampf(pitch + deg_to_rad(up), -1.5, 1.5)

	since_hit += delta
	if since_hit > HEALS_AFTER and health < HEALS_TO:
		health = minf(health + 12.0 * delta, HEALS_TO)

	_dash_pause -= delta
	if Input.is_action_just_pressed("dash") and _dash_pause <= 0.0:
		dash_left = DASH_TIME
		_dash_pause = DASH_PAUSE
		_dash_way = way.normalized() if way.length() > 0.1 else Basis(Vector3.UP, yaw) * Vector3.FORWARD
	_late = LATE if is_on_floor() else _late - delta
	_early = EARLY if Input.is_action_just_pressed("jump") else _early - delta

	if dash_left > 0.0:
		dash_left -= delta
		velocity = _dash_way * DASH
		if dash_left <= 0.0:
			velocity = _dash_way * SPEED
	else:
		var flat := Vector3(velocity.x, 0, velocity.z)
		var wanted := way * SPEED * lerpf(1.0, 0.6, weapons.aiming)
		var push := PUSH if is_on_floor() else PUSH_IN_AIR
		if not is_on_floor() and flat.length() > SPEED and way.dot(flat) > 0.0:
			push *= 0.3 # What a rocket or a pad gave you stays a while.
		flat = flat.move_toward(wanted, push * delta)
		velocity = Vector3(flat.x, velocity.y - GRAVITY * delta, flat.z)
	if _early > 0.0 and _late > 0.0:
		velocity.y = JUMP
		_early = 0.0
		_late = 0.0
		dash_left = 0.0
	_fall = velocity.y
	var was_on_floor := is_on_floor()
	move_and_slide()
	if is_on_floor() and not was_on_floor:
		_dip = clampf(-_fall * 0.014, 0.0, 0.2)
		landed.emit(-_fall)
	weapons.aiming = move_toward(weapons.aiming, float(Input.is_action_pressed("aim") and weapons.loading <= 0.0), delta * 7.0)


## Thrown up by a pad.
func fly() -> void:
	velocity.y = PAD
	_late = 0.0
	dash_left = 0.0


func _process(delta: float) -> void:
	var speed := Vector2(velocity.x, velocity.z).length()
	_dip = lerpf(_dip, 0.0, 1.0 - exp(-9.0 * delta))
	var hard := shake.step(delta)
	camera.position = get_global_transform_interpolated().origin + Vector3.UP * (EYES - _dip)
	camera.rotation = Vector3(pitch + hard.x * 0.06, yaw + hard.y * 0.06, hard.z * 0.05)
	var wide := (68.0 if get_window().size.x > get_window().size.y else 95.0) + (9.0 if dash_left > 0.0 else 0.0)
	camera.fov = lerpf(camera.fov, lerpf(wide, 46.0, weapons.aiming), 1.0 - exp(-16.0 * delta))
	_drawn = _drawn.lerp(_turned / maxf(delta, 0.001), 1.0 - exp(-12.0 * delta)).limit_length(8.0)
	_turned = Vector2.ZERO
	weapons.show_now(delta, speed, is_on_floor(), _drawn)
