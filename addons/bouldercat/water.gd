class_name BcWater
extends Node3D
## A sea or a lake with waves. The script knows the same waves as the picture, so things can float on them: see BcFloater.
## What Unreal's Water plugin does. See docs/open-worlds.md.
##
## The surface is at the height of this node. It has no end, unless area says so. Don't rotate or scale it.

const WAVES := 8

## The height of the waves from top to bottom, about. 0: flat.
@export var wave_height := 0.6:
	set(value):
		wave_height = value
		_changed = true
## The length of the longest waves in meters.
@export var wave_length := 18.0:
	set(value):
		wave_length = value
		_changed = true
## Where the waves go to, in degrees around y. 0 is to -z.
@export var wind_direction := 30.0:
	set(value):
		wind_direction = value
		_changed = true
@export var water_seed := 1:
	set(value):
		water_seed = value
		_changed = true
## How sharp the tops are.
@export_range(0.0, 1.0) var choppy := 0.7:
	set(value):
		choppy = value
		_changed = true
## Only water here, in x and z. Without a size: everywhere.
@export var area := Rect2():
	set(value):
		area = value
		_changed = true
## Empty: water.gdshader. Its colors and foam are parameters of this material.
@export var material: ShaderMaterial
## How far it is drawn.
@export var view_distance := 3000.0

## The moment of the waves in seconds. It stands still when the game is paused. Keep it in a saved game.
var time := 0.0

var _changed := true
var _ways := PackedVector2Array()
var _numbers := PackedFloat32Array()
var _heights := PackedFloat32Array()
var _speeds := PackedFloat32Array()
var _surface: MeshInstance3D


func _init() -> void:
	process_physics_priority = -95 # Before what floats on it.


func _ready() -> void:
	if not material:
		material = ShaderMaterial.new()
		material.shader = preload("res://addons/bouldercat/water.gdshader")
	_surface = MeshInstance3D.new()
	_surface.mesh = _rings()
	_surface.material_override = material
	_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_surface.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	add_child(_surface)


## The height of the water at x and z, in the world. -INF where there is none.
func height_at(x: float, z: float) -> float:
	if _changed:
		_prepare()
	var place := Vector2(x, z)
	var level := global_position.y if is_inside_tree() else position.y
	if area.has_area() and not area.has_point(place):
		return -INF
	# Waves also push water aside. So first find which water ends up here.
	var rest := place
	for attempt in 4:
		rest = place - _aside(rest)
	var height := level
	for i in WAVES:
		height += sin(_ways[i].dot(rest) * _numbers[i] - _speeds[i] * time) * _heights[i]
	return height


## How deep a place is under water. Below 0: above it.
func depth_of(place: Vector3) -> float:
	return height_at(place.x, place.z) - place.y


## Which way is up from the surface.
func normal_at(x: float, z: float) -> Vector3:
	if height_at(x, z) == -INF:
		return Vector3.UP
	var side := maxf(height_at(x - 0.25, z), -1e9) - maxf(height_at(x + 0.25, z), -1e9)
	var front := maxf(height_at(x, z - 0.25), -1e9) - maxf(height_at(x, z + 0.25), -1e9)
	return Vector3(side, 0.5, front).normalized() if absf(side) + absf(front) < 1e6 else Vector3.UP


## For BcSave.
func save_state() -> Dictionary:
	return {"time": time}


func _aside(rest: Vector2) -> Vector2:
	var sum := Vector2.ZERO
	for i in WAVES:
		sum += _ways[i] * cos(_ways[i].dot(rest) * _numbers[i] - _speeds[i] * time) * _heights[i] * choppy
	return sum


func _prepare() -> void:
	_changed = false
	_ways.clear()
	_numbers.clear()
	_heights.clear()
	_speeds.clear()
	var random := RandomNumberGenerator.new()
	random.seed = water_seed
	var length := maxf(wave_length, 0.1)
	var sum := 0.0
	for i in WAVES:
		var angle := deg_to_rad(wind_direction) + random.randf_range(-1.0, 1.0) * (0.25 + 0.1 * i)
		_ways.append(Vector2(-sin(angle), -cos(angle)))
		_numbers.append(TAU / length)
		_speeds.append(sqrt(9.8 * TAU / length)) # Long waves are faster, as in deep water.
		_heights.append(length)
		sum += length
		length *= random.randf_range(0.62, 0.76)
	for i in WAVES:
		_heights[i] *= wave_height * 0.5 / sum
	if material:
		var waves: Array[Vector4] = []
		for i in WAVES:
			waves.append(Vector4(_ways[i].x, _ways[i].y, _numbers[i], _heights[i]))
		material.set_shader_parameter(&"bc_waves", waves)
		material.set_shader_parameter(&"bc_speeds", _speeds)
		material.set_shader_parameter(&"choppy", choppy)
		material.set_shader_parameter(&"bc_area", Vector4(area.get_center().x, area.get_center().y, area.size.x * 0.5, area.size.y * 0.5) if area.has_area() else Vector4.ZERO)


## Rings around the camera, close together near by and wide apart far away.
func _rings() -> ArrayMesh:
	const SIDES := 128
	var points := PackedVector3Array([Vector3.ZERO])
	var indices := PackedInt32Array()
	var distance := 0.4
	while distance < view_distance * 1.05:
		for i in SIDES:
			points.append(Vector3(cos(TAU * i / SIDES), 0.0, sin(TAU * i / SIDES)) * distance)
		distance += maxf(0.4, distance * TAU / SIDES)
	for i in SIDES:
		indices.append_array([0, 1 + i, 1 + (i + 1) % SIDES])
	@warning_ignore("integer_division")
	for ring in points.size() / SIDES - 1:
		for i in SIDES:
			var a := 1 + ring * SIDES + i
			var b := 1 + ring * SIDES + (i + 1) % SIDES
			indices.append_array([a, a + SIDES, b, b, a + SIDES, b + SIDES])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = indices
	var made := ArrayMesh.new()
	made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	made.custom_aabb = AABB(Vector3(-view_distance, -100, -view_distance), Vector3(view_distance * 2, 200, view_distance * 2))
	return made


func _physics_process(delta: float) -> void:
	time += delta


func _process(_delta: float) -> void:
	if _changed:
		_prepare()
	material.set_shader_parameter(&"bc_time", time + Engine.get_physics_interpolation_fraction() / Engine.physics_ticks_per_second if can_process() else time)
	var camera := get_viewport().get_camera_3d()
	if camera:
		_surface.global_position = Vector3(snappedf(camera.global_position.x, 0.5), global_position.y, snappedf(camera.global_position.z, 0.5))
