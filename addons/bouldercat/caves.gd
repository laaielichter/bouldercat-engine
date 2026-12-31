class_name BcCaves
extends Node3D
## A part of the world with caves and overhangs, in which can be dug. BcTerrain has one height at each place, so it can't have
## these; here it leaves a gap, and this fills it with ground of any shape. What Unreal calls Mesh Terrain, and what others
## call voxels. See docs/open-worlds.md.
##
## Keep it at the origin, without rotation or scale.

const CELLS := 16 # Along one side of a block.
const ROW := CELLS + 2 # Points along one side: one more on each side, so that blocks fit together.
const EDGE := 2.5 # So many squares along the sides and the bottom always stay solid.

## Something was dug away or filled up.
signal changed(place: Vector3, radius: float)

## The ground around it. Empty: everything in area is solid, up to flat ground at y = 0.
@export var terrain: BcTerrain
## Where it is. It has to reach above the highest ground in it. Its sides are moved to the squares of the terrain.
@export var area := AABB(Vector3(-32, -32, -32), Vector3(64, 64, 64))
## How fine it is, in meters. Half as large is eight times the work.
@export_range(0.1, 10.0) var square := 1.0
@export var caves_seed := 1
## About how wide the tunnels are, in meters. 0: no caves by itself.
@export var cave_width := 5.0
## About how far tunnels are from each other.
@export var cave_spacing := 30.0
@export var rock_color := Color(0.42, 0.38, 0.34)
@export var floor_color := Color(0.36, 0.31, 0.25)
## Empty: the colors above, and those of the terrain where its surface was.
@export var material: Material
## What it has to be solid for. Empty: the current camera.
@export var follow: Array[Node3D] = []
@export var collision_distance := 24.0

## The shape, in the place of caves by itself: func(place: Vector3) -> float. Above 0 is ground and below 0 is air, and the
## number is about how many meters it is to the surface. It runs on several threads at once, so it may only read. Set it in
## _ready() of the scene.
var shape := Callable()
## Everything that was dug and filled: place, radius, and 1.0 for filled or -1.0 for dug. Put it in a saved game, and set
## it again before the first frame.
var changes: Array[PackedFloat32Array] = []

var _blocks: Dictionary[Vector3i, _Block] = {}
var _begin := Vector3.ZERO # The corner of the first block.
var _size := Vector3i.ZERO # How many blocks there are.
var _inside := AABB() # What can be changed.
var _one := FastNoiseLite.new()
var _two := FastNoiseLite.new()
var _always_wait := false
var _made := false
var _dirty: Dictionary[Vector3i, bool] = {}
var _seen: Array[Vector3] = []


class _Block:
	extends RefCounted
	var key := Vector3i.ZERO
	var numbers := PackedFloat32Array() # Above 0 is ground, for ROW x ROW x ROW points.
	var arrays := []
	var faces := PackedVector3Array()
	var task := -1
	var is_air := false # Nothing but air.
	var drawn: MeshInstance3D
	var body: StaticBody3D


func _init() -> void:
	process_physics_priority = -105 # Just after BcTerrain.
	add_to_group(&"bouldercat_ground") # For BcPaths.


func _ready() -> void:
	_always_wait = BcWorld.must_be_the_same()
	_prepare()
	if terrain:
		terrain.add_caves(self)


## Where the terrain is left out, in x and z.
func gap() -> Rect2:
	return Rect2(area.position.x, area.position.z, area.size.x, area.size.z)


func covers(x: float, z: float) -> bool:
	return gap().has_point(Vector2(x, z))


## The shape without what was dug: above 0 is ground.
func density_at(place: Vector3) -> float:
	if shape.is_valid():
		return shape.call(place)
	var ground := (terrain.height_at(place.x, place.z) if terrain else 0.0) - place.y
	if cave_width <= 0.0 or ground < -square * 2.0:
		return ground
	# Two noises are both 0 along long winding lines. Those lines are the tunnels.
	var line := Vector2(_one.get_noise_3dv(place), _two.get_noise_3dv(place)).length() * cave_spacing * 0.4 - cave_width * 0.5
	# Solid along the sides and the bottom, so that no tunnel ends in nothing.
	var side := minf(minf(place.x - area.position.x, area.end.x - place.x), minf(place.z - area.position.z, area.end.z - place.z))
	side = minf(side, place.y - area.position.y) - square * EDGE
	return minf(ground, maxf(line, -side))


## Whether a place is in the ground now, with what was dug.
func is_solid(place: Vector3) -> bool:
	if not _made:
		_make_all()
	var at := (place - _begin) / square
	var key := Vector3i((at / CELLS).floor())
	if not _blocks.has(key):
		return density_at(place) > 0.0
	var block := _blocks[key]
	_wait(block)
	at -= Vector3(key * CELLS)
	var low := Vector3i(at.floor())
	var part := at - Vector3(low)
	var sum := 0.0
	for corner in 8:
		var step := Vector3i(corner & 1, corner >> 1 & 1, corner >> 2)
		var share := (part.x if step.x else 1.0 - part.x) * (part.y if step.y else 1.0 - part.y) * (part.z if step.z else 1.0 - part.z)
		sum += share * block.numbers[_at(low + step)]
	return sum > 0.0


## What is solid now in a part seen from above, also far from what it follows: [triangles, where they are] for each block.
func solid_in(part: Rect2) -> Array:
	if not _made:
		_make_all()
	var found := []
	var width := CELLS * square
	for block: _Block in _blocks.values():
		var corner := _corner(block)
		if part.intersects(Rect2(corner.x, corner.z, width, width)):
			if block.task < 0 and _dirty.has(block.key): # Dug in this frame, and not drawn again yet.
				_draw(block)
			_wait(block)
			if not block.faces.is_empty():
				found.append([block.faces, corner])
	return found


## Whether solid_in() has to wait for other threads.
func is_busy() -> bool:
	return not _made or not _dirty.is_empty() or _blocks.values().any(func(block: _Block) -> bool: return block.task >= 0)


## The highest ground at x and z now, seen from above. For what lies on it, such as water.
func top_at(x: float, z: float) -> float:
	if not _made:
		_make_all()
	var at := (Vector3(x, 0.0, z) - _begin) / square
	var low := Vector2i(floori(at.x), floori(at.z))
	var part := Vector2(at.x - low.x, at.z - low.y)
	var y := _size.y * CELLS - 1
	var above := -INF # The point above it, which is air.
	while y >= 0:
		@warning_ignore("integer_division")
		var key := Vector3i(floori(low.x / float(CELLS)), y / CELLS, floori(low.y / float(CELLS)))
		if not _blocks.has(key):
			return terrain.height_at(x, z) if terrain else 0.0
		var block := _blocks[key]
		_wait(block)
		if block.is_air:
			y = key.y * CELLS - 1
			above = -square
			continue
		var i := _at(Vector3i(low.x - key.x * CELLS, y - key.y * CELLS, low.y - key.z * CELLS))
		var here := lerpf(lerpf(block.numbers[i], block.numbers[i + 1], part.x), lerpf(block.numbers[i + ROW * ROW], block.numbers[i + ROW * ROW + 1], part.x), part.y)
		if here > 0.0:
			return _begin.y + (y + here / (here - above)) * square
		above = here
		y -= 1
	return area.position.y


## Digs a ball out of the ground. Not through the sides or the bottom of the area.
func dig(place: Vector3, radius: float) -> void:
	_change(place, radius, -1.0)


## Fills a ball with ground.
func fill(place: Vector3, radius: float) -> void:
	_change(place, radius, 1.0)


## For BcSave.
func save_state() -> Dictionary:
	return {"changes": changes}


func load_state(state: Dictionary) -> void:
	changes.assign(state.get("changes", []))
	if _made: # Everything again.
		for block: _Block in _blocks.values():
			_finish(block)
			block.task = WorkerThreadPool.add_task(_make.bind(block, changes.duplicate()), true, "BcCaves")
		_dirty.clear()


func _change(place: Vector3, radius: float, way: float) -> void:
	var change := PackedFloat32Array([place.x, place.y, place.z, radius, way])
	changes.append(change)
	if _made:
		var reach := Vector3.ONE * (radius + square * 4.0) # Blocks share the points on their sides.
		var first := Vector3i(((place - reach - _begin) / square / CELLS).floor()).clamp(Vector3i.ZERO, _size - Vector3i.ONE)
		var last := Vector3i(((place + reach - _begin) / square / CELLS).floor()).clamp(Vector3i.ZERO, _size - Vector3i.ONE)
		for z in range(first.z, last.z + 1):
			for y in range(first.y, last.y + 1):
				for x in range(first.x, last.x + 1):
					var block := _blocks[Vector3i(x, y, z)]
					_wait(block)
					_apply(block, change)
					_dirty[block.key] = true
	changed.emit(place, radius)
	BcPaths.tell(self, place, radius)
	if terrain:
		terrain.caves_changed.emit(place, radius)


func _prepare() -> void:
	var step := terrain.step() if terrain else square
	var low := Vector2(area.position.x, area.position.z).snappedf(step)
	var high := Vector2(area.end.x, area.end.z).snappedf(step)
	area = AABB(Vector3(low.x, area.position.y, low.y), Vector3(high.x - low.x, area.size.y, high.y - low.y))
	# One square more around it, so that it lies just over the edge of the terrain and no light comes through.
	_begin = area.position - Vector3.ONE * square
	_size = Vector3i(((area.size / square + Vector3.ONE * 2.0) / CELLS).ceil())
	var edge := square * EDGE
	_inside = AABB(area.position + Vector3.ONE * edge, area.size - Vector3(edge * 2.0, edge, edge * 2.0))
	for one: FastNoiseLite in [_one, _two]:
		one.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		one.frequency = 0.5 / cave_spacing
		one.fractal_type = FastNoiseLite.FRACTAL_NONE
	_one.seed = caves_seed
	_two.seed = caves_seed + 1000


func _make_all() -> void:
	_made = true
	if terrain:
		terrain.height_at(0.0, 0.0) # Lets the ground get ready here, before other threads ask it something.
	var until_now := changes.duplicate() # The threads read this one, while more can be dug.
	for z in _size.z:
		for y in _size.y:
			for x in _size.x:
				var block := _Block.new()
				block.key = Vector3i(x, y, z)
				_blocks[block.key] = block
				block.task = WorkerThreadPool.add_task(_make.bind(block, until_now), true, "BcCaves")


func _physics_process(_delta: float) -> void:
	# At the start everything is waited for, because the terrain has its gap already.
	var first := not _made
	if first:
		_make_all()
	for key in _dirty:
		var block := _blocks[key]
		_finish(block)
		block.task = WorkerThreadPool.add_task(_draw.bind(block), true, "BcCaves")
	_dirty.clear()
	var places := BcWorld.places_of(follow, self)
	var moved := places.size() != _seen.size()
	for i in places.size():
		moved = moved or places[i].distance_squared_to(_seen[i]) > 1.0
	if moved:
		_seen = places
	for block: _Block in _blocks.values():
		if block.task >= 0 and (first or _always_wait or WorkerThreadPool.is_task_completed(block.task)):
			_finish(block)
			_show(block)
			_make_solid(block, true)
		elif moved:
			_make_solid(block, false)


func _show(block: _Block) -> void:
	if block.arrays.is_empty():
		if block.drawn:
			block.drawn.queue_free()
			block.drawn = null
		return
	if not block.drawn:
		block.drawn = MeshInstance3D.new()
		block.drawn.position = _corner(block)
		if not material:
			var plain := StandardMaterial3D.new()
			plain.vertex_color_use_as_albedo = true
			plain.vertex_color_is_srgb = true
			plain.roughness = 1.0
			material = plain
		block.drawn.material_override = material
		add_child(block.drawn)
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, block.arrays)
	block.drawn.mesh = mesh


func _make_solid(block: _Block, again: bool) -> void:
	var box := AABB(_corner(block), Vector3.ONE * CELLS * square)
	var near := _seen.any(func(place: Vector3) -> bool: return place.clamp(box.position, box.end).distance_to(place) < collision_distance)
	if block.body and (again or not near):
		block.body.queue_free()
		remove_child(block.body)
		block.body = null
	if near and not block.body and not block.faces.is_empty():
		var ground := ConcavePolygonShape3D.new()
		ground.set_faces(block.faces)
		var collision := CollisionShape3D.new()
		collision.shape = ground
		block.body = StaticBody3D.new()
		block.body.position = box.position
		block.body.add_child(collision)
		add_child(block.body)


func _corner(block: _Block) -> Vector3:
	return _begin + Vector3(block.key * CELLS) * square


func _finish(block: _Block) -> void:
	if block.task >= 0:
		WorkerThreadPool.wait_for_task_completion(block.task)
		block.task = -1


## For whoever asks something of a block before it was shown. It is shown in the next frame.
func _wait(block: _Block) -> void:
	if block.task >= 0:
		_finish(block)
		_dirty[block.key] = true


func _exit_tree() -> void:
	for block: _Block in _blocks.values():
		_finish(block)
	if terrain and is_instance_valid(terrain) and not terrain.is_queued_for_deletion():
		terrain.remove_caves(self)


# On other threads.

static func _at(point: Vector3i) -> int:
	return (point.z + 1) * ROW * ROW + (point.y + 1) * ROW + point.x + 1


func _make(block: _Block, until_now: Array[PackedFloat32Array]) -> void:
	var corner := _corner(block)
	block.numbers.resize(ROW * ROW * ROW)
	var i := 0
	for z in range(-1, CELLS + 1):
		for y in range(-1, CELLS + 1):
			for x in range(-1, CELLS + 1):
				block.numbers[i] = density_at(corner + Vector3(x, y, z) * square)
				i += 1
	for change in until_now:
		_apply(block, change)
	_draw(block)


func _apply(block: _Block, change: PackedFloat32Array) -> void:
	var middle := Vector3(change[0], change[1], change[2])
	var corner := _corner(block)
	var reach := Vector3.ONE * (change[3] + square * 2.0)
	var first := Vector3i(((middle - reach - corner) / square).ceil()).max(Vector3i.ONE * -1)
	var last := Vector3i(((middle + reach - corner) / square).floor()).min(Vector3i.ONE * CELLS)
	for z in range(first.z, last.z + 1):
		for y in range(first.y, last.y + 1):
			for x in range(first.x, last.x + 1):
				var place := corner + Vector3(x, y, z) * square
				if not _inside.has_point(place):
					continue
				var i := _at(Vector3i(x, y, z))
				var ball := change[3] - place.distance_to(middle)
				block.numbers[i] = maxf(block.numbers[i], ball) if change[4] > 0.0 else minf(block.numbers[i], -ball)


## Finds the surface: one point in every cell that it goes through, and a square wherever a line between two neighbors goes
## from ground to air ("surface nets").
func _draw(block: _Block) -> void:
	block.arrays = []
	block.faces = PackedVector3Array()
	var numbers := block.numbers
	var corner := _corner(block)
	var solid := PackedByteArray()
	solid.resize(numbers.size())
	var count := 0
	for i in numbers.size():
		if numbers[i] > 0.0:
			solid[i] = 1
			count += 1
	block.is_air = count == 0
	if count == 0 or count == numbers.size():
		return
	const X := 1
	const Y := ROW
	const Z := ROW * ROW
	const CORNERS: Array[int] = [0, X, Y, X + Y, Z, X + Z, Y + Z, X + Y + Z]
	const LINES: Array[int] = [0, 1, 2, 3, 4, 5, 6, 7, 0, 2, 1, 3, 4, 6, 5, 7, 0, 4, 1, 5, 2, 6, 3, 7]
	const PLACES: Array[Vector3] = [Vector3(0, 0, 0), Vector3(1, 0, 0), Vector3(0, 1, 0), Vector3(1, 1, 0), Vector3(0, 0, 1), Vector3(1, 0, 1), Vector3(0, 1, 1), Vector3(1, 1, 1)]
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var point_of := PackedInt32Array()
	point_of.resize(numbers.size())
	for z in range(-1, CELLS):
		for y in range(-1, CELLS):
			var i := (z + 1) * Z + (y + 1) * Y - 1
			for x in range(-1, CELLS):
				i += 1
				var sum := solid[i] + solid[i + X] + solid[i + Y] + solid[i + X + Y] + solid[i + Z] + solid[i + X + Z] + solid[i + Y + Z] + solid[i + X + Y + Z]
				if sum == 0 or sum == 8:
					continue
				var at := Vector3.ZERO
				var crossings := 0
				for k in range(0, 24, 2):
					var a := LINES[k]
					var b := LINES[k + 1]
					if solid[i + CORNERS[a]] != solid[i + CORNERS[b]]:
						var from := numbers[i + CORNERS[a]]
						at += PLACES[a].lerp(PLACES[b], from / (from - numbers[i + CORNERS[b]]))
						crossings += 1
				var normal := Vector3.ZERO
				for k in 8:
					normal -= (PLACES[k] - Vector3(0.5, 0.5, 0.5)) * numbers[i + CORNERS[k]]
				normal = normal.normalized()
				var place := (Vector3(x, y, z) + at / crossings) * square
				var world := corner + place
				if not covers(world.x, world.z): # Over the edge of the terrain, just below it.
					place.y -= square * 0.05
				point_of[i] = points.size()
				points.append(place)
				normals.append(normal)
				colors.append(_color(world, normal))
	for z in CELLS:
		for y in CELLS:
			var i := (z + 1) * Z + (y + 1) * Y
			for x in CELLS:
				i += 1
				var here := solid[i]
				if here != solid[i + X]:
					_square(indices, point_of[i - Y - Z], point_of[i - Z], point_of[i], point_of[i - Y], here == 1)
				if here != solid[i + Y]:
					_square(indices, point_of[i - X - Z], point_of[i - X], point_of[i], point_of[i - Z], here == 1)
				if here != solid[i + Z]:
					_square(indices, point_of[i - X - Y], point_of[i - Y], point_of[i], point_of[i - X], here == 1)
	if indices.is_empty():
		return
	block.faces.resize(indices.size())
	for i in indices.size():
		block.faces[i] = points[indices[i]]
	block.arrays.resize(Mesh.ARRAY_MAX)
	block.arrays[Mesh.ARRAY_VERTEX] = points
	block.arrays[Mesh.ARRAY_NORMAL] = normals
	block.arrays[Mesh.ARRAY_COLOR] = colors
	block.arrays[Mesh.ARRAY_INDEX] = indices


## a, b, c and d go counterclockwise when you look back along the line, from air to ground.
static func _square(indices: PackedInt32Array, a: int, b: int, c: int, d: int, ground_first: bool) -> void:
	if ground_first:
		indices.append_array([a, c, b, a, d, c])
	else:
		indices.append_array([a, b, c, a, c, d])


func _color(place: Vector3, normal: Vector3) -> Color:
	var inside := rock_color.lerp(floor_color, smoothstep(0.5, 0.9, normal.y))
	if not terrain:
		return inside
	return inside.lerp(terrain.color_at(place.y, normal.y), 1.0 - smoothstep(0.7, 1.8, terrain.height_at(place.x, place.z) - place.y))
