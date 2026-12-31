@tool
extends RefCounted
## What BcSky and BcSky2D share: how one kind of weather goes over into the next, the lightning, how wet and white the ground is, and the
## colors of the air. Not for use by itself.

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

var wet := 0.0
var white := 0.0
var time := 0.0
var flash := 0.0
var random := RandomNumberGenerator.new()

var _from := _numbers_of("fair")
var _to := _numbers_of("fair")
var _way := 1.0 # From one weather to the next, 0 to 1.
var _seconds := 1.0
var _next_flash := INF


## The colors of the air at one moment. All of them are linear, and may be brighter than 1.
class _Colors:
	extends RefCounted
	var top: Vector3 # Of the sky,
	var side: Vector3 # and at the horizon.
	var glow: Vector3 # Around a low sun.
	var grey: Vector3 # Of closed clouds.
	var haze: Vector3
	var sunlight: Vector3
	var strength: float # Of the sun, 0 to 1.
	var day: float
	var night: float
	var closed: float # Whether the sun still comes through the clouds. 1: no.
	var mist: float


static func _numbers_of(name: String) -> PackedFloat32Array:
	return PackedFloat32Array(WEATHER.get(name, WEATHER.fair))


func begin(name: String) -> void:
	_from = _numbers_of(name)
	_to = _from


func change(to: String, seconds: float) -> void:
	if to not in WEATHER:
		push_error("There is no weather '%s'. There are: %s." % [to, ", ".join(WEATHER.keys())])
		return
	_from = numbers()
	_to = _numbers_of(to)
	_way = 0.0 if seconds > 0.0 else 1.0
	_seconds = maxf(seconds, 0.001)


func numbers() -> PackedFloat32Array:
	var result := _to.duplicate()
	if _way < 1.0:
		var way := smoothstep(0.0, 1.0, _way)
		for i in result.size():
			result[i] = lerpf(_from[i], _to[i], way)
	return result


func now(name: String) -> float:
	return numbers()[NAMES.find(name)] if name in NAMES else 0.0


## Lets time pass. Gives how many meters away the lightning struck just now, and 0 when it didn't.
func step(delta: float) -> float:
	time += delta
	_way = minf(1.0, _way + delta / _seconds)
	var here := numbers()
	wet = clampf(wet + delta * (here[3] / 40.0 if here[3] > 0.02 else -1.0 / 180.0), 0.0, 1.0)
	white = clampf(white + delta * (here[4] / 90.0 if here[4] > 0.02 else -1.0 / 120.0), 0.0, 1.0)
	var meters := 0.0
	if here[1] * here[3] < 0.6:
		_next_flash = INF
	elif _next_flash == INF:
		_next_flash = time + random.randf_range(2.0, 8.0)
	elif time >= _next_flash:
		_next_flash = time + random.randf_range(4.0, 16.0)
		flash = random.randf_range(0.6, 1.0)
		meters = lerpf(4000.0, 300.0, flash)
	if flash > 0.0:
		flash = 0.0 if flash < 0.01 else flash * exp(-delta * 7.0)
	return meters


func save_state() -> Dictionary:
	return {"time": time, "wet": wet, "white": white, "from": Array(_from), "to": Array(_to), "way": _way, "seconds": _seconds, "random": str(random.state), "next_flash": _next_flash if is_finite(_next_flash) else -1.0}


func load_state(saved: Dictionary) -> void:
	time = saved.time
	wet = saved.wet
	white = saved.white
	_from = PackedFloat32Array(saved.from)
	_to = PackedFloat32Array(saved.to)
	_way = saved.way
	_seconds = saved.seconds
	random.state = int(saved.random)
	_next_flash = saved.next_flash if saved.next_flash >= 0.0 else INF


## Which way the sun is at an hour of the day. x is the east, y is up.
static func way_to_sun(hour: float, season: float, latitude: float) -> Vector3:
	var turned := (hour - 12.0) * TAU / 24.0
	var high := deg_to_rad(latitude)
	var low := deg_to_rad(season)
	var up := sin(high) * sin(low) + cos(high) * cos(low) * cos(turned)
	var north := cos(high) * sin(low) - sin(high) * cos(low) * cos(turned)
	return Vector3(-cos(low) * sin(turned), up, -north).normalized()


## Works out the colors from the height of the sun and the weather. The numbers are chosen by eye.
func colors(sun_height: float, night_light: float) -> _Colors:
	var here := numbers()
	var c := _Colors.new()
	c.closed = smoothstep(0.55, 1.0, here[0])
	c.day = smoothstep(-0.06, 0.32, sun_height)
	c.night = 1.0 - smoothstep(-0.22, 0.02, sun_height)
	c.mist = smoothstep(0.0, 1.0, here[2])
	var low := exp(-pow((sun_height - 0.02) / 0.15, 2.0)) # Sunrise and sunset.
	var dark := 0.018 * (0.4 + night_light)
	c.top = Vector3(0.09, 0.23, 0.58).lerp(Vector3(0.1, 0.13, 0.3), low * (1.0 - c.day * 0.5)) * maxf(c.day, low * 0.55) + Vector3(0.35, 0.5, 1.0) * dark * 0.7
	c.side = Vector3(0.52, 0.7, 0.92).lerp(Vector3(0.5, 0.36, 0.42), low * (1.0 - c.day * 0.6)) * maxf(c.day, low * 0.7) + Vector3(0.45, 0.6, 1.0) * dark * 1.8
	c.glow = Vector3(1.5, 0.55, 0.16) * low * (1.0 - c.closed)
	c.grey = (Vector3(0.4, 0.44, 0.5) * maxf(c.day, low * 0.3) + Vector3(0.5, 0.6, 0.9) * dark) * lerpf(1.0, 0.42, here[1])
	c.top = c.top.lerp(c.grey * 0.8, c.closed)
	c.side = c.side.lerp(c.grey, c.closed * 0.92)
	c.haze = c.side.lerp(c.grey * 1.1 + c.side * 0.3, c.mist * 0.7)
	c.side = c.side.lerp(c.haze, c.mist)
	c.top = c.top.lerp(c.haze, c.mist * 0.85)
	c.sunlight = Vector3(1.0, 0.36, 0.1).lerp(Vector3(1.0, 0.78, 0.52), smoothstep(0.0, 0.16, sun_height)).lerp(Vector3(1.0, 0.95, 0.87), smoothstep(0.0, 0.42, sun_height))
	c.strength = smoothstep(-0.03, 0.12, sun_height)
	return c


## A picture of noise that fits to itself. Made here, so that no file is needed.
static func shapes(number: int) -> ImageTexture:
	var noise := FastNoiseLite.new()
	noise.seed = number
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.016
	noise.fractal_octaves = 5
	noise.fractal_gain = 0.55
	var image := noise.get_seamless_image(256, 256)
	image.generate_mipmaps()
	return ImageTexture.create_from_image(image)


static func to_color(linear: Vector3) -> Color:
	return Color(linear.x, linear.y, linear.z).linear_to_srgb()
