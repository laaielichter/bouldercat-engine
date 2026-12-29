class_name Island
extends Node3D
## An island of columns with six sides, that sink into the sea one by one. Which ones, and when, is told by main.gd.
## All that happens to a tile follows from the tick in which it sinks, so it looks the same for everybody.

const SIZE := 1.5 # Meters from the middle of a tile to a corner.
const RINGS := 5 # Around the tile in the middle.
const TOP := 2.4 # Meters above the sea.
const SHAKES := 80 # So many ticks a tile shakes before it sinks. That is the time to get away.
const NEVER := 1 << 30
const GREENS := [Color(0.42, 0.7, 0.2), Color(0.52, 0.76, 0.23), Color(0.34, 0.62, 0.2)]
const SAND := Color(0.95, 0.77, 0.48)
const MEADOWS := 5 # Kinds of tiles with grass. After those come the beaches.
const KINDS := 8
const PALM := 7
const PALMS := [Vector2i(5, -5), Vector2i(-1, -4), Vector2i(-5, 1), Vector2i(4, 1)] # The cells with a palm.

## Of each tile: the middle of its top.
var places := PackedVector3Array()
## Of each tile: the tick in which it sinks.
var sinks := PackedInt32Array()
## The tick in which the island came up out of the sea.
var rose_at := -1000

var _numbers := {} # Of each cell: the number of its tile.
var _shapes: Array[CollisionShape3D] = []
var _meshes: Array[MultiMesh] = []
var _spots: Array[Vector2i] = [] # Of each tile: which mesh, and where in it.


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF # What moves here follows from the time.
	var solid := ConvexPolygonShape3D.new()
	var corners := PackedVector3Array()
	for side in 6:
		corners.append(Shapes.corner(side) * SIZE)
		corners.append(Shapes.corner(side) * SIZE + Vector3.DOWN * 4.0)
	solid.points = corners
	var trunk := CylinderShape3D.new()
	trunk.radius = 0.16
	trunk.height = 4.0
	var counts := PackedInt32Array()
	counts.resize(KINDS)
	var random := RandomNumberGenerator.new()
	random.seed = 5 # The same island for everybody.
	for q in range(-RINGS, RINGS + 1):
		for r in range(maxi(-RINGS, -q - RINGS), mini(RINGS, -q + RINGS) + 1):
			var number := places.size()
			_numbers[Vector2i(q, r)] = number
			var ring := maxi(maxi(absi(q), absi(r)), absi(q + r))
			# A little higher in the middle, and never so much that a cat has to jump.
			places.append(Vector3(SIZE * sqrt(3.0) * (q + r / 2.0), TOP - ring * 0.05 + random.randf() * 0.05, SIZE * 1.5 * r))
			sinks.append(NEVER)
			var body := StaticBody3D.new()
			var shape := CollisionShape3D.new()
			shape.shape = solid
			body.position = places[number]
			body.add_child(shape)
			add_child(body)
			_shapes.append(shape)
			var kind := MEADOWS + random.randi() % 2 if ring == RINGS else random.randi() % MEADOWS
			if Vector2i(q, r) in PALMS:
				kind = PALM
				var stem := CollisionShape3D.new()
				stem.shape = trunk
				stem.position.y = 2.0
				body.add_child(stem)
			_spots.append(Vector2i(kind, counts[kind]))
			counts[kind] += 1
	var bank := MeshInstance3D.new() # Sand below the island. It makes the water light there.
	bank.mesh = Shapes.join([[Shapes.ball(1.0, 48, 16), Shapes.at(0, -12.2, 0, Vector3.ZERO, Vector3(30, 10, 30)), Color(1.0, 0.86, 0.6)]])
	bank.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(bank)
	for kind in KINDS:
		var node := MultiMeshInstance3D.new()
		node.multimesh = MultiMesh.new()
		node.multimesh.transform_format = MultiMesh.TRANSFORM_3D
		node.multimesh.use_colors = true
		node.multimesh.mesh = _tile(kind)
		node.multimesh.instance_count = counts[kind]
		node.custom_aabb = AABB(Vector3(-20, -8, -20), Vector3(40, 14, 40))
		_meshes.append(node.multimesh)
		add_child(node)


## The number of the tile under a place, or -1 beside the island. It may have sunk already.
func tile_at(place: Vector3) -> int:
	var r := place.z / (SIZE * 1.5)
	var q := place.x / (SIZE * sqrt(3.0)) - r / 2.0
	var cell := Vector2i(roundi(q), roundi(r))
	var off := Vector3(absf(cell.x - q), absf(cell.y - r), absf(roundi(-q - r) + q + r)) # The one that is rounded most follows from the others.
	if off.x > off.y and off.x > off.z:
		cell.x = -cell.y - roundi(-q - r)
	elif off.y > off.z:
		cell.y = -cell.x - roundi(-q - r)
	return _numbers.get(cell, -1)


## How many ticks a tile still stands. 0: it is gone.
func stands(tile: int) -> int:
	return maxi(sinks[tile] - BcNet.it.tick, 0) if tile >= 0 else 0


func _physics_process(_delta: float) -> void:
	for tile in _shapes.size():
		var gone := BcNet.it.tick >= sinks[tile]
		if _shapes[tile].disabled != gone:
			for shape: CollisionShape3D in _shapes[tile].get_parent().get_children():
				shape.disabled = gone


func _process(_delta: float) -> void:
	var now := BcNet.it.tick + Engine.get_physics_interpolation_fraction()
	for tile in places.size():
		var place := places[tile]
		var bright := 1.0 + 0.1 * sin(tile * 2.4) # No two are quite the same.
		var color := Color(bright, bright, bright)
		var turned := Basis(Vector3.UP, (tile % 6) * TAU / 6.0)
		# It comes up from the middle outwards.
		var up := clampf((now - rose_at) / 45.0 - Vector2(place.x, place.z).length() * 0.045, 0.0, 1.0)
		place.y -= 7.0 * pow(1.0 - up, 3.0)
		var left := sinks[tile] - now
		if left <= 0.0:
			var gone := minf(-left / 60.0, 1.5)
			place.y -= 9.0 * gone * gone + 0.15
			turned = Basis(Vector3(sin(tile), 0, cos(tile)), gone * 0.25) * turned
		elif left < SHAKES:
			var part := 1.0 - left / SHAKES
			place += Vector3(sin(now * 1.9 + tile), 0.0, cos(now * 2.3 + tile)) * 0.05 * part
			place.y -= 0.15 * part + 0.03 * sin(now * 1.3)
			color = color.lerp(Color(2.1, 0.8, 0.45), 0.25 + 0.6 * part * (0.5 + 0.5 * sin(now * (0.25 + part * 0.35))))
		var spot := _spots[tile]
		_meshes[spot.x].set_instance_transform(spot.y, Transform3D(turned, place))
		_meshes[spot.x].set_instance_color(spot.y, color)


# Grass or sand, on earth, on rock, and what lies and grows on it.
static func _tile(kind: int) -> ArrayMesh:
	var random := RandomNumberGenerator.new()
	random.seed = kind + 3
	var top: Color = SAND if kind >= MEADOWS else GREENS[kind % 3]
	var parts := [
		[Shapes.column([[-0.36, SIZE * 0.95], [-0.3, SIZE * 0.985], [-0.07, SIZE * 0.985], [0.0, SIZE * 0.945]]), Transform3D.IDENTITY, top],
		[Shapes.column([[-1.5, SIZE * 0.9], [-0.3, SIZE * 0.94]]), Transform3D.IDENTITY, Color(0.62, 0.4, 0.24)],
		[Shapes.column([[-1.95, SIZE * 0.94], [-1.45, SIZE * 0.93]]), Transform3D.IDENTITY, Color(0.8, 0.64, 0.44)],
		[Shapes.column([[-6.0, SIZE * 0.8], [-1.9, SIZE * 0.92]]), Transform3D.IDENTITY, Color(0.56, 0.5, 0.47)]]
	for i in 9: # It hangs over the edge.
		var place := _somewhere(random, 0.84 * SIZE, 0.84 * SIZE)
		parts.append([Shapes.cone(0.16, 0.0, random.randf_range(0.3, 0.5), 5), Shapes.at(place.x, -0.42, place.z), top])
	if kind >= MEADOWS:
		for i in 5: # Shells and pebbles.
			var place := _somewhere(random, 0.3, 1.15)
			parts.append([Shapes.ball(random.randf_range(0.05, 0.1), 7, 4), Shapes.at(place.x, 0.01, place.z, Vector3(0, i * 60, 0), Vector3(1.3, 0.6, 0.9)), [Color(1.0, 0.93, 0.88), Color(0.95, 0.68, 0.6), Color(0.72, 0.67, 0.62)][i % 3]])
		if kind == MEADOWS: # A starfish.
			for arm in 5:
				var way := arm * TAU / 5.0
				parts.append([Shapes.cone(0.0, 0.07, 0.24, 6), Shapes.at(0.4 + sin(way) * 0.1, 0.03, 0.3 + cos(way) * 0.1, Vector3(90, rad_to_deg(way), 0), Vector3(1, 1, 0.5)), Color(0.95, 0.4, 0.25)])
		if kind == PALM:
			_add_palm(parts)
		return Shapes.join(parts)
	for i in [0, 7, 2, 0, 4][kind]: # Flowers.
		var place := _somewhere(random, 0.5, 1.1)
		var color: Color = [Color(1.0, 0.97, 0.94), Color(1.0, 0.75, 0.15), Color(0.98, 0.42, 0.6)][(i + kind) % 3]
		parts.append([Shapes.cone(0.012, 0.012, 0.2, 4), Shapes.at(place.x, 0.1, place.z), Color(0.3, 0.55, 0.15)])
		for leaf in 5:
			var way := leaf * TAU / 5.0
			parts.append([Shapes.ball(0.05, 6, 4), Shapes.at(place.x + sin(way) * 0.06, 0.21, place.z + cos(way) * 0.06, Vector3.ZERO, Vector3(1, 0.4, 1)), color])
		parts.append([Shapes.ball(0.035, 6, 3), Shapes.at(place.x, 0.225, place.z), Color(0.95, 0.6, 0.1)])
	for i in 3 if kind == 2 else 0: # Stones.
		var place := _somewhere(random, 0.9, 0.9)
		parts.append([Shapes.ball(random.randf_range(0.1, 0.2), 7, 4), Shapes.at(place.x, 0.03, place.z, Vector3(0, i * 50, 0), Vector3(1.2, 0.7, 0.9)), Color(0.7, 0.68, 0.66)])
	for i in 6 if kind == 4 else 0: # A bush, so low that a cat walks through.
		var place := Vector3(0.75, 0.0, -0.55) + _somewhere(random, 0.0, 0.3)
		parts.append([Shapes.ball(random.randf_range(0.14, 0.24), 8, 5), Shapes.at(place.x, 0.1, place.z), GREENS[2].lerp(GREENS[0], random.randf())])
	for i in 22 if kind == 3 else 9:
		var place := _somewhere(random, 0.2, 1.25)
		parts.append([Shapes.cone(0.0, 0.04, random.randf_range(0.14, 0.3), 4), Shapes.at(place.x, 0.09, place.z, Vector3(random.randf_range(-20, 20), 0, random.randf_range(-20, 20))), GREENS[(kind + 1) % 3]])
	return Shapes.join(parts)


static func _somewhere(random: RandomNumberGenerator, from: float, to: float) -> Vector3:
	return Vector3.BACK.rotated(Vector3.UP, random.randf() * TAU) * random.randf_range(from, to)


# Its stem bends a little, and its leaves hang down in seven pieces each.
static func _add_palm(parts: Array) -> void:
	var place := Vector3.ZERO
	for i in 9:
		parts.append([Shapes.cone(0.12 - i * 0.004, 0.16 - i * 0.006, 0.46, 9), Shapes.at(place.x, place.y + 0.2, place.z, Vector3(0, 0, -i * 2.0)), Color(0.6, 0.43, 0.27) if i % 2 else Color(0.53, 0.37, 0.23)])
		place += Vector3(i * 0.016, 0.41, 0.0)
	for i in 3:
		parts.append([Shapes.ball(0.13, 9, 6), Shapes.at(place.x + sin(i * 2.1) * 0.15, place.y - 0.12, place.z + cos(i * 2.1) * 0.15), Color(0.42, 0.26, 0.14)])
	for leaf in 8:
		var way := leaf * TAU / 8.0 + 0.2
		var from := place
		for i in 7:
			var down := -22.0 + i * 15.0
			var step := Vector3(sin(way) * cos(deg_to_rad(down)), -sin(deg_to_rad(down)), cos(way) * cos(deg_to_rad(down))) * 0.3
			var wide: float = [0.16, 0.3, 0.38, 0.38, 0.32, 0.22, 0.1][i]
			parts.append([Shapes.ball(0.5, 6, 4), Shapes.at(from.x + step.x / 2.0, from.y + step.y / 2.0, from.z + step.z / 2.0, Vector3(down, rad_to_deg(way), 0), Vector3(wide, 0.05, 0.36)), GREENS[2].lerp(GREENS[1], i / 7.0)])
			from += step
