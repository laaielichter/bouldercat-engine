class_name Robot
extends AnimatableBody3D
## One robot. It goes to a good place, aims for a while so that you can see it coming, shoots, and hides again.

signal shoots(robot: Robot, from: Vector3, way: Vector3)
signal broken(robot: Robot)

## aims: seconds between beginning to aim and the first shot. This is what makes it fair: less than 0.4 is hard to react to.
const KINDS := {
	"drone": {"health": 30.0, "speed": 6.5, "aims": 0.7, "shots": 1, "between": 0.0, "rests": 1.6, "damage": 9.0, "bolt": 17.0, "eye": 0.0, "size": 0.55, "points": 100, "near": [8.0, 15.0]},
	"walker": {"health": 75.0, "speed": 4.2, "aims": 0.85, "shots": 3, "between": 0.16, "rests": 1.5, "damage": 8.0, "bolt": 22.0, "eye": 1.5, "size": 0.62, "points": 150, "near": [9.0, 20.0]},
	"brute": {"health": 280.0, "speed": 2.6, "aims": 1.3, "shots": 1, "between": 0.0, "rests": 1.9, "damage": 32.0, "bolt": 13.0, "eye": 2.3, "size": 1.0, "points": 400, "near": [7.0, 18.0]},
}
const COMES := 0.9 # Seconds in the beam of light in which it arrives.
const MISSES := 0.045 # How far beside you it shoots, in radians.

static var _shared := {}

var kind := "drone"
var health := 1.0
var state := "comes" # "comes", "goes", "aims", "shoots" or "hides".
var goal := Vector3.ZERO
var arena: Arena
var player: Player
var may_shoot: Callable # Asks main.gd, so that they don't all shoot at once.
var ahead := 0.5 # How much it aims at where you will be. 0: whoever keeps running is never hit. 1: only turning around helps.

var _numbers: Dictionary
var _seconds := 0.0 # Until this state is over.
var _shots := 0
var _path := PackedVector3Array()
var _random := RandomNumberGenerator.new()
var _angle := 0.0
var _speed := Vector3.ZERO
var _walked := 0.0
var _white := 0.0
var _seen := false
var _look_again := 0.0
var _eye_look: StandardMaterial3D
var _body: Node3D
var _paint: StandardMaterial3D
var _legs: Array[Node3D] = []


func begin(what: String, where: Vector3, number: int) -> void:
	kind = what
	_numbers = KINDS[kind]
	health = _numbers.health
	_random.seed = number * 7919
	position = where + Vector3.UP * (4.0 if kind == "drone" else 0.0)
	goal = position
	_seconds = COMES
	_look_again = _random.randf() * 0.2


func _ready() -> void:
	sync_to_physics = false
	collision_layer = 2
	collision_mask = 0
	var shape := CollisionShape3D.new()
	if kind == "drone":
		var ball := SphereShape3D.new()
		ball.radius = _numbers.size
		shape.shape = ball
	else:
		var capsule := CapsuleShape3D.new()
		capsule.radius = _numbers.size
		capsule.height = float(_numbers.eye) + 0.45
		shape.shape = capsule
		shape.position.y = capsule.height / 2.0
	add_child(shape)
	_make()
	_body.scale = Vector3.ONE * 0.01


## Where it looks from, and its weak place: a hit there does twice as much.
func eye() -> Vector3:
	return position + Vector3.UP * float(_numbers.eye) - basis.z * float(_numbers.size) * 0.8


func middle() -> Vector3:
	return position + Vector3.UP * float(_numbers.eye) * 0.6


func sees_you() -> bool:
	return _seen


## Gives true when that was the end of it.
func hit(damage: float) -> bool:
	if health <= 0.0:
		return false
	health -= damage
	_white = 1.0
	if health > 0.0:
		return false
	broken.emit(self)
	return true


func step(delta: float, others: Array[Robot]) -> void:
	_seconds -= delta
	_look_again -= delta
	if _look_again <= 0.0: # Five times per second is enough to look around.
		_look_again = 0.2
		_seen = _clear(eye(), player.eyes() - Vector3.UP * 0.25)
	var away := position.distance_to(player.position)
	match state:
		"comes":
			if _seconds <= 0.0:
				_go(true)
		"goes":
			var there := _move(delta, others)
			var near: Array = _numbers.near
			if _seen and away < float(near[1]) and (there or _seconds <= 0.0) and may_shoot.call(self):
				state = "aims"
				_seconds = _numbers.aims
				_shots = _numbers.shots
			elif there and _seconds <= 0.0:
				_go(true)
		"aims":
			if kind == "drone":
				_move(delta * 0.35, others)
			if _seconds <= 0.0:
				state = "shoots"
		"shoots":
			if _seconds <= 0.0:
				var from := eye()
				var you := player.eyes() - Vector3.UP * 0.3
				you += Vector3(player.velocity.x, 0, player.velocity.z) * ahead * from.distance_to(you) / float(_numbers.bolt)
				var way := (you - from).normalized().rotated(Vector3.UP, _random.randf_range(-MISSES, MISSES)).rotated(basis.x, _random.randf_range(-MISSES, MISSES) * 0.5)
				shoots.emit(self, from, way)
				_shots -= 1
				_seconds = _numbers.between
				if _shots <= 0:
					state = "hides"
					_seconds = _numbers.rests
					_go(false)
		"hides":
			_move(delta, others)
			if _seconds <= 0.0:
				_go(true)
	# It turns to you, or to where it goes when it can't see you.
	var to := player.position - position if _seen or _speed.length() < 0.5 else _speed
	if Vector2(to.x, to.z).length() > 0.1 and state != "comes":
		rotation.y = rotate_toward(rotation.y, atan2(-to.x, -to.z), delta * (3.0 if state == "aims" else 5.0))


# Chooses the next place: one from which it can shoot, or one behind something.
func _go(to_shoot: bool) -> void:
	state = "goes" if to_shoot else "hides"
	if to_shoot:
		_seconds = _random.randf_range(0.5, 1.4)
	var near: Array = _numbers.near
	if kind == "drone":
		_angle += _random.randf_range(0.7, 1.6) * (1.0 if _random.randf() < 0.5 else -1.0)
		goal = player.position + Vector3.FORWARD.rotated(Vector3.UP, _angle) * _random.randf_range(near[0], near[1])
		goal.y = maxf(arena.height_at(goal), 0.0) + _random.randf_range(2.6, 5.0)
		return
	if kind == "brute" and not to_shoot:
		return # It is not afraid.
	var search := BcSearch.new(self)
	search.eye_height = 1.3
	search.ignore.append(player.get_rid())
	for place in arena.places_near(position, 16.0):
		search.add(place)
	search.near(position, 0.8).near(player.position, 0.5 if to_shoot else -0.4)
	search.prefer(func(_place: Vector3) -> float: return _random.randf(), 0.5)
	search.within(player.position, near[0], 60.0)
	if to_shoot:
		search.seen_from(player.eyes())
	else:
		search.unseen_from(player.eyes())
	var best := search.best()
	goal = best.place if best else player.position
	_path = arena.way(position, goal)


# Gives true when it is there.
func _move(delta: float, others: Array[Robot]) -> bool:
	var target := goal
	if kind == "drone":
		var here := arena.letter(arena.cell_at(position + _speed * 0.5))
		if here == "#" or arena.letter(arena.cell_at(position)) == "#":
			target.y = maxf(target.y, Arena.WALL + 1.6)
	else:
		while not _path.is_empty() and Vector2(_path[0].x - position.x, _path[0].z - position.z).length() < 0.35:
			_path.remove_at(0)
		if _path.is_empty():
			_speed = Vector3.ZERO
			return true
		target = _path[0]
	var way := target - position
	if kind != "drone":
		way.y = 0.0
	var wanted := way.limit_length(1.0) * float(_numbers.speed)
	for other in others: # Not through each other.
		var apart := position - other.position
		if other != self and apart.length() < 2.2:
			wanted += Vector3(apart.x, 0, apart.z).normalized() * (2.2 - apart.length()) * 1.5
	_speed = _speed.move_toward(wanted, delta * (14.0 if kind == "drone" else 22.0))
	var next := position + _speed * delta
	if kind == "drone":
		next.y = maxf(next.y, maxf(arena.height_at(next), 0.0) + 1.4)
	elif arena.is_free(arena.cell_at(next)) and absf(arena.height_at(next) - position.y) < 1.0:
		next.y = arena.height_at(next)
	else: # Pushed to an edge or a wall.
		_speed = Vector3.ZERO
		next = position.move_toward(target, float(_numbers.speed) * delta)
		next.y = arena.height_at(next)
	_walked += Vector2(next.x - position.x, next.z - position.z).length()
	position = next
	return way.length() < 0.6


func _clear(from: Vector3, to: Vector3) -> bool:
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 1)).is_empty()


#region looks

func _process(delta: float) -> void:
	_white = maxf(_white - delta * 7.0, 0.0)
	_paint.emission_energy_multiplier = _white * 0.3
	var aims := 1.0 - clampf(_seconds / float(_numbers.aims), 0.0, 1.0) if state == "aims" else 0.0
	_eye_look.emission_energy_multiplier = 1.6 + aims * 9.0 + (6.0 if state == "shoots" else 0.0)
	var big := 1.0 - clampf(_seconds / COMES, 0.0, 1.0) if state == "comes" else 1.0
	_body.scale = Vector3.ONE * maxf(big, 0.01)
	if kind == "drone":
		_body.position.y = sin(Time.get_ticks_msec() * 0.003 + _angle) * 0.08
		_body.rotation = Vector3(_speed.dot(basis.z) * 0.05, 0, -_speed.dot(basis.x) * 0.06)
	else:
		var fast := clampf(_speed.length() / float(_numbers.speed), 0.0, 1.0)
		for i in _legs.size():
			_legs[i].rotation.x = sin(_walked * 2.6 / float(_numbers.eye) * 1.5 + PI * i) * 0.6 * fast
		_body.position.y = absf(sin(_walked * 2.6 / float(_numbers.eye) * 1.5)) * 0.06 * fast


func _make() -> void:
	_paint = Shapes.paint(0.38)
	_paint.metallic = 0.5
	_paint.emission_enabled = true
	_paint.emission = Color.WHITE
	_paint.emission_energy_multiplier = 0.0
	_eye_look = Shapes.glow(Color(1.0, 0.16, 0.1), 1.6)
	_body = Node3D.new()
	add_child(_body)
	_part(_once("body", _make_body), _paint, _body)
	_part(_once("eye", _make_eye), _eye_look, _body)
	if kind != "drone":
		var big := float(_numbers.eye) / 1.5
		for side: float in [-1.0, 1.0]:
			var leg := Node3D.new()
			leg.position = Vector3(side * 0.24 * big, 0.82 * big, 0)
			add_child(leg)
			_legs.append(leg)
			_part(_once("leg", _make_leg), _paint, leg)


func _part(mesh: Mesh, look: Material, parent: Node3D) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = look
	parent.add_child(node)


# All robots of a kind share their meshes.
func _once(part: String, make: Callable) -> Mesh:
	var key := kind + part
	if key not in _shared:
		_shared[key] = make.call()
	return _shared[key]


func _make_body() -> Mesh:
	var white := Color(0.86, 0.87, 0.9)
	var dark := Color(0.13, 0.14, 0.18)
	var grey := Color(0.42, 0.44, 0.5)
	if kind == "drone":
		var parts := [
			[Shapes.ball(0.36, 0.6, 28, 14), Shapes.at(0, 0, 0), white], [Shapes.cone(0.27, 0.31, 0.14, 28), Shapes.at(0, 0, -0.25, Vector3(-90, 0, 0)), dark],
			[Shapes.plate(0.2, 0.16, 0.4, 0.04), Shapes.at(0, -0.3, 0.02), grey], [Shapes.cone(0.03, 0.03, 0.36, 12), Shapes.at(0, -0.32, -0.3, Vector3(90, 0, 0)), dark], [Shapes.plate(0.05, 0.26, 0.26, 0.02), Shapes.at(0, 0.32, 0.14, Vector3(24, 0, 0)), Color(0.95, 0.35, 0.1)],
		]
		for side: float in [-1.0, 1.0]:
			var ring := TorusMesh.new()
			ring.inner_radius = 0.21
			ring.outer_radius = 0.28
			ring.rings = 28
			ring.ring_segments = 10
			var tilted := Vector3(0, 0, side * 14.0)
			parts.append([ring, Shapes.at(side * 0.64, 0.08, 0, tilted), white])
			parts.append([Shapes.plate(0.24, 0.07, 0.14, 0.02), Shapes.at(side * 0.38, 0.03, 0, tilted), grey])
			parts.append([Shapes.cone(0.07, 0.05, 0.12, 14), Shapes.at(side * 0.64, 0.08, 0, tilted), dark])
			for i in 3:
				parts.append([Shapes.plate(0.42, 0.012, 0.05, 0.004), Shapes.at(side * 0.64, 0.08, 0, Vector3(0, i * 60.0, side * 14.0)), dark])
		return Shapes.join(parts)
	var brute := kind == "brute"
	var color := Color(0.95, 0.56, 0.08) if brute else white
	var wide := 1.45 if brute else 1.0
	var all := [
		[Shapes.plate(0.38, 0.17, 0.3, 0.04), Shapes.at(0, 0.84, 0), dark], [Shapes.cone(0.15, 0.17, 0.16, 16), Shapes.at(0, 0.95, 0), grey],
		[Shapes.plate(0.62, 0.36, 0.42, 0.08), Shapes.at(0, 1.17, 0), color], [Shapes.plate(0.34, 0.2, 0.05, 0.02), Shapes.at(0, 1.17, -0.2), dark], [Shapes.plate(0.5, 0.08, 0.46, 0.03), Shapes.at(0, 1.35, 0), dark],
		[Shapes.cone(0.09, 0.11, 0.1, 14), Shapes.at(0, 1.4, 0), grey], [Shapes.plate(0.34, 0.24, 0.34, 0.07), Shapes.at(0, 1.52, -0.02), color], [Shapes.plate(0.3, 0.11, 0.06, 0.02), Shapes.at(0, 1.5, -0.18), dark],
		[Shapes.plate(0.42, 0.36, 0.16, 0.04), Shapes.at(0, 1.18, 0.27), grey], [Shapes.cone(0.012, 0.012, 0.34, 6), Shapes.at(0.14, 1.72, 0.08), dark],
	]
	for side: float in [-1.0, 1.0]:
		var out := side * (0.42 if brute else 0.4)
		all.append([Shapes.ball(0.15 * wide, 0.3 * wide, 20, 10), Shapes.at(out, 1.28, 0), color])
		all.append([Shapes.plate(0.12 * wide, 0.05, 0.26 * wide, 0.02), Shapes.at(out + side * 0.03, 1.28 + 0.15 * wide, 0), dark])
		all.append([Shapes.plate(0.1 * wide, 0.26, 0.12 * wide, 0.03), Shapes.at(out + side * 0.04, 1.12, 0), grey])
		all.append([Shapes.plate(0.13 * wide, 0.15 * wide, 0.46, 0.035), Shapes.at(out + side * 0.04, 1.0, -0.2), color])
		all.append([Shapes.cone(0.036 * wide, 0.036 * wide, 0.24, 14), Shapes.at(out + side * 0.04, 1.0, -0.52, Vector3(90, 0, 0)), dark])
		all.append([Shapes.cone(0.052 * wide, 0.052 * wide, 0.05, 14), Shapes.at(out + side * 0.04, 1.0, -0.62, Vector3(90, 0, 0)), grey])
		all.append([Shapes.cone(0.05, 0.08, 0.14, 14), Shapes.at(side * 0.12, 0.98, 0.3), dark])
		if brute: # Heavy plates over the shoulders.
			all.append([Shapes.plate(0.34, 0.09, 0.44, 0.03), Shapes.at(out + side * 0.04, 1.5, 0, Vector3(0, 0, -side * 22.0)), color])
	return _grown(all)


func _make_eye() -> Mesh:
	if kind == "drone":
		return Shapes.join([[Shapes.ball(0.17, 0.26, 20, 10), Shapes.at(0, 0, -0.29), Color.WHITE], [Shapes.cone(0.13, 0.13, 0.02, 14), Shapes.at(0.64, 0.01, 0), Color.WHITE], [Shapes.cone(0.13, 0.13, 0.02, 14), Shapes.at(-0.64, 0.01, 0), Color.WHITE]])
	return _grown([[Shapes.plate(0.24, 0.05, 0.04, 0.015), Shapes.at(0, 1.5, -0.205), Color.WHITE], [Shapes.plate(0.1, 0.1, 0.03, 0.03), Shapes.at(0, 1.18, -0.22, Vector3(0, 0, 45)), Color.WHITE], [Shapes.ball(0.02, 0.04), Shapes.at(0.14, 1.9, 0.08), Color.WHITE]])


func _make_leg() -> Mesh:
	var dark := Color(0.13, 0.14, 0.18)
	var color := Color(0.95, 0.56, 0.08) if kind == "brute" else Color(0.86, 0.87, 0.9)
	return _grown([
		[Shapes.ball(0.1, 0.2, 16, 8), Shapes.at(0, 0, 0), dark], [Shapes.plate(0.17, 0.32, 0.21, 0.05), Shapes.at(0, -0.2, 0.0, Vector3(-8, 0, 0)), color], [Shapes.ball(0.085, 0.17, 16, 8), Shapes.at(0, -0.4, 0.0), dark],
		[Shapes.plate(0.15, 0.32, 0.18, 0.045), Shapes.at(0, -0.56, 0.02, Vector3(8, 0, 0)), color], [Shapes.plate(0.2, 0.09, 0.38, 0.03), Shapes.at(0, -0.775, -0.05), dark], [Shapes.plate(0.12, 0.05, 0.12, 0.02), Shapes.at(0, -0.72, -0.12, Vector3(-20, 0, 0)), Color(0.42, 0.44, 0.5)],
	])


# A brute has the same parts, only larger.
func _grown(parts: Array) -> Mesh:
	for part: Array in parts:
		part[1] = Transform3D(Basis.from_scale(Vector3.ONE * float(_numbers.eye) / 1.5), Vector3.ZERO) * (part[1] as Transform3D)
	return Shapes.join(parts)

#endregion
