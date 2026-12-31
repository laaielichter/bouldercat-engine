@tool
class_name BcSky
extends Node3D
## The sky, the light and the weather: a sun and a moon that move, clouds, fog, rain and snow. One node in place of a
## WorldEnvironment and a DirectionalLight3D. What Unreal's Sky Atmosphere and Ultra Dynamic Sky do. See docs/open-worlds.md.

## A stroke of lightning, so many meters away. The thunder comes meters / 340 seconds later.
signal lightning(meters: float)

const _Weathering := preload("weathering.gd")
const WEATHER := _Weathering.WEATHER
const NAMES := _Weathering.NAMES

## The time of day, from 0 to 24.
@export_range(0.0, 24.0, 0.01) var hour := 10.0:
	set(value):
		hour = fposmod(value, 24.0)
		_changed = true
## How many minutes a day takes. 0: time stands still.
@export var day_minutes := 0.0
## What the weather is when the game begins. In a game use change_weather(), which goes gradually.
@export_enum("clear", "fair", "cloudy", "fog", "rain", "storm", "snow") var weather := "fair":
	set(value):
		weather = value
		_air.begin(value)
		_changed = true
## In degrees: 0 the equator, 52 the north of Europe. The sun rises in the east, at +x; north is -z.
@export_range(-80.0, 80.0) var latitude := 45.0:
	set(value):
		latitude = value
		_changed = true
## -23 is the middle of winter, 23 of summer.
@export_range(-23.0, 23.0) var season := 12.0:
	set(value):
		season = value
		_changed = true
## Where the wind blows to, in degrees around y. 0 is to -z.
@export var wind_direction := 60.0
## How much brighter than real a night is, so that a player still sees something. 0: as dark as it gets.
@export_range(0.0, 3.0) var night_light := 1.0:
	set(value):
		night_light = value
		_changed = true
## Rays of light in the air. Only in Forward+, and it takes time on the graphics card.
@export var sun_rays := false:
	set(value):
		sun_rays = value
		_changed = true
@export var shadow_distance := 150.0
## No rain or snow below something solid to look at, such as a roof or a tree. Costs a small picture from above every 8 meters.
@export var dry_under_roofs := true
@export var sky_seed := 1
## The materials of what is outside. They become dark and shiny in rain, and get a layer of snow in snow.
@export var outside: Array[Material] = []

## How wet the ground is, from 0 to 1. It takes a minute of heavy rain, and a few minutes to dry.
var wet: float:
	get:
		return _air.wet
	set(value):
		_air.wet = value
## How much snow there is on the ground, from 0 to 1. It takes a minute and a half of heavy snow, and longer to melt.
var white: float:
	get:
		return _air.white
	set(value):
		_air.white = value
## The seconds that passed. The clouds and the lightning follow it.
var time: float:
	get:
		return _air.time
	set(value):
		_air.time = value

var sun: DirectionalLight3D
var moon: DirectionalLight3D
var environment: Environment

var _air := _Weathering.new()
var _changed := true
var _since := 0.0 # Seconds since the sky was drawn. What goes slowly by itself is shown ten times per second.
var _drift := Vector2.ZERO
var _material: ShaderMaterial
var _rain: GPUParticles3D
var _snow: GPUParticles3D
var _roofs: GPUParticlesCollisionHeightField3D
var _dry := {} # Of each wet material: how it is without rain.
var _own_snow := {}
var _cover: ShaderMaterial
var _warned := false


func _ready() -> void:
	_air.random.seed = sky_seed
	_material = ShaderMaterial.new()
	_material.shader = preload("res://addons/bouldercat/sky.gdshader")
	_material.set_shader_parameter(&"shapes", _Weathering.shapes(sky_seed))
	var sky := Sky.new()
	sky.sky_material = _material
	sky.radiance_size = Sky.RADIANCE_SIZE_256
	sky.process_mode = Sky.PROCESS_MODE_REALTIME
	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.tonemap_mode = Environment.TONE_MAPPER_AGX
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.fog_enabled = true
	environment.fog_sky_affect = 0.0
	# Not in Compatibility: at a lower resolution it draws stripes on the ground there, and phones have no time for it.
	environment.ssao_enabled = RenderingServer.get_current_rendering_method() == "forward_plus"
	environment.ssao_intensity = 1.5
	environment.glow_enabled = true
	environment.glow_bloom = 0.02
	var world := WorldEnvironment.new()
	world.environment = environment
	add_child(world, false, Node.INTERNAL_MODE_BACK)
	sun = _light()
	moon = _light()
	moon.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	_rain = _particles(3500, 1.1, _drop(), 18.0)
	_rain.collision_base_size = 2.0 # A drop falls 0.7 m between two looks, so it has to notice a roof in time.
	_rain.transform_align = GPUParticles3D.TRANSFORM_ALIGN_Z_BILLBOARD_Y_TO_VELOCITY # Aslant in the wind.
	_snow = _particles(12000, 7.0, _flake(), 14.0)
	if dry_under_roofs and not Engine.is_editor_hint():
		_roofs = GPUParticlesCollisionHeightField3D.new()
		_roofs.size = Vector3(60, 80, 60)
		_roofs.visible = false
		add_child(_roofs, false, Node.INTERNAL_MODE_BACK)
	_cover = ShaderMaterial.new()
	_cover.shader = preload("res://addons/bouldercat/snow_cover.gdshader")
	# A grain of snow that nobody sees. With it the shader is built now, and not at the first snow in the middle of the game.
	var grain := MeshInstance3D.new()
	grain.mesh = QuadMesh.new()
	grain.scale = Vector3.ONE * 0.0001
	grain.material_override = _cover
	add_child(grain, false, Node.INTERNAL_MODE_BACK)
	_apply()


## Lets the weather change gradually, for example change_weather("storm", 30.0).
func change_weather(to: String, seconds := 20.0) -> void:
	_air.change(to, seconds)
	_changed = true


## One number of the weather as it is now: clouds, heavy, fog, rain, snow (0 to 1) or wind (meters per second).
func now(name: String) -> float:
	return _air.now(name)


## Which way the sun is, seen from the ground. Its y is below 0 at night.
func to_sun() -> Vector3:
	return _Weathering.way_to_sun(hour, season, latitude)


## The wind as a vector, for things that move along.
func wind() -> Vector3:
	return Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(wind_direction)) * now("wind")


## Everything to put in a saved game. Give it back to load_state().
func save_state() -> Dictionary:
	var state := _air.save_state()
	state.merge({"hour": hour, "drift": [_drift.x, _drift.y]})
	return state


func load_state(saved: Dictionary) -> void:
	hour = saved.hour
	_drift = Vector2(saved.drift[0], saved.drift[1])
	_air.load_state(saved)
	_apply()


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		if _changed:
			_apply()
		return
	var by_the_game := _changed
	if day_minutes > 0.0:
		hour += delta * 24.0 / (day_minutes * 60.0)
	_changed = by_the_game
	var flashed := _air.flash > 0.0
	var meters := _air.step(delta)
	if meters > 0.0:
		lightning.emit(meters)
	if flashed or meters > 0.0:
		_changed = true
	var numbers := _air.numbers()
	_drift -= Vector2(wind().x, wind().z) * delta * 0.0022 # Clouds are high: the wind there is stronger, but looks slow.
	_since += delta
	if _changed or _since >= 0.1:
		_apply()
	_follow(numbers)
	_show_on_ground()


# Works out every color from the height of the sun and the weather. The numbers are chosen by eye.
func _apply() -> void:
	if environment == null:
		return
	_changed = false
	_since = 0.0
	var numbers := _air.numbers()
	var clouds := numbers[0]
	var way := to_sun()
	var moon_way := _Weathering.way_to_sun(hour + 12.0, -season * 0.5, latitude)
	var c := _air.colors(way.y, night_light)
	var through := (1.0 - c.closed * 0.94) * (1.0 - clouds * 0.12) * (1.0 - c.mist * 0.75)
	_light_up(sun, way, c.sunlight, 1.55 * c.strength * through, true)
	_light_up(moon, moon_way, Vector3(0.6, 0.72, 1.0), 0.34 * night_light * c.night * smoothstep(0.02, 0.25, moon_way.y) * through, false)

	_material.set_shader_parameter(&"top", c.top)
	_material.set_shader_parameter(&"side", c.side)
	_material.set_shader_parameter(&"glow", c.glow)
	_material.set_shader_parameter(&"below", c.side * 0.35)
	_material.set_shader_parameter(&"sun_way", way)
	_material.set_shader_parameter(&"moon_way", moon_way)
	_material.set_shader_parameter(&"sun_color", c.sunlight * c.strength * (1.0 - c.closed) * (1.0 - c.mist * 0.9))
	_material.set_shader_parameter(&"cloud_light", (c.sunlight * c.strength * lerpf(1.15, 0.5, c.closed) + c.side * 0.35 + c.glow * 0.35) if c.closed < 1.0 else c.grey * 1.7)
	_material.set_shader_parameter(&"cloud_shade", (c.top * 0.55 + c.side * 0.45).lerp(c.grey, 0.5) * lerpf(0.95, 0.55, numbers[1]))
	_material.set_shader_parameter(&"stars", c.night * (1.0 - c.closed) * (1.0 - c.mist))
	_material.set_shader_parameter(&"turn", hour * TAU / 24.0)
	_material.set_shader_parameter(&"cover", clouds)
	_material.set_shader_parameter(&"heavy", numbers[1])
	_material.set_shader_parameter(&"drift", _drift)
	_material.set_shader_parameter(&"flash", _air.flash)

	var air := c.haze + c.glow * 0.18
	environment.fog_light_color = _Weathering.to_color(air)
	environment.fog_light_energy = 1.0
	environment.fog_sun_scatter = 0.12 * c.strength * through
	environment.fog_density = 0.0006 + 0.0016 * clouds * clouds + 0.03 * pow(numbers[2], 2.0) + 0.003 * numbers[3] + 0.006 * numbers[4]
	environment.fog_aerial_perspective = 0.35 * (1.0 - c.mist)
	environment.fog_sky_affect = c.mist * 0.9
	environment.ambient_light_energy = lerpf(2.2, 1.0, c.day) + _air.flash
	# Eyes get used to the dark. Worked out from the light there is, so it costs nothing and is the same in every renderer.
	var bright := 1.1 * c.strength * through + 0.5 * (c.side.y + c.top.y) + moon.light_energy * float(moon.visible)
	environment.tonemap_exposure = clampf(pow(0.9 / maxf(bright, 0.01), 0.42), 1.0, 1.0 + 1.8 * night_light)
	environment.volumetric_fog_enabled = sun_rays and RenderingServer.get_current_rendering_method() == "forward_plus"
	environment.volumetric_fog_density = 0.004 + 0.02 * numbers[2]
	environment.volumetric_fog_albedo = Color(0.9, 0.93, 1.0)
	environment.volumetric_fog_anisotropy = 0.7


func _light() -> DirectionalLight3D:
	var result := DirectionalLight3D.new()
	result.directional_shadow_max_distance = shadow_distance
	result.directional_shadow_blend_splits = true
	add_child(result, false, Node.INTERNAL_MODE_BACK)
	return result


func _light_up(light: DirectionalLight3D, way: Vector3, color: Vector3, energy: float, is_sun: bool) -> void:
	light.visible = energy > 0.002
	light.light_color = _Weathering.to_color(color)
	light.light_energy = energy + (_air.flash * 1.5 if is_sun and light.visible else 0.0)
	light.shadow_enabled = energy > 0.03
	light.light_angular_distance = 0.5
	if light.visible:
		light.basis = Basis.looking_at(-way, Vector3.UP if absf(way.y) < 0.99 else Vector3.RIGHT)


func _particles(amount: int, seconds: float, mesh: Mesh, wide: float) -> GPUParticles3D:
	var result := GPUParticles3D.new()
	result.amount = amount
	result.lifetime = seconds
	result.preprocess = seconds
	result.use_fixed_seed = true
	result.seed = sky_seed
	result.emitting = false
	result.visible = false
	result.draw_pass_1 = mesh
	result.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	result.visibility_aabb = AABB(Vector3(-40, -40, -40), Vector3(80, 80, 80))
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	process.emission_box_extents = Vector3(wide, 1, wide)
	process.spread = 2.0
	process.gravity = Vector3.ZERO
	process.collision_mode = ParticleProcessMaterial.COLLISION_HIDE_ON_CONTACT if dry_under_roofs else ParticleProcessMaterial.COLLISION_DISABLED
	result.process_material = process
	add_child(result, false, Node.INTERNAL_MODE_BACK)
	return result


func _drop() -> Mesh:
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.018, 0.75)
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.albedo_color = Color(0.8, 0.87, 0.95, 0.28)
	look.disable_receive_shadows = true
	look.cull_mode = BaseMaterial3D.CULL_DISABLED
	mesh.material = look
	return mesh


func _flake() -> Mesh:
	var mesh := QuadMesh.new()
	mesh.size = Vector2(0.09, 0.09)
	var round := GradientTexture2D.new()
	round.width = 32
	round.height = 32
	round.fill = GradientTexture2D.FILL_RADIAL
	round.fill_from = Vector2(0.5, 0.5)
	round.fill_to = Vector2(0.95, 0.5)
	round.gradient = Gradient.new()
	round.gradient.offsets = PackedFloat32Array([0.0, 0.4, 1.0])
	round.gradient.colors = PackedColorArray([Color.WHITE, Color(1, 1, 1, 0.8), Color(1, 1, 1, 0)])
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	look.billboard_mode = BaseMaterial3D.BILLBOARD_ENABLED
	look.albedo_texture = round
	mesh.material = look
	return mesh


# Rain and snow fall only around the camera.
func _follow(numbers: PackedFloat32Array) -> void:
	var camera := get_viewport().get_camera_3d()
	if camera == null:
		return
	if _roofs:
		_roofs.visible = numbers[3] > 0.02 or numbers[4] > 0.02
		# In steps, because it is drawn again after each. Not follow_camera_enabled: that hangs far from the origin in Godot 4.8.
		var place := camera.global_position.snapped(Vector3(8, 8, 8))
		if _roofs.global_position != place:
			_roofs.global_position = place
	var blown := wind()
	var light := clampf(to_sun().y * 2.0 + 0.35, 0.12, 1.0)
	for kind: Array in [[_rain, numbers[3], Vector3(blown.x * 0.5, -21.0, blown.z * 0.5), 18.0], [_snow, numbers[4], Vector3(blown.x * 0.6, -2.4, blown.z * 0.6), 8.0]]:
		var particles: GPUParticles3D = kind[0]
		var much: float = kind[1]
		if particles.visible != (much > 0.02):
			particles.visible = not particles.visible
			particles.emitting = particles.visible
			if particles.visible:
				particles.restart(true) # So that the air is full of it at once.
		if not particles.visible:
			continue
		particles.amount_ratio = clampf(much, 0.02, 1.0)
		var speed: Vector3 = kind[2]
		# It starts above and against the wind, so that it passes the camera halfway.
		particles.global_position = camera.global_position - Vector3(speed.x, 0.0, speed.z) * particles.lifetime * 0.5 + Vector3.UP * float(kind[3])
		var process: ParticleProcessMaterial = particles.process_material
		process.direction = speed.normalized()
		process.initial_velocity_min = speed.length() * 0.92
		process.initial_velocity_max = speed.length() * 1.08
		if particles == _snow:
			process.scale_min = 0.6
			process.scale_max = 1.3
			process.turbulence_enabled = true
			process.turbulence_noise_strength = 0.6
			process.turbulence_influence_min = 0.02
			process.turbulence_influence_max = 0.06
		var look: StandardMaterial3D = (particles.draw_pass_1 as QuadMesh).material
		look.albedo_color = Color(0.8 * light, 0.87 * light, 0.95 * light, 0.28) if particles == _rain else Color(light, light, light, 0.95)


func _show_on_ground() -> void:
	_cover.set_shader_parameter(&"white", white)
	for material in outside:
		if material == null:
			if not _warned:
				_warned = true
				push_warning("There is an empty place in `outside` of %s: that material didn't exist yet. Set `outside` later." % name)
			continue
		if material is ShaderMaterial:
			material.set_shader_parameter(&"wet", wet) # Such as ground.gdshader. Others don't mind.
			material.set_shader_parameter(&"wind", wind())
			if material not in _own_snow:
				_own_snow[material] = material.shader != null and material.shader.get_shader_uniform_list().any(func(about: Dictionary) -> bool: return about.name == "white")
			if _own_snow[material]: # Such as leaves.gdshader: what moves takes its snow along.
				material.set_shader_parameter(&"white", white)
				continue
		if white > 0.0 and material.next_pass == null:
			material.next_pass = _cover
		elif white == 0.0 and material.next_pass == _cover:
			material.next_pass = null
		if material is not BaseMaterial3D:
			continue
		if material not in _dry:
			if wet == 0.0:
				continue
			_dry[material] = [material.roughness, material.albedo_color]
		var dry: Array = _dry[material]
		material.roughness = lerpf(dry[0], minf(dry[0], 0.55), wet)
		material.albedo_color = Color(dry[1]).darkened(0.35 * wet)
