class_name BcScatter
extends BcWorld
## Strews trees, stones or grass over the ground by rules, and draws them as one group for each cell. The same seed always
## gives the same places. What Unreal does with PCG and Foliage. See docs/open-worlds.md.

## One thing. Its foot belongs in its origin.
@export var mesh: Mesh
## A simpler shape for cells further away than far_from. Empty: the same shape everywhere.
@export var far_mesh: Mesh
@export var far_from := 80.0
## The ground they stand on. Empty: flat ground at y = 0.
@export var terrain: BcTerrain
@export var scatter_seed := 1
## About how many meters there are between two of them.
@export_range(0.1, 1000.0) var spacing := 5.0
## Which part of the places is used, from 0 to 1. With clump_size it leaves open spots between groups.
@export_range(0.0, 1.0) var cover := 1.0
## About how wide the groups are in meters. 0: no groups.
@export var clump_size := 0.0
@export var lowest := -1000000.0
@export var highest := 1000000.0
## Not on ground steeper than this many degrees.
@export_range(0.0, 90.0) var steepest := 35.0
@export var smallest := 0.8
@export var largest := 1.2
## Lean with the ground, for stones. Trees stand straight.
@export var lean := false
## What a thing is made of for the physics, for example a thin cylinder for a tree. It doesn't grow with the thing.
@export var collision_shape: Shape3D
## How far the middle of that shape is above the ground.
@export var collision_height := 0.0
@export var collision_distance := 24.0
@export var shadows := true

## Refuses places, for example on a road: func(place: Vector3, up: Vector3) -> bool. It runs on several threads at once, so
## it may only read. Set it in _ready() of the scene.
var only := Callable()
## What was taken away, by cell. Put it in a saved game, and set it again before the first frame.
var gone: Dictionary[Vector2i, PackedInt32Array] = {}

var _made: Dictionary[Vector2i, _Cell] = {}
var _bodies: Dictionary[Vector2i, StaticBody3D] = {}
var _clumps: FastNoiseLite


## The things in one cell, found on another thread.
class _Cell:
	extends RefCounted
	var task := -1
	var numbers := PackedInt32Array()
	var things: Array[Transform3D] = []


func _init() -> void:
	super()
	cell_size = 32.0
	load_distance = 160.0
	add_to_group(&"bouldercat_scatter") # For BcPaths.


## All things in a cell that are still there, also when the cell isn't loaded.
func things_in(cell: Vector2i) -> Array[Transform3D]:
	if _made.has(cell) and not _started.has(cell):
		return _made[cell].things.duplicate()
	var found := _Cell.new()
	_find(found, cell, _taken_from(cell))
	return found.things


## A function that gives the things in a cell, for another thread. Ask for it here.
func asks_for(cell: Vector2i) -> Callable:
	if _made.has(cell) and not _started.has(cell):
		var there := _made[cell].things
		return func() -> Array[Transform3D]: return there
	var taken := _taken_from(cell)
	return func() -> Array[Transform3D]:
		var found := _Cell.new()
		_find(found, cell, taken)
		return found.things


## The nearest thing within a distance, measured along the ground. Empty when there is none, otherwise:
## {"cell", "number", "transform", "distance"}.
func nearest(place: Vector3, within: float) -> Dictionary:
	var best := {}
	var first := cell_at(place - Vector3(within, 0, within))
	var last := cell_at(place + Vector3(within, 0, within))
	for z in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			var cell := Vector2i(x, z)
			var found: _Cell = _made[cell] if _made.has(cell) and not _started.has(cell) else _Cell.new()
			if found.task < 0:
				_find(found, cell, _taken_from(cell))
			for i in found.things.size():
				var there := found.things[i].origin
				var distance := Vector2(there.x - place.x, there.z - place.z).length()
				if distance <= within and distance < best.get("distance", INF):
					best = {"cell": cell, "number": found.numbers[i], "transform": found.things[i], "distance": distance}
	return best


## Takes the nearest thing within a distance away for good, for example a tree that was cut. Gives what nearest() gives.
func take(place: Vector3, within: float) -> Dictionary:
	var found := nearest(place, within)
	if found.is_empty():
		return found
	var cell: Vector2i = found.cell
	var numbers := _taken_from(cell)
	numbers.append(found.number)
	gone[cell] = numbers
	if _cells.has(cell):
		_unload(cell)
		_start_cell(cell)
		_cells[cell] = _finish_cell(cell)
		add_child(_cells[cell])
		_make_solid()
	var place_of_it: Vector3 = found.transform.origin
	BcPaths.tell(self, place_of_it, 1.0)
	return found


## For BcSave.
func save_state() -> Dictionary:
	return {"gone": gone}


func load_state(state: Dictionary) -> void:
	gone.assign(state.get("gone", {}))
	for cell: Vector2i in _cells.keys():
		_unload(cell)
	_seen.clear()
	BcPaths.tell(self, Vector3.ZERO, INF)


func _taken_from(cell: Vector2i) -> PackedInt32Array:
	return gone[cell].duplicate() if gone.has(cell) else PackedInt32Array()


func _ready() -> void:
	_always_wait = must_be_the_same()
	_prepare()


func _prepare() -> void:
	if clump_size > 0.0 and not _clumps:
		_clumps = FastNoiseLite.new()
		_clumps.seed = scatter_seed
		_clumps.frequency = 0.5 / clump_size
		_clumps.fractal_octaves = 2


func _update(wait: bool) -> void:
	if not mesh:
		push_error("BcScatter '%s' needs a mesh." % name)
		set_physics_process(false)
		return
	if terrain:
		terrain.height_at(0.0, 0.0) # Lets the ground get ready here, before other threads ask it something.
	wait_distance = maxf(wait_distance, collision_distance if collision_shape else 0.0)
	super(wait)
	_make_solid()


func _make_solid() -> void:
	if not collision_shape:
		return
	for cell: Vector2i in _bodies.keys():
		if not _cells.has(cell) or distance_to(cell) > collision_distance + keep_distance:
			_bodies[cell].queue_free()
			_bodies.erase(cell)
	for cell in _cells:
		if _bodies.has(cell) or distance_to(cell) > collision_distance or not _made.has(cell):
			continue
		var body := StaticBody3D.new()
		for thing in _made[cell].things:
			var id := body.create_shape_owner(body)
			body.shape_owner_add_shape(id, collision_shape)
			body.shape_owner_set_transform(id, Transform3D(thing.basis.orthonormalized(), thing.origin + thing.basis.y.normalized() * collision_height))
		_bodies[cell] = body
		add_child(body)


func _start_cell(cell: Vector2i) -> bool:
	var made := _Cell.new()
	_made[cell] = made
	made.task = WorkerThreadPool.add_task(_find.bind(made, cell, _taken_from(cell)), false, "BcScatter")
	return true


func _cell_is_ready(cell: Vector2i) -> bool:
	return WorkerThreadPool.is_task_completed(_made[cell].task)


func _finish_cell(cell: Vector2i) -> Node3D:
	var made := _made[cell]
	WorkerThreadPool.wait_for_task_completion(made.task)
	var node := _empty_cell(cell)
	if made.things.is_empty():
		return node
	node.add_child(_draw(mesh, made.things, 0.0, far_from if far_mesh else 0.0))
	if far_mesh:
		node.add_child(_draw(far_mesh, made.things, far_from, 0.0))
	return node


func _drop_cell(cell: Vector2i, node: Node3D) -> void:
	_made.erase(cell)
	if _bodies.has(cell):
		_bodies[cell].queue_free()
		_bodies.erase(cell)
	node.queue_free()


func _draw(shape: Mesh, things: Array[Transform3D], from: float, to: float) -> MultiMeshInstance3D:
	# The group stands in the middle of its things, because visibility_range measures from there.
	var box := AABB(things[0].origin, Vector3.ZERO)
	for thing in things:
		box = box.expand(thing.origin)
	var middle := box.get_center()
	var group := MultiMesh.new()
	group.transform_format = MultiMesh.TRANSFORM_3D
	group.mesh = shape
	group.instance_count = things.size()
	for i in things.size():
		group.set_instance_transform(i, Transform3D(things[i].basis, things[i].origin - middle))
	var node := MultiMeshInstance3D.new()
	node.multimesh = group
	node.position = middle
	node.visibility_range_begin = from
	node.visibility_range_end = to
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	return node


## On another thread. Every place takes the same random numbers whether it is used or not, so one rule doesn't move the rest.
func _find(into: _Cell, cell: Vector2i, taken: PackedInt32Array) -> void:
	var random := RandomNumberGenerator.new()
	random.seed = hash([scatter_seed, cell.x, cell.y])
	var row := maxi(1, roundi(cell_size / spacing))
	var width := cell_size / row
	for number in row * row:
		@warning_ignore("integer_division")
		var place := Vector3(cell.x * cell_size + (number % row + 0.5 + random.randf_range(-0.4, 0.4)) * width, 0.0, cell.y * cell_size + (number / row + 0.5 + random.randf_range(-0.4, 0.4)) * width)
		var luck := random.randf()
		var turn := random.randf_range(0.0, TAU)
		var size := random.randf_range(smallest, largest)
		var chance := cover
		if _clumps and cover < 1.0:
			chance = clampf(0.5 + (cover - 0.5 - _clumps.get_noise_2d(place.x, place.z)) * 6.0, 0.0, 1.0)
		if luck >= chance or taken.has(number):
			continue
		var up := Vector3.UP
		if terrain:
			place.y = terrain.height_at(place.x, place.z)
		if place.y < lowest or place.y > highest: # The cheapest question first.
			continue
		if terrain:
			if not terrain.is_ground(place.x, place.z): # A road, or the mouth of a cave.
				continue
			up = terrain.normal_at(place.x, place.z)
			if up.y < cos(deg_to_rad(steepest)):
				continue
		if only.is_valid() and not only.call(place, up):
			continue
		var stand := Basis(Vector3.UP, turn)
		if lean:
			stand = Basis(Quaternion(Vector3.UP, up)) * stand
		into.numbers.append(number)
		into.things.append(Transform3D(stand.scaled(Vector3.ONE * size), place))


func _exit_tree() -> void:
	BcPaths.wait_for_threads(self)
	for cell: Vector2i in _started.keys():
		WorkerThreadPool.wait_for_task_completion(_made[cell].task)
		_made.erase(cell)
	_started.clear()
	_seen.clear()
