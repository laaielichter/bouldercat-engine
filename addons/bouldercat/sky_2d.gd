class_name BcSky2D
extends Node2D
## The sky, the light and the weather for a 2D game: a sun and a moon, clouds, fog, rain, snow and lightning, and the time of day. One node
## in place of a background and a CanvasModulate. BcSky does the same in 3D. See docs/open-worlds.md.

## A stroke of lightning, so many meters away. The thunder comes meters / 340 seconds later.
signal lightning(meters: float)

const _Weathering := preload("weathering.gd")
const _COLUMNS := 512 # That are remembered. At most half of them are in sight.

## The time of day, from 0 to 24.
@export_range(0.0, 24.0, 0.01) var hour := 10.0:
	set(value):
		hour = fposmod(value, 24.0)
## How many minutes a day takes. 0: time stands still.
@export var day_minutes := 0.0
## What the weather is when the game begins. In a game use change_weather(), which goes gradually.
@export_enum("clear", "fair", "cloudy", "fog", "rain", "storm", "snow") var weather := "fair":
	set(value):
		weather = value
		_air.begin(value)
## Where the wind blows to, in degrees: 0 to the right, 180 to the left. Seen from above 90 is down.
@export var wind_direction := 0.0
## How bright a night is, so that a player still sees something. 0: as dark as it gets.
@export_range(0.0, 3.0) var night_light := 1.0
## Whether the game is seen from above. Then there is no sky, and drops fall on the ground everywhere.
@export var from_above := false
## Whether it draws the sky, behind everything. Without it the background is yours.
@export var draw_sky := true
## Whether what is in the same canvas gets darker at night and paler in bad weather, as with a CanvasModulate.
@export var tint := true
## How large the points of the rain, the snow and the sky are. For a game with large points use the size of those.
@export_range(1.0, 16.0) var point := 1.0
## No rain or snow below something solid, such as a roof or a hill. Not for games from above: use dry there.
@export var dry_under_roofs := true
## What keeps the rain off.
@export_flags_2d_physics var mask := 1
## So many points above the screen it looks for roofs.
@export var look_up := 400.0
## Places where it is always dry, at most 16, such as houses seen from above.
@export var dry: Array[Rect2] = []
## The z_index of the rain behind the game, of which there is less, and of the rain in front of it.
@export var behind_z := -1
@export var front_z := 100
@export var sky_seed := 1

## For caves far below a hill, where the ground above isn't loaded: func(x: float) -> float gives the height of the ground.
var surface := Callable()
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
## The seconds that passed. The clouds and the drops follow it.
var time: float:
	get:
		return _air.time
	set(value):
		_air.time = value

var _air := _Weathering.new()
var _drift := 0.0
var _blown := Vector2.ZERO # How far the wind has moved what falls.
var _sky: ColorRect
var _light: CanvasModulate
var _falls: Array[Polygon2D] = []
var _materials: Array[ShaderMaterial] = []
var _hits: Image # Of each column: how high the first solid thing below the sky is, and whether it lies flat.
var _picture: ImageTexture
var _first := 0 # The columns that are in sight.
var _last := -1
var _turn := 0
var _slope := 0.0
var _step := 8.0
var _anchor := 0.0
var _moving: Array[RID] = []


func _init() -> void:
	process_priority = 1100 # After the camera moved, and after BcWorld2D.


func _ready() -> void:
	_air.random.seed = sky_seed
	var shapes := _Weathering.shapes(sky_seed)
	_hits = Image.create_empty(_COLUMNS, 1, false, Image.FORMAT_RGF)
	_picture = ImageTexture.create_from_image(_hits)
	if draw_sky and not from_above:
		var layer := CanvasLayer.new()
		layer.layer = -128
		_sky = ColorRect.new()
		_sky.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_sky.set_anchors_preset(Control.PRESET_FULL_RECT)
		var look := ShaderMaterial.new()
		look.shader = preload("sky_2d.gdshader")
		look.set_shader_parameter(&"shapes", shapes)
		_sky.material = look
		layer.add_child(_sky)
		add_child(layer, false, Node.INTERNAL_MODE_BACK)
	if tint:
		_light = CanvasModulate.new()
		add_child(_light, false, Node.INTERNAL_MODE_BACK)
	for front: bool in [false, true]:
		var falls := Polygon2D.new()
		falls.polygon = PackedVector2Array([Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN])
		falls.top_level = true
		falls.z_as_relative = false
		falls.z_index = front_z if front else behind_z
		var look := ShaderMaterial.new()
		look.shader = preload("rain_2d.gdshader")
		look.set_shader_parameter(&"front", front)
		look.set_shader_parameter(&"shapes", shapes)
		look.set_shader_parameter(&"hits", _picture)
		falls.material = look
		add_child(falls, false, Node.INTERNAL_MODE_BACK)
		_falls.append(falls)
		_materials.append(look)
	_show()


## Lets the weather change gradually, for example change_weather("storm", 30.0).
func change_weather(to: String, seconds := 20.0) -> void:
	_air.change(to, seconds)


## One number of the weather as it is now: clouds, heavy, fog, rain, snow (0 to 1) or wind (meters per second).
func now(name: String) -> float:
	return _air.now(name)


## The wind as a vector, in meters per second, for things that move along.
func wind() -> Vector2:
	return Vector2.from_angle(deg_to_rad(wind_direction)) * now("wind")


## Whether rain and snow can't come here, for a fire that goes out or somebody who gets wet.
func is_dry(place: Vector2) -> bool:
	if dry.any(func(part: Rect2) -> bool: return part.has_point(place)):
		return true
	if from_above or not dry_under_roofs:
		return false
	return surface.is_valid() and surface.call(place.x) < place.y - look_up or not _hit(place, place - Vector2(_slope_now(), 1.0) * look_up).is_empty()


## Everything to put in a saved game. BcSave does it by itself.
func save_state() -> Dictionary:
	var state := _air.save_state()
	state.merge({"hour": hour, "drift": _drift, "blown": [_blown.x, _blown.y]})
	return state


func load_state(saved: Dictionary) -> void:
	hour = saved.hour
	_drift = saved.drift
	_blown = Vector2(saved.blown[0], saved.blown[1])
	_air.load_state(saved)


func _process(delta: float) -> void:
	if day_minutes > 0.0:
		hour += delta * 24.0 / (day_minutes * 60.0)
	var meters := _air.step(delta)
	if meters > 0.0:
		lightning.emit(meters)
	_drift += wind().x * delta
	_blown += wind() * delta
	_show()


## How far a drop goes to the side for each point that it falls. In steps, because every column has to be looked at again after each.
func _slope_now() -> float:
	return roundf(wind().x * 0.5 / 21.0 * 32.0) / 32.0


func _show() -> void:
	var numbers := _air.numbers()
	var way := _Weathering.way_to_sun(hour, 12.0, 45.0)
	var c := _air.colors(way.y, night_light)
	var seen: Rect2 = get_viewport().get_canvas_transform().affine_inverse() * get_viewport().get_visible_rect()
	if _light:
		# As eyes see it, that get used to the dark. By day the game has its own colors.
		var bright := Vector3(0.16, 0.2, 0.38) * (0.35 + 0.65 * night_light)
		bright = bright.lerp(Vector3(1.0, 0.78, 0.62), smoothstep(-0.12, 0.08, way.y)).lerp(Vector3.ONE, smoothstep(0.05, 0.4, way.y))
		bright *= Vector3.ONE.lerp(Vector3(0.62, 0.67, 0.74), c.closed * lerpf(0.4, 1.0, numbers[1]))
		bright += Vector3(0.7, 0.75, 0.9) * _air.flash
		_light.color = Color(bright.x, bright.y, bright.z)
	if _sky:
		_show_sky(numbers, way, c, seen)
	var much := maxf(maxf(numbers[2], numbers[3]), maxf(numbers[4], white))
	for falls in _falls:
		falls.visible = much > 0.01
	if much > 0.01:
		_show_rain(numbers, seen)


func _show_sky(numbers: PackedFloat32Array, way: Vector3, c: _Weathering._Colors, seen: Rect2) -> void:
	var look: ShaderMaterial = _sky.material
	look.set_shader_parameter(&"top", c.top)
	look.set_shader_parameter(&"side", c.side)
	look.set_shader_parameter(&"glow", c.glow)
	look.set_shader_parameter(&"sun_color", c.sunlight * c.strength * (1.0 - c.closed) * (1.0 - c.mist * 0.9))
	look.set_shader_parameter(&"cloud_light", (c.sunlight * c.strength * lerpf(1.0, 0.5, c.closed) + c.side * 0.35 + c.glow * 0.3) if c.closed < 1.0 else c.grey * 1.7)
	look.set_shader_parameter(&"cloud_shade", (c.top * 0.45 + c.side * 0.55).lerp(c.grey, 0.5) * lerpf(1.0, 0.8, numbers[1]))
	look.set_shader_parameter(&"stars", c.night * (1.0 - c.closed) * (1.0 - c.mist))
	# From the left at sunrise to the right at sunset, and the moon does the same at night.
	look.set_shader_parameter(&"sun_place", Vector2(0.5 - way.x * 0.42, way.y))
	var moon := _Weathering.way_to_sun(hour + 12.0, -6.0, 45.0)
	look.set_shader_parameter(&"moon_place", Vector2(0.5 - moon.x * 0.42, moon.y))
	look.set_shader_parameter(&"cover", numbers[0])
	look.set_shader_parameter(&"heavy", numbers[1])
	look.set_shader_parameter(&"drift", _drift * 0.004)
	look.set_shader_parameter(&"camera", seen.get_center() / 648.0 * Vector2(0.03, 0.02))
	look.set_shader_parameter(&"flash", _air.flash)
	look.set_shader_parameter(&"size", _sky.size)
	look.set_shader_parameter(&"point", point)


func _show_rain(numbers: PackedFloat32Array, seen: Rect2) -> void:
	# From far away drops are drawn larger, or they would be too small to see.
	var larger := pow(2.0, roundf(log(maxf(seen.size.y / 648.0, 0.01)) / log(2.0)))
	var slope := _slope_now()
	var anchor := snappedf(seen.get_center().y, 4096.0)
	if slope != _slope or anchor != _anchor or 8.0 * larger != _step:
		_slope = slope
		_anchor = anchor
		_step = 8.0 * larger
		_last = _first - 1 # All of them have to be looked at again.
	if dry_under_roofs and not from_above:
		_look_for_roofs(seen)
	var places := PackedVector4Array()
	for part: Rect2 in dry.slice(0, 16):
		places.append(Vector4(part.position.x, part.position.y, part.end.x, part.end.y))
	for i in 2:
		_falls[i].transform = Transform2D(0.0, seen.size, 0.0, seen.position)
		var look := _materials[i]
		look.set_shader_parameter(&"origin", seen.position)
		look.set_shader_parameter(&"extent", seen.size)
		look.set_shader_parameter(&"rain", numbers[3])
		look.set_shader_parameter(&"snow", numbers[4])
		look.set_shader_parameter(&"fog", numbers[2])
		look.set_shader_parameter(&"white", white)
		look.set_shader_parameter(&"time", fmod(time, 3600.0))
		look.set_shader_parameter(&"blown", _blown * 40.0)
		look.set_shader_parameter(&"slope", _slope)
		look.set_shader_parameter(&"anchor", _anchor)
		look.set_shader_parameter(&"step_size", _step)
		look.set_shader_parameter(&"larger", larger)
		look.set_shader_parameter(&"point", point)
		look.set_shader_parameter(&"roofs", dry_under_roofs and not from_above)
		look.set_shader_parameter(&"from_above", from_above)
		look.set_shader_parameter(&"dry", places)
		look.set_shader_parameter(&"dry_count", places.size())


# Columns that lie aslant, as the rain falls. Those that come into sight are looked at right away, and the others in turn.
func _look_for_roofs(seen: Rect2) -> void:
	var corners := [_column_of(seen.position), _column_of(seen.end), _column_of(Vector2(seen.position.x, seen.end.y)), _column_of(Vector2(seen.end.x, seen.position.y))]
	var first: int = corners.min()
	var last := mini(corners.max(), first + _COLUMNS - 1)
	var changed := false
	_turn = (_turn + 1) % 16
	for column in range(first, last + 1):
		if column >= _first and column <= _last and posmod(column, 16) != _turn:
			continue
		var top := seen.position.y - look_up
		var x := (column + 0.5) * _step + (top - _anchor) * _slope
		var found := Color(1e9, 0.0, 0.0)
		if surface.is_valid() and surface.call(x) < top:
			found.r = -1e9 # Below the ground already.
		else:
			var hit := _hit(Vector2(x, top), Vector2(x + (seen.end.y + 16.0 - top) * _slope, seen.end.y + 16.0))
			if hit:
				found = Color(hit.position.y, float(hit.normal.y < -0.5), 0.0)
		var at := posmod(column, _COLUMNS)
		if _hits.get_pixel(at, 0) != found:
			_hits.set_pixel(at, 0, found)
			changed = true
	_first = first
	_last = last
	if changed:
		_picture.update(_hits)


func _column_of(place: Vector2) -> int:
	return floori((place.x - (place.y - _anchor) * _slope) / _step)


## The first thing in between that keeps rain off. Not what moves by itself, such as the player.
func _hit(from: Vector2, to: Vector2) -> Dictionary:
	var query := PhysicsRayQueryParameters2D.create(from, to, mask, _moving)
	query.hit_from_inside = true
	for i in 8:
		var hit := get_world_2d().direct_space_state.intersect_ray(query)
		if not hit or not (hit.collider is CharacterBody2D or hit.collider is RigidBody2D):
			return hit
		if _moving.size() > 64:
			_moving.clear()
		_moving.append(hit.rid)
		query.exclude = _moving
	return {}
