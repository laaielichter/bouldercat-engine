extends Node3D
## Find the lights in a land without an end. Ground, trees and stones exist only near the player; see docs/open-worlds.md.

const LIGHTS := 5
const START := Vector2(0.0, 0.0)
const WEATHER := ["fair", "cloudy", "rain", "fog", "snow", "clear"] # After each light that is found.

var found := 0
var _places: Array[Vector3] = []
var _lights: Array[Node3D] = []
var _best := INF
var _reward := 0.0

@onready var sky: BcSky = $Sky
@onready var ground: BcTerrain = $Ground
@onready var trees: BcScatter = $Trees
@onready var stones: BcScatter = $Stones
@onready var lights: BcWorld = $Lights
@onready var player: CharacterBody3D = $Player
@onready var hint: Label = $Hud/Hint


func _ready() -> void:
	add_to_group("agent")
	trees.mesh = tree(8)
	trees.far_mesh = tree(4)
	for world: BcWorld in [trees, stones, lights]:
		world.follow = [player]
	ground.follow = [player]
	# These get wet in rain, and white in snow.
	sky.outside = [ground.material, trees.mesh.surface_get_material(0), trees.far_mesh.surface_get_material(0), stones.mesh.surface_get_material(0)]
	# No trees where the player begins.
	trees.only = func(place: Vector3, _up: Vector3) -> bool: return Vector2(place.x, place.z).distance_to(START) > 12.0
	_places.resize(LIGHTS)
	_lights.resize(LIGHTS)
	start()


func start() -> void:
	found = 0
	_reward = 0.0
	sky.hour = 9.0
	sky.weather = WEATHER[0]
	player.position = ground.on_ground(Vector3(START.x, 0, START.y)) + Vector3.UP
	player.velocity = Vector3.ZERO
	# Each light is further along a winding way, the first one in front of the camera.
	var place := Vector3(START.x, 0, START.y)
	var direction := randf_range(-0.4, 0.4)
	for light in _lights:
		if is_instance_valid(light):
			light.queue_free()
	for i in LIGHTS:
		place += Vector3(sin(direction), 0, -cos(direction)) * 60.0
		direction += randf_range(-0.9, 0.9)
		_places[i] = ground.on_ground(place)
		_lights[i] = preload("res://light.tscn").instantiate()
		_lights[i].position = _places[i]
		lights.put(_lights[i]) # From now on it exists only when the player is near enough.
	_best = distance()


func distance() -> float:
	return 0.0 if found == LIGHTS else Vector2(_places[found].x - player.position.x, _places[found].z - player.position.z).length()


func _physics_process(_delta: float) -> void:
	if found < LIGHTS and distance() < 2.5:
		_lights[found].queue_free()
		found += 1
		sky.change_weather(WEATHER[found], 20.0)
		_reward += 10.0
		_best = distance()
	if distance() < _best:
		_reward += _best - distance()
		_best = distance()
	hint.text = "You found them all" if agent_done() else "Light %d of %d: %.0f m" % [found + 1, LIGHTS, distance()]


## A pine: a trunk with three cones on it. The colors are in its points, so it is drawn in one go.
static func tree(sides: int) -> ArrayMesh:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	# Width at the top and at the bottom, height, middle, color.
	for part: Array in [[0.18, 0.25, 1.6, 0.8, Color(0.33, 0.22, 0.14)], [0.3, 1.7, 2.4, 2.4, Color(0.12, 0.27, 0.13)], [0.2, 1.3, 2.0, 3.9, Color(0.15, 0.32, 0.15)], [0.0, 0.9, 1.8, 5.3, Color(0.19, 0.38, 0.18)]]:
		var cone := CylinderMesh.new()
		cone.top_radius = part[0]
		cone.bottom_radius = part[1]
		cone.height = part[2]
		cone.radial_segments = sides
		cone.rings = 0
		var own := cone.get_mesh_arrays()
		for index: int in own[Mesh.ARRAY_INDEX]:
			indices.append(index + points.size())
		for point: Vector3 in own[Mesh.ARRAY_VERTEX]:
			points.append(point + Vector3(0, part[3], 0))
			colors.append(part[4])
		normals.append_array(own[Mesh.ARRAY_NORMAL])
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	var made := ArrayMesh.new()
	made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var look := StandardMaterial3D.new()
	look.vertex_color_use_as_albedo = true
	look.vertex_color_is_srgb = true
	look.roughness = 1.0
	made.surface_set_material(0, look)
	return made


func agent_state() -> Dictionary:
	var to_light := Vector3.ZERO if found == LIGHTS else _places[found] - player.position
	return {"to_light": to_light, "found": found, "velocity": player.velocity, "on_floor": player.is_on_floor()}


func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward


func agent_done() -> bool:
	return found == LIGHTS


func agent_reset(_seed: int) -> void:
	start()
