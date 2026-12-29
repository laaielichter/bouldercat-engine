class_name Weapons
extends Node3D
## What you shoot with: the numbers of each weapon, loading, and how it looks in your hands. What a shot hits is in main.gd.

signal fired(name: String, ways: Array[Vector3])

## damage of one bullet, at once so many bullets, seconds between shots, spread in degrees standing still and at most, the
## distance from which it gets weaker (half at twice that), how many fit in, seconds to load, how far it kicks up in degrees.
## A rocket has a speed and a radius too. Change a number and look at what time_to_kill() says: a test does that.
const TABLE := {
	"rifle": {"damage": 13.0, "bullets": 1, "pause": 0.1, "spread": [0.25, 2.4], "far": 45.0, "fits": 30, "load": 1.4, "kick": 0.45, "spare": INF},
	"scatter": {"damage": 11.0, "bullets": 10, "pause": 0.75, "spread": [4.2, 5.5], "far": 11.0, "fits": 6, "load": 1.9, "kick": 3.2, "spare": 18.0},
	"rocket": {"damage": 95.0, "bullets": 1, "pause": 0.95, "spread": [0.0, 0.6], "far": 200.0, "fits": 3, "load": 2.2, "kick": 4.0, "spare": 6.0, "speed": 32.0, "radius": 4.5},
}
const NAMES := ["rifle", "scatter", "rocket"]
const LENS := 50.0

var held := "rifle"
var loaded := {}
var spare := {}
var loading := 0.0 # Seconds until it is loaded.
var aiming := 0.0 # From 0 to 1: how far you look along the weapon.
var heat := 0.0 # From 0 to 1: how wide shooting on and on has made it.
var kick := 0.0 # Degrees that the view is still to go up.

var _pause := 0.0
var _switching := 0.0
var _looks := {}
var _flash: OmniLight3D
var _fire: MeshInstance3D
var _back := 0.0 # How far the last shot pushed it back.
var _walked := 0.0
var _random := RandomNumberGenerator.new()


## Seconds it takes to use up so much health, with this part of the bullets hitting. Loading counts too.
static func time_to_kill(weapon: String, health: float, distance := 10.0, hitting := 1.0) -> float:
	var kind: Dictionary = TABLE[weapon]
	var each := damage_at(weapon, distance) * float(kind.bullets) * hitting
	var shots := ceili(health / each)
	return (shots - 1) * float(kind.pause) + floorf((shots - 1.0) / float(kind.fits)) * float(kind.load)


static func damage_at(weapon: String, distance: float) -> float:
	var kind: Dictionary = TABLE[weapon]
	return float(kind.damage) * clampf(1.5 - 0.5 * distance / float(kind.far), 0.2, 1.0)


func _ready() -> void:
	for name_: String in NAMES:
		var node := Node3D.new()
		node.visible = false
		var body := MeshInstance3D.new()
		body.mesh = Shapes.join(_parts(name_))
		var metal := Shapes.paint(0.34)
		metal.metallic = 0.55
		body.material_override = metal
		var light := MeshInstance3D.new()
		light.mesh = Shapes.join(_lights(name_))
		light.material_override = Shapes.glow([Color(0.15, 0.85, 1.0), Color(1.0, 0.55, 0.1), Color(1.0, 0.2, 0.45)][NAMES.find(name_)], 1.8)
		for part: MeshInstance3D in [body, light]:
			part.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			var look: StandardMaterial3D = part.material_override
			_through_lens(look)
			node.add_child(part)
		add_child(node)
		_looks[name_] = node
	_flash = OmniLight3D.new()
	_flash.light_color = Color(1.0, 0.75, 0.4)
	_flash.omni_range = 9.0
	_flash.position = Vector3(0, 0.05, -0.8)
	_flash.light_energy = 0.0
	add_child(_flash)
	_fire = MeshInstance3D.new()
	_fire.mesh = Shapes.join([[Shapes.cone(0.0, 0.05, 0.3, 6), Shapes.at(0, 0, -0.12, Vector3(-90, 0, 0)), Color.WHITE], [Shapes.cone(0.0, 0.03, 0.2, 5), Shapes.at(0.05, 0, 0, Vector3(-90, -50, 0)), Color.WHITE], [Shapes.cone(0.0, 0.03, 0.2, 5), Shapes.at(-0.05, 0, 0, Vector3(-90, 50, 0)), Color.WHITE]])
	_fire.material_override = Shapes.glow(Color(1.0, 0.7, 0.3), 5.0)
	_through_lens(_fire.material_override)
	_fire.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fire.position = Vector3(0, 0.035, -0.72)
	add_child(_fire)
	fill()


## Everything loaded, as at the start of a game.
func fill() -> void:
	for name_: String in NAMES:
		loaded[name_] = TABLE[name_].fits
		spare[name_] = TABLE[name_].spare
	_random.seed = 5
	loading = 0.0
	heat = 0.0
	kick = 0.0
	_pause = 0.0
	take("rifle")


func take(name_: String) -> void:
	held = name_
	loading = 0.0
	_switching = 0.25
	for other: String in _looks:
		_looks[other].visible = other == name_


## The next weapon that has something to shoot.
func next(by := 1) -> void:
	var at := NAMES.find(held)
	for i in range(1, NAMES.size() + 1):
		var name_: String = NAMES[posmod(at + i * by, NAMES.size())]
		if loaded[name_] > 0 or spare[name_] > 0.0:
			if name_ != held:
				take(name_)
			return


## What a box of ammunition gives.
func add_spare() -> void:
	spare["scatter"] = minf(spare["scatter"] + 8.0, 36.0)
	spare["rocket"] = minf(spare["rocket"] + 3.0, 12.0)


func load_again() -> void:
	if loading <= 0.0 and loaded[held] < TABLE[held].fits and spare[held] > 0.0:
		loading = TABLE[held].load


## Half the width of where bullets go now, in degrees.
func spread(moving: float) -> float:
	var least: float = TABLE[held].spread[0]
	var most: float = TABLE[held].spread[1]
	return lerpf(lerpf(least, most, clampf(heat + moving * 0.35, 0.0, 1.0)), least * 0.6, aiming * (0.0 if held == "scatter" else 0.8))


## Once in every physics frame. moving: from 0, standing still, to 1. facing: where the eyes look.
func step(delta: float, shooting: bool, moving: float, facing: Basis) -> void:
	_pause -= delta
	_switching = maxf(_switching - delta, 0.0)
	heat = maxf(heat - delta * 1.6, 0.0)
	if loading > 0.0:
		loading -= delta
		if loading <= 0.0:
			var wanted := minf(float(TABLE[held].fits) - loaded[held], spare[held])
			loaded[held] += int(wanted)
			spare[held] -= wanted
	elif loaded[held] <= 0:
		load_again()
		if loading <= 0.0: # Nothing left at all.
			next()
	if shooting and _pause <= 0.0 and _switching <= 0.0 and loading <= 0.0 and loaded[held] > 0:
		_shoot(moving, facing)


func _shoot(moving: float, facing: Basis) -> void:
	var kind: Dictionary = TABLE[held]
	_pause = kind.pause
	loaded[held] -= 1
	var wide := deg_to_rad(spread(moving))
	var ways: Array[Vector3] = []
	for i: int in kind.bullets:
		# Evenly over a circle, with a little chance. All by chance now and then puts every bullet on one side.
		var angle := TAU * (i + _random.randf() * 0.6) / float(kind.bullets)
		var off := wide * sqrt((i + _random.randf()) / float(kind.bullets))
		ways.append(facing * Vector3(cos(angle) * tan(off), sin(angle) * tan(off), -1.0).normalized())
	heat = minf(heat + 0.16, 1.0)
	kick += float(kind.kick) * lerpf(1.0, 0.6, aiming)
	_back = minf(_back + (0.035 if held == "rifle" else 0.13), 0.16)
	fired.emit(held, ways)


## Only how it looks, in every drawn frame. turning: how fast the view turns, for lagging behind.
func show_now(delta: float, speed: float, on_floor: bool, turning: Vector2) -> void:
	_back = lerpf(_back, 0.0, 1.0 - exp(-14.0 * delta))
	if on_floor:
		_walked += speed * delta
	var sway := Vector3(sin(_walked * 0.9) * 0.012, -absf(cos(_walked * 0.9)) * 0.012, 0) * clampf(speed / 7.0, 0.0, 1.0) * (1.0 - aiming * 0.85)
	var hidden := clampf(maxf(_switching / 0.25, minf(loading, float(TABLE[held].load) - loading) * 4.0 if loading > 0.0 else 0.0), 0.0, 1.0)
	var screen := get_viewport().get_visible_rect().size
	var side := 0.17 * clampf(screen.x / screen.y, 0.4, 1.0) # Not off the screen on a phone that is held upright.
	var rest := Vector3(side, -0.185, -0.5).lerp(Vector3(0, -0.0725, -0.48), aiming)
	var wanted := rest + sway + Vector3(-turning.x, turning.y, 0.0) * 0.006 * (1.0 - aiming * 0.8) + Vector3(0, -0.16 * hidden, _back)
	var looks: Node3D = _looks[held]
	looks.position = looks.position.lerp(wanted, 1.0 - exp(-22.0 * delta))
	looks.rotation = Vector3(_back * 0.9 - hidden * 0.7, -turning.x * 0.01, -turning.x * 0.02 + hidden * 0.4)
	var lit := _pause > float(TABLE[held].pause) - 0.045
	_flash.light_energy = 0.7 if lit else 0.0
	_fire.visible = lit
	_fire.position = looks.position + Vector3(0, 0.035, [-0.62, -0.6, -0.55][NAMES.find(held)])
	_fire.rotation.z = _walked + loaded[held] * 1.3


## Where bullets seem to come out.
func muzzle() -> Vector3:
	var place := (_looks[held] as Node3D).position + Vector3(0, 0.035, -0.6)
	var wider := tan(deg_to_rad((get_parent() as Camera3D).fov / 2.0)) / tan(deg_to_rad(LENS / 2.0))
	return global_transform * Vector3(place.x * wider, place.y * wider, place.z)


func _through_lens(look: StandardMaterial3D) -> void:
	look.use_z_clip_scale = true # So that it never sticks into a wall.
	look.z_clip_scale = 0.35
	look.use_fov_override = true # As through a longer lens. Without it the near end looks huge.
	look.fov_override = LENS


func _parts(name_: String) -> Array:
	var dark := Color(0.13, 0.14, 0.17)
	var grey := Color(0.36, 0.38, 0.43)
	var hands := [[Shapes.plate(0.05, 0.12, 0.05, 0.008), Shapes.at(0, -0.09, 0.08, Vector3(18, 0, 0)), dark]]
	match name_:
		"rifle":
			var light := Color(0.75, 0.77, 0.8)
			var all := hands + [[Shapes.plate(0.05, 0.075, 0.34, 0.008), Shapes.at(0, -0.005, 0), light], [Shapes.plate(0.062, 0.035, 0.26, 0.0056), Shapes.at(0, 0.0, -0.02), dark], [Shapes.plate(0.036, 0.022, 0.42, 0.0035), Shapes.at(0, 0.043, -0.08), dark],
				[Shapes.plate(0.044, 0.05, 0.2, 0.007), Shapes.at(0, 0.008, -0.27), light], [Shapes.cone(0.012, 0.012, 0.22, 12), Shapes.at(0, 0.035, -0.45, Vector3(90, 0, 0)), grey], [Shapes.cone(0.02, 0.02, 0.07, 12), Shapes.at(0, 0.035, -0.55, Vector3(90, 0, 0)), dark],
				[Shapes.plate(0.034, 0.15, 0.06, 0.0054), Shapes.at(0, -0.095, -0.1, Vector3(-12, 0, 0)), dark], [Shapes.plate(0.036, 0.055, 0.13, 0.0058), Shapes.at(0, -0.012, 0.22), light]]
			for side: float in [-1.0, 1.0]: # A sight to look through: two posts, a bar on top, and a point in front.
				all.append([Shapes.plate(0.004, 0.034, 0.012, 0.0006), Shapes.at(side * 0.018, 0.071, 0.02), dark])
			all.append([Shapes.plate(0.04, 0.004, 0.012, 0.0006), Shapes.at(0, 0.09, 0.02), dark])
			for i in 6:
				all.append([Shapes.plate(0.04, 0.006, 0.012, 0.001), Shapes.at(0, 0.056, -0.05 - i * 0.035), grey])
			return all
		"scatter":
			return hands + [[Shapes.plate(0.07, 0.1, 0.32, 0.0112), Shapes.at(0, 0, 0.02), grey], [Shapes.cone(0.024, 0.024, 0.44, 12), Shapes.at(-0.024, 0.035, -0.34, Vector3(90, 0, 0)), dark], [Shapes.cone(0.024, 0.024, 0.44, 12), Shapes.at(0.024, 0.035, -0.34, Vector3(90, 0, 0)), dark],
				[Shapes.plate(0.08, 0.055, 0.17, 0.0088), Shapes.at(0, -0.015, -0.3), Color(0.45, 0.24, 0.12)], [Shapes.plate(0.05, 0.08, 0.16, 0.008), Shapes.at(0, -0.02, 0.24), Color(0.45, 0.24, 0.12)]]
	return hands + [[Shapes.cone(0.062, 0.062, 0.62, 14), Shapes.at(0, 0.03, -0.18, Vector3(90, 0, 0)), grey], [Shapes.cone(0.085, 0.062, 0.1, 14), Shapes.at(0, 0.03, -0.5, Vector3(-90, 0, 0)), dark], [Shapes.cone(0.05, 0.05, 0.02, 14), Shapes.at(0, 0.03, -0.548, Vector3(90, 0, 0)), Color(0.02, 0.02, 0.03)],
		[Shapes.plate(0.05, 0.05, 0.2, 0.008), Shapes.at(0, -0.045, -0.1), dark]]


func _lights(name_: String) -> Array:
	match name_:
		"rifle":
			return [[Shapes.box(0.064, 0.007, 0.22), Shapes.at(0, 0.0, -0.02), Color.WHITE], [Shapes.box(0.046, 0.006, 0.14), Shapes.at(0, 0.012, -0.28), Color.WHITE], [Shapes.box(0.004, 0.004, 0.004), Shapes.at(0, 0.071, -0.2), Color.WHITE]]
		"scatter":
			return [[Shapes.box(0.074, 0.014, 0.05), Shapes.at(0, 0.02, 0.1), Color.WHITE], [Shapes.box(0.074, 0.014, 0.05), Shapes.at(0, 0.02, 0.0), Color.WHITE]]
	return [[Shapes.cone(0.066, 0.066, 0.02, 14), Shapes.at(0, 0.03, -0.02, Vector3(90, 0, 0)), Color.WHITE], [Shapes.cone(0.066, 0.066, 0.02, 14), Shapes.at(0, 0.03, -0.32, Vector3(90, 0, 0)), Color.WHITE]]
