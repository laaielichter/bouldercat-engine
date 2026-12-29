class_name Effects
extends Node3D
## Splashes, bumps and confetti. Only something to look at: the game goes on without it.

var _splashes: Array[CPUParticles3D] = []
var _bumps: Array[CPUParticles3D] = []
var _confetti: CPUParticles3D
var _next := {}


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	for i in 4:
		var drops := _burst(46, 1.1, Shapes.ball(0.09, 6, 3), Color(0.8, 0.93, 1.0))
		drops.direction = Vector3.UP
		drops.spread = 32.0
		drops.initial_velocity_min = 3.0
		drops.initial_velocity_max = 9.0
		drops.gravity = Vector3.DOWN * 14.0
		drops.emission_shape = CPUParticles3D.EMISSION_SHAPE_SPHERE
		drops.emission_sphere_radius = 0.45
		_splashes.append(drops)
	for i in 4:
		var stars := _burst(16, 0.45, Shapes.ball(0.09, 5, 3), Color(1.0, 0.85, 0.3))
		stars.direction = Vector3.UP
		stars.spread = 100.0
		stars.initial_velocity_min = 3.0
		stars.initial_velocity_max = 6.5
		stars.gravity = Vector3.DOWN * 5.0
		_bumps.append(stars)
	_confetti = _burst(140, 2.6, Shapes.plate(0.16, 0.1), Color.WHITE)
	var colors := Gradient.new()
	colors.interpolation_mode = Gradient.GRADIENT_INTERPOLATE_CONSTANT
	colors.offsets = PackedFloat32Array([0.0, 0.2, 0.4, 0.6, 0.8])
	colors.colors = PackedColorArray([Color(1.0, 0.3, 0.35), Color(1.0, 0.8, 0.2), Color(0.35, 0.85, 0.45), Color(0.3, 0.65, 1.0), Color(0.85, 0.45, 1.0)])
	_confetti.color_initial_ramp = colors
	_confetti.direction = Vector3.UP
	_confetti.spread = 40.0
	_confetti.initial_velocity_min = 5.0
	_confetti.initial_velocity_max = 11.0
	_confetti.gravity = Vector3.DOWN * 5.0
	_confetti.damping_min = 1.5
	_confetti.damping_max = 3.0
	_confetti.angle_max = 360.0
	_confetti.angular_velocity_min = -500.0
	_confetti.angular_velocity_max = 500.0


func splash(place: Vector3) -> void:
	_start(_splashes, place)


func bump(place: Vector3) -> void:
	_start(_bumps, place)


func cheer(place: Vector3) -> void:
	_confetti.position = place + Vector3.UP
	_confetti.restart()


# The one that was used longest ago.
func _start(all: Array[CPUParticles3D], place: Vector3) -> void:
	var number: int = _next.get(all[0], 0)
	_next[all[0]] = (number + 1) % all.size()
	all[number].position = place
	all[number].restart()


func _burst(amount: int, seconds: float, mesh: Mesh, color: Color) -> CPUParticles3D:
	var burst := CPUParticles3D.new()
	burst.emitting = false
	burst.one_shot = true
	burst.explosiveness = 0.95
	burst.amount = amount
	burst.lifetime = seconds
	burst.mesh = Shapes.join([[mesh, Transform3D.IDENTITY, color]], _bright())
	burst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var gets_smaller := Curve.new()
	gets_smaller.add_point(Vector2(0, 1))
	gets_smaller.add_point(Vector2(1, 0))
	burst.scale_amount_curve = gets_smaller
	burst.scale_amount_min = 0.6
	burst.scale_amount_max = 1.5
	add_child(burst)
	return burst


static func _bright() -> StandardMaterial3D:
	var look := Shapes.paint(0.3)
	look.emission_enabled = true
	look.emission = Color(0.25, 0.25, 0.25)
	return look
