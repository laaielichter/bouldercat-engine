@tool
class_name BcSky
extends Node3D
## The sky, the light and the weather: a sun and a moon that move, clouds, fog, rain and snow. One node in place of a
## WorldEnvironment and a DirectionalLight3D. What Unreal's Sky Atmosphere and Ultra Dynamic Sky do. See docs/open-worlds.md.

## A stroke of lightning, so many meters away. The thunder comes meters / 340 seconds later.
signal lightning(meters: float)

## Of each kind of weather: clouds, heavy (how dark they are), fog, rain, snow and wind in meters per second.
const WEATHER := {
	"clear": [0.12, 0.0, 0.0, 0.0, 0.0, 2.0],
	"fair": [0.42, 0.0, 0.0, 0.0, 0.0, 4.0],
	"cloudy": [0.85, 0.35, 0.08, 0.0, 0.0, 6.0],
	"fog": [0.6, 0.1, 1.0, 0.0, 0.0, 1.0],
	"rain": [0.95, 0.75, 0.25, 0.6, 0.0, 7.0],
	"storm": [1.0, 1.0, 0.35, 1.0, 0.0, 16.0],
	"snow": [0.95, 0.3, 0.4, 0.0, 0.8, 3.0],
}
const NAMES := ["clouds", "heavy", "fog", "rain", "snow", "wind"]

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
		_from = _numbers_of(value)
		_to = _from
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
var wet := 0.0
## How much snow there is on the ground, from 0 to 1. It takes a minute and a half of heavy snow, and longer to melt.
var white := 0.0
## The seconds that passed. The clouds and the lightning follow it.
var time := 0.0

var sun: DirectionalLight3D
var moon: DirectionalLight3D
var environment: Environment

var _from := _numbers_of("fair")
var _to := _numbers_of("fair")
var _way := 1.0 # From one weather to the next, 0 to 1.
var _seconds := 1.0
var _changed := true
var _since := 0.0 # Seconds since the sky was drawn. What goes slowly by itself is shown ten times per second.
var _drift := Vector2.ZERO
var _material: ShaderMaterial
var _rain: GPUParticles3D
var _snow: GPUParticles3D
var _roofs: GPUParticlesCollisionHeightField3D
var _dry := {} # Of each wet material: how it is without rain.
var _cover: ShaderMaterial
var _warned := false
var _random := RandomNumberGenerator.new()
var _next_flash := INF
var _flash := 0.0


static func _numbers_of(name: String) -> PackedFloat32Array:
	return PackedFloat32Array(WEATHER.get(name, WEATHER.fair))


func _ready() -> void:
	_random.seed = sky_seed
	_material = ShaderMaterial.new()
	_material.shader = preload("res://addons/bouldercat/sky.gdshader")
	_material.set_shader_parameter(&"shapes", _shapes())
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
	environment.ssao_enabled = true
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
	if to not in WEATHER:
		push_error("There is no weather '%s'. There are: %s." % [to, ", ".join(WEATHER.keys())])
		return
	_from = _now()
	_to = _numbers_of(to)
	_way = 0.0 if seconds > 0.0 else 1.0
	_seconds = maxf(seconds, 0.001)
	_changed = true


## One number of the weather as it is now: clouds, heavy, fog, rain, snow (0 to 1) or wind (meters per second).
func now(name: String) -> float:
	return _now()[NAMES.find(name)] if name in NAMES else 0.0


## Which way the sun is, seen from the ground. Its y is below 0 at night.
func to_sun() -> Vector3:
	return _way_to(hour, season)


## The wind as a vector, for things that move along.
func wind() -> Vector3:
	return Vector3.FORWARD.rotated(Vector3.UP, deg_to_rad(wind_direction)) * now("wind")


## Everything to put in a saved game. Give it back to load_state().
func save_state() -> Dictionary:
	return {"hour": hour, "time": time, "wet": wet, "white": white, "from": Array(_from), "to": Array(_to), "way": _way, "seconds": _seconds, "drift": [_drift.x, _drift.y], "random": str(_random.state), "next_flash": _next_flash if is_finite(_next_flash) else -1.0}


func load_state(saved: Dictionary) -> void:
	hour = saved.hour
	time = saved.time
	wet = saved.wet
	white = saved.white
	_from = PackedFloat32Array(saved.from)
	_to = PackedFloat32Array(saved.to)
	_way = saved.way
	_seconds = saved.seconds
	_drift = Vector2(saved.drift[0], saved.drift[1])
	_random.state = int(saved.random)
	_next_flash = saved.next_flash if saved.next_flash >= 0.0 else INF
	_apply()


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		if _changed:
			_apply()
		return
	time += delta
	var by_the_game := _changed
	if day_minutes > 0.0:
		hour += delta * 24.0 / (day_minutes * 60.0)
	_changed = by_the_game
	_way = minf(1.0, _way + delta / _seconds)
	var numbers := _now()
	_drift -= Vector2(wind().x, wind().z) * delta * 0.0022 # Clouds are high: the wind there is stronger, but looks slow.
	_since += delta
	wet = clampf(wet + delta * (numbers[3] / 40.0 if numbers[3] > 0.02 else -1.0 / 180.0), 0.0, 1.0)
	white = clampf(white + delta * (numbers[4] / 90.0 if numbers[4] > 0.02 else -1.0 / 120.0), 0.0, 1.0)
	_strike(delta, numbers[1] * numbers[3])
	if _changed or _since >= 0.1:
		_apply()
	_follow(numbers)
	_show_on_ground()


func _now() -> PackedFloat32Array:
	var result := _to.duplicate()
	if _way < 1.0:
		var way := smoothstep(0.0, 1.0, _way)
		for i in result.size():
			result[i] = lerpf(_from[i], _to[i], way)
	return result


func _way_to(at: float, tilt: float) -> Vector3:
	var turned := (at - 12.0) * TAU / 24.0
	var high := deg_to_rad(latitude)
	var low := deg_to_rad(tilt)
	var up := sin(high) * sin(low) + cos(high) * cos(low) * cos(turned)
	var north := cos(high) * sin(low) - sin(high) * cos(low) * cos(turned)
	return Vector3(-cos(low) * sin(turned), up, -north).normalized()


# Works out every color from the height of the sun and the weather. The numbers are chosen by eye.
func _apply() -> void:
	if environment == null:
		return
	_changed = false
	_since = 0.0
	var numbers := _now()
	var clouds := numbers[0]
	var closed := smoothstep(0.55, 1.0, clouds) # Whether the sun still comes through.
	var way := to_sun()
	var moon_way := _way_to(hour + 12.0, -season * 0.5)
	var day := smoothstep(-0.06, 0.32, way.y)
	var night := 1.0 - smoothstep(-0.22, 0.02, way.y)
	var low := exp(-pow((way.y - 0.02) / 0.15, 2.0)) # Sunrise and sunset.
	var dark := 0.018 * (0.4 + night_light)

	var top := Vector3(0.09, 0.23, 0.58).lerp(Vector3(0.1, 0.13, 0.3), low * (1.0 - day * 0.5)) * maxf(day, low * 0.55) + Vector3(0.35, 0.5, 1.0) * dark * 0.7
	var side := Vector3(0.52, 0.7, 0.92).lerp(Vector3(0.5, 0.36, 0.42), low * (1.0 - day * 0.6)) * maxf(day, low * 0.7) + Vector3(0.45, 0.6, 1.0) * dark * 1.8
	var glow := Vector3(1.5, 0.55, 0.16) * low * (1.0 - closed)
	var grey := (Vector3(0.4, 0.44, 0.5) * maxf(day, low * 0.3) + Vector3(0.5, 0.6, 0.9) * dark) * lerpf(1.0, 0.42, numbers[1])
	top = top.lerp(grey * 0.8, closed)
	side = side.lerp(grey, closed * 0.92)
	var mist := smoothstep(0.0, 1.0, numbers[2])
	var haze := side.lerp(grey * 1.1 + side * 0.3, mist * 0.7)
	side = side.lerp(haze, mist)
	top = top.lerp(haze, mist * 0.85)

	var warm := smoothstep(0.0, 0.42, way.y)
	var sunlight := Vector3(1.0, 0.36, 0.1).lerp(Vector3(1.0, 0.78, 0.52), smoothstep(0.0, 0.16, way.y)).lerp(Vector3(1.0, 0.95, 0.87), warm)
	var through := (1.0 - closed * 0.94) * (1.0 - clouds * 0.12) * (1.0 - mist * 0.75)
	var strength := smoothstep(-0.03, 0.12, way.y)
	_light_up(sun, way, sunlight, 1.55 * strength * through, true)
	_light_up(moon, moon_way, Vector3(0.6, 0.72, 1.0), 0.34 * night_light * night * smoothstep(0.02, 0.25, moon_way.y) * through, false)

	_material.set_shader_parameter(&"top", top)
	_material.set_shader_parameter(&"side", side)
	_material.set_shader_parameter(&"glow", glow)
	_material.set_shader_parameter(&"below", side * 0.35)
	_material.set_shader_parameter(&"sun_way", way)
	_material.set_shader_parameter(&"moon_way", moon_way)
	_material.set_shader_parameter(&"sun_color", sunlight * strength * (1.0 - closed) * (1.0 - mist * 0.9))
	_material.set_shader_parameter(&"cloud_light", (sunlight * strength * lerpf(1.15, 0.5, closed) + side * 0.35 + glow * 0.35) if closed < 1.0 else grey * 1.7)
	_material.set_shader_parameter(&"cloud_shade", (top * 0.55 + side * 0.45).lerp(grey, 0.5) * lerpf(0.95, 0.55, numbers[1]))
	_material.set_shader_parameter(&"stars", night * (1.0 - closed) * (1.0 - mist))
	_material.set_shader_parameter(&"turn", hour * TAU / 24.0)
	_material.set_shader_parameter(&"cover", clouds)
	_material.set_shader_parameter(&"heavy", numbers[1])
	_material.set_shader_parameter(&"drift", _drift)
	_material.set_shader_parameter(&"flash", _flash)

	var air := haze + glow * 0.18
	environment.fog_light_color = _to_color(air)
	environment.fog_light_energy = 1.0
	environment.fog_sun_scatter = 0.12 * strength * through
	environment.fog_density = 0.0006 + 0.0016 * clouds * clouds + 0.03 * pow(numbers[2], 2.0) + 0.003 * numbers[3] + 0.006 * numbers[4]
	environment.fog_aerial_perspective = 0.35 * (1.0 - mist)
	environment.fog_sky_affect = mist * 0.9
	environment.ambient_light_energy = lerpf(2.2, 1.0, day) + _flash
	# Eyes get used to the dark. Worked out from the light there is, so it costs nothing and is the same in every renderer.
	var bright := 1.1 * strength * through + 0.5 * (side.y + top.y) + moon.light_energy * float(moon.visible)
	environment.tonemap_exposure = clampf(pow(0.9 / maxf(bright, 0.01), 0.42), 1.0, 1.0 + 1.8 * night_light)
	environment.volumetric_fog_enabled = sun_rays and RenderingServer.get_current_rendering_method() == "forward_plus"
	environment.volumetric_fog_density = 0.004 + 0.02 * numbers[2]
	environment.volumetric_fog_albedo = Color(0.9, 0.93, 1.0)
	environment.volumetric_fog_anisotropy = 0.7


func _to_color(linear: Vector3) -> Color:
	return Color(linear.x, linear.y, linear.z).linear_to_srgb()


func _light() -> DirectionalLight3D:
	var result := DirectionalLight3D.new()
	result.directional_shadow_max_distance = shadow_distance
	result.directional_shadow_blend_splits = true
	add_child(result, false, Node.INTERNAL_MODE_BACK)
	return result


func _light_up(light: DirectionalLight3D, way: Vector3, color: Vector3, energy: float, is_sun: bool) -> void:
	light.visible = energy > 0.002
	light.light_color = _to_color(color)
	light.light_energy = energy + (_flash * 1.5 if is_sun and light.visible else 0.0)
	light.shadow_enabled = energy > 0.03
	light.light_angular_distance = 0.5
	if light.visible:
		light.basis = Basis.looking_at(-way, Vector3.UP if absf(way.y) < 0.99 else Vector3.RIGHT)


# A picture of noise that fits to itself. Made here, so that no file is needed.
func _shapes() -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = sky_seed
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.016
	noise.fractal_octaves = 5
	noise.fractal_gain = 0.55
	var image := noise.get_seamless_image(256, 256)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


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


func _strike(delta: float, storm: float) -> void:
	if storm < 0.6:
		_next_flash = INF
	elif _next_flash == INF:
		_next_flash = time + _random.randf_range(2.0, 8.0)
	elif time >= _next_flash:
		_next_flash = time + _random.randf_range(4.0, 16.0)
		_flash = _random.randf_range(0.6, 1.0)
		lightning.emit(lerpf(4000.0, 300.0, _flash))
	if _flash > 0.0:
		_flash = 0.0 if _flash < 0.01 else _flash * exp(-delta * 7.0)
		_changed = true


func _show_on_ground() -> void:
	_cover.set_shader_parameter(&"white", white)
	for material in outside:
		if material == null:
			if not _warned:
				_warned = true
				push_warning("There is an empty place in `outside` of %s: that material didn't exist yet. Set `outside` later." % name)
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
