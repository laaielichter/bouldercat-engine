class_name CatLooks
extends Node3D
## How a cat looks and moves its legs, tail and ears. It only looks at what the cat does, so it is right for the others too.

const ORANGE := Color(0.93, 0.52, 0.16)
const WHITE := Color(0.97, 0.95, 0.92)
const BLACK := Color(0.13, 0.12, 0.15)
const PINK := Color(0.95, 0.6, 0.62)
## Of each cat: its name, its fur, the color of the rest, how that is spread, and its eyes.
const CATS := [
	["Ginger", ORANGE, Color(0.72, 0.33, 0.07), "stripes", Color(0.35, 0.75, 0.3)],
	["Domino", BLACK, WHITE, "vest", Color(0.95, 0.8, 0.2)],
	["Snow", WHITE, Color(0.86, 0.87, 0.93), "plain", Color(0.25, 0.6, 0.95)],
	["Smokey", Color(0.55, 0.57, 0.62), Color(0.32, 0.33, 0.38), "stripes", Color(0.95, 0.75, 0.2)],
	["Cookie", Color(0.93, 0.84, 0.7), Color(0.32, 0.2, 0.14), "points", Color(0.3, 0.65, 0.95)],
	["Patches", WHITE, ORANGE, "patches", Color(0.4, 0.75, 0.35)],
	["Honey", Color(0.96, 0.76, 0.4), WHITE, "vest", Color(0.5, 0.65, 0.2)],
	["Velvet", Color(0.42, 0.36, 0.55), Color(0.75, 0.7, 0.85), "vest", Color(0.6, 0.95, 0.75)],
]

static var _fur: StandardMaterial3D

var cat: Cat
var _body := Node3D.new() # Everything but the ring, so that it can be stretched and tilted.
var _head: MeshInstance3D
var _tail: Array[MeshInstance3D] = []
var _legs: Array[MeshInstance3D] = []
var _stars: Array[MeshInstance3D] = []
var _ring: MeshInstance3D
var _label := Label3D.new()
var _arrow: MeshInstance3D
var _steps := 0.0
var _time := 0.0
var _squash := 0.0
var _squash_speed := 0.0
var _fell := 0.0
var _pounced := false
var _swims := 0.0


func _ready() -> void:
	cat = get_parent()
	_time = cat.number * 1.7
	var kind: Array = CATS[cat.number]
	scale = Vector3.ONE * 1.25
	add_child(_body)
	_part(Shapes.join([
		[Shapes.ball(0.31, 28, 18), Shapes.at(0, 0.38, 0.06, Vector3(4, 0, 0), Vector3(1.0, 0.92, 1.38)), _color.bind(kind, "body")],
		[Shapes.ball(0.2, 14, 8), Shapes.at(0, 0.46, -0.24), _color.bind(kind, "body")]], _get_fur()), _body, Vector3.ZERO)
	_head = _part(_make_head(kind), _body, Vector3(0, 0.62, -0.32))
	var parent: Node3D = _body
	for i in 4: # Each piece of the tail hangs on the one before it, so it bends like one.
		var piece := _part(Shapes.join([[Shapes.ball(0.085 - i * 0.008, 12, 8), Shapes.at(0, 0, 0.09, Vector3.ZERO, Vector3(1, 1, 1.7)), kind[2] if kind[3] == "points" or (i == 3 and kind[3] != "plain") or (kind[3] == "stripes" and i % 2) else kind[1]]], _get_fur()), parent, Vector3(0, 0.5, 0.42) if i == 0 else Vector3(0, 0, 0.17))
		_tail.append(piece)
		parent = piece
	for i in 4:
		_legs.append(_part(Shapes.join([
			[Shapes.cone(0.085, 0.075, 0.24, 12), Shapes.at(0, -0.12, 0), kind[1]],
			[Shapes.ball(0.1, 12, 8), Shapes.at(0, -0.22, -0.03, Vector3.ZERO, Vector3(1, 0.7, 1.25)), kind[1] if kind[3] == "plain" or kind[3] == "stripes" else kind[2]]], _get_fur()), _body, Vector3(-0.17 if i % 2 else 0.17, 0.3, -0.2 if i < 2 else 0.34)))
	for i in 3:
		_stars.append(_part(Shapes.join([[Shapes.ball(0.06, 5, 3), Transform3D.IDENTITY, Color(1, 0.85, 0.2)]], _glow()), self, Vector3.ZERO))
	_ring = _part(Shapes.join([[Shapes.ring(0.34, 0.62), Shapes.at(0, 0, 0, Vector3.ZERO, Vector3(1, 1.1, 1.15)), func(point: Vector3) -> Color: return Color(0.92, 0.2, 0.18) if sin(atan2(point.x, point.z) * 4.0) > 0.0 else WHITE]]), self, Vector3(0, 0.12, 0))
	_label.text = kind[0]
	_label.position.y = 1.55
	_label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_label.no_depth_test = true
	_label.font_size = 56
	_label.pixel_size = 0.0065
	_label.outline_size = 18
	_label.outline_modulate = Color(0, 0, 0, 0.55)
	add_child(_label)
	_arrow = _part(Shapes.join([[Shapes.cone(0.2, 0.0, 0.3, 4), Transform3D.IDENTITY, Color(1, 0.9, 0.25)]], _glow()), self, Vector3.ZERO)


# The middle of the head is where it turns.
static func _make_head(kind: Array) -> ArrayMesh:
	var parts := [[Shapes.ball(0.35, 36, 24), Shapes.at(0, 0.16, -0.06, Vector3.ZERO, Vector3(1.08, 0.9, 0.95)), _color.bind(kind, "head")]]
	for side: float in [-1.0, 1.0]:
		var ear: Color = kind[2] if kind[3] == "points" or (kind[3] == "patches" and side > 0) else kind[1]
		parts.append([Shapes.cone(0.015, 0.15, 0.28, 12), Shapes.at(side * 0.22, 0.47, -0.02, Vector3(0, 0, -side * 16), Vector3(1, 1, 0.6)), ear])
		parts.append([Shapes.cone(0.01, 0.1, 0.2, 10), Shapes.at(side * 0.215, 0.455, -0.055, Vector3(-4, 0, -side * 16), Vector3(1, 1, 0.5)), PINK])
		parts.append([Shapes.ball(0.085, 14, 8), Shapes.at(side * 0.14, 0.2, -0.335, Vector3(0, -side * 22, 0), Vector3(0.95, 1.2, 0.5)), kind[4]])
		parts.append([Shapes.ball(0.055, 12, 8), Shapes.at(side * 0.138, 0.2, -0.365, Vector3(0, -side * 22, 0), Vector3(0.8, 1.45, 0.4)), Color(0.03, 0.03, 0.04)])
		parts.append([Shapes.ball(0.02, 8, 4), Shapes.at(side * 0.12, 0.245, -0.392), Color.WHITE])
		parts.append([Shapes.ball(0.085, 14, 8), Shapes.at(side * 0.055, 0.065, -0.35, Vector3.ZERO, Vector3(1, 0.8, 0.75)), kind[2] if kind[3] == "points" else WHITE])
		for i in 2: # Whiskers.
			parts.append([Shapes.cone(0.004, 0.004, 0.24, 3), Shapes.at(side * 0.24, 0.05 + i * 0.045, -0.36, Vector3(0, side * 14, 86 + side * (i * 12 - 4))), Color(1, 1, 1)])
	parts.append([Shapes.ball(0.034, 10, 6), Shapes.at(0, 0.115, -0.415, Vector3.ZERO, Vector3(1.2, 0.8, 0.8)), PINK])
	return Shapes.join(parts, _get_fur())


static func _color(point: Vector3, kind: Array, where: String) -> Color:
	var rest := false
	match kind[3]:
		"stripes":
			rest = sin(point.z * 34.0) > 0.35 and point.y > 0.42 if where == "body" else point.y > 0.3 and absf(point.x) < 0.17 and sin(absf(point.x) * 62.0 + 1.5) > 0.2 and point.z < 0.12
		"vest":
			rest = point.y < 0.33 or point.z < -0.3 if where == "body" else point.z < -0.2 and absf(point.x) < 0.14 - point.y * 0.3
		"points":
			rest = where == "head" and Vector2(point.x, point.y - 0.12).length() < 0.24 and point.z < -0.1
		"patches":
			rest = Vector3(point.x - 0.2, point.y - 0.6, point.z - 0.15).length() < 0.3 if where == "body" else point.x > 0.06 and point.y > 0.1
	return kind[2] if rest else kind[1]


static func _get_fur() -> StandardMaterial3D:
	if not _fur:
		_fur = Shapes.paint(0.85)
		_fur.rim_enabled = true # Light catches in the hairs at the edge.
		_fur.rim = 0.5
		_fur.rim_tint = 0.6
	return _fur


static func _glow() -> StandardMaterial3D:
	var look := Shapes.paint()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return look


func _part(mesh: Mesh, parent: Node3D, place: Vector3) -> MeshInstance3D:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.position = place
	parent.add_child(node)
	return node


func _process(delta: float) -> void:
	_time += delta
	var mine := cat.sync.is_mine()
	var flat := Vector2(cat.velocity.x, cat.velocity.z).length()
	var stands := cat.sync.on_floor
	_label.visible = not mine
	_arrow.visible = mine and not cat.wet
	_arrow.position.y = 1.65 + 0.08 * sin(_time * 5.0)
	_arrow.rotation.y = _time * 2.0
	_swims = move_toward(_swims, 1.0 if cat.wet else 0.0, delta * 2.0)
	_ring.visible = cat.wet

	# It is flattened when it lands and stretched when it jumps, and springs back.
	if stands and _fell < -4.0:
		_squash_speed += _fell * 0.55
		cat.game.sounds.play_at("land", cat.position)
	elif not stands and cat.velocity.y > 7.0 and _fell < 4.0:
		_squash_speed += 5.0
		cat.game.sounds.play_at("jump", cat.position)
	_fell = 0.0 if stands else cat.velocity.y
	_squash_speed += (-_squash * 260.0 - _squash_speed * 16.0) * delta
	_squash = clampf(_squash + _squash_speed * delta, -0.4, 0.4)
	if cat.pounce > 0.0 and not _pounced:
		cat.game.sounds.play_at("pounce", cat.position)
	_pounced = cat.pounce > 0.0
	var long := 0.35 if _pounced else 0.0
	_body.scale = _body.scale.lerp(Vector3(1.0 - _squash * 0.6 - long * 0.4, 1.0 + _squash - long * 0.5, 1.0 - _squash * 0.6 + long), minf(delta * 30.0, 1.0))

	_steps += flat * delta * 2.3
	var run := clampf(flat / Cat.SPEED, 0.0, 1.0) if stands else 0.0
	var paddle := sin(_time * 7.0) * 0.5 * _swims
	for i in 4:
		var turn := sin(_steps * TAU * 0.5 + (0.0 if i in [0, 3] else PI)) * 0.85 * run + paddle * (1.0 if i % 2 else -1.0)
		if not stands and not cat.wet: # In the air the legs reach out.
			turn = (-0.9 if i < 2 else 0.9) * clampf(0.5 + absf(cat.velocity.y) * 0.08, 0.0, 1.0)
		_legs[i].rotation.x = lerp_angle(_legs[i].rotation.x, turn, minf(delta * 25.0, 1.0))
	_body.position.y = absf(sin(_steps * TAU * 0.5)) * 0.07 * run
	var tilt := clampf(-cat.velocity.y * 0.045, -0.5, 0.5) if not stands and not cat.wet else -0.05 * run
	if cat.wet: # On the waves, half in its ring.
		var water: BcWater = cat.game.water
		var high := water.height_at(cat.global_position.x, cat.global_position.z)
		_body.position.y = high - cat.position.y - 0.1
		_ring.position.y = _body.position.y + 0.28
		tilt = 0.12 + 0.08 * sin(_time * 1.7)
	_body.rotation = Vector3(lerp_angle(_body.rotation.x, -tilt, minf(delta * 14.0, 1.0)), 0.0, 0.0)
	if cat.dizzy > 0.0:
		_body.rotation.z = sin(_time * 24.0) * 0.35 * minf(cat.dizzy * 2.0, 1.0)

	_head.rotation = Vector3(0.12 * sin(_time * 2.1) - tilt * 0.4, 0.25 * sin(_time * 0.7) * (1.0 - run), sin(_steps * TAU * 0.5) * 0.06 * run)
	for i in 4:
		var calm := sin(_time * 2.6 - i * 0.7) * 0.3
		_tail[i].rotation = Vector3((-0.75 if i == 0 else -0.28) * (1.0 - 0.6 * run) + (0.5 if i == 0 and cat.dizzy > 0.0 else 0.0), calm * (1.0 - 0.5 * run) + sin(_steps * TAU * 0.5 - i) * 0.2 * run, 0.0)
	for i in 3:
		_stars[i].visible = cat.dizzy > 0.0
		var way := _time * 7.0 + i * TAU / 3.0
		_stars[i].position = Vector3(sin(way) * 0.42, 1.32 + 0.05 * sin(way * 2.0), cos(way) * 0.42 - 0.3)
