class_name BcCrowd
extends Node3D
## Thousands of figures that walk between goals, around walls and out of each other's way. They are not nodes: scripts on all
## cores decide some ten times per second where each one goes, and the graphics card moves them in between. What Unreal
## calls Mass. See docs/open-worlds.md.
##
## Keep it at the origin, without rotation or scale.

const GROUP := 256
const FRAMES := 6 # Every group decides once in this many physics frames.

## One figure, with its feet in the origin and looking to -z. Empty: a simple figure whose arms and legs swing.
@export var mesh: Mesh
## Empty: crowd.gdshader. One of your own has to include crowd.gdshaderinc.
@export var material: ShaderMaterial
@export var count := 1000
@export var crowd_seed := 1
## Where they begin, and where walls are looked at, in x and z.
@export var area := Rect2(-50, -50, 100, 100)
## Where they walk to. At one of them they choose another. Empty: they stay where they are, and only move aside.
@export var goals: PackedVector3Array = []
## This near a goal is near enough.
@export var arrive_distance := 3.0
## Meters per second. Each figure differs up to 20 percent from it.
@export var speed := 1.4
## Half the width of a figure.
@export_range(0.05, 10.0) var radius := 0.35
@export var terrain: BcTerrain
## Each figure gets one of these.
@export var colors: PackedColorArray = [Color(0.55, 0.2, 0.17), Color(0.2, 0.32, 0.45), Color(0.75, 0.68, 0.55), Color(0.25, 0.3, 0.2), Color(0.4, 0.36, 0.4)]
## The width of a square of the map that the ways around walls are made on.
@export_range(0.25, 20.0) var square := 1.0
@export var shadows := true
## A simpler shape for figures that are further away than far_from. dress() makes one when it can.
@export var far_mesh: Mesh
@export var far_from := 30.0

## Where nobody can walk: func(place: Vector3) -> bool. Asked once for each square of the area. Set it in _ready() of the
## scene; after a later change call find_ways().
var blocked := Callable()

var _groups: Array[Group] = []
var _clock := 0.0
var _tick := 1.0 / 60.0
var _frame := 0
var _map := Map.new()
var _lines := Lines.new()
var _lines_next := Lines.new()
var _lines_task := -1
var _model: PackedScene
var _clips := {}
var _forward := Vector3.BACK
var _body: BcCrowdBody
var _kept := {} # What was loaded, until the figures are there.
var _reach := 0.0 # How far a figure sticks out from its place, at most.


## Figures that decide together, on one thread. Only that thread touches them, until the main thread has waited for it.
class Group:
	extends RefCounted
	var first := 0
	var places := PackedVector2Array()
	var speeds := PackedVector2Array()
	var looks := PackedFloat32Array() # The direction they look in, in radians.
	var turns := PackedFloat32Array() # How fast that changes.
	var walks := PackedFloat32Array() # How far they are in a step.
	var paces := PackedFloat32Array()
	var goals := PackedInt32Array()
	var gone := PackedByteArray()
	var tints := PackedColorArray()
	var random := RandomNumberGenerator.new()
	var buffer := PackedFloat32Array()
	var drawn := 0 # How many figures there are in buffer.
	var far_buffer := PackedFloat32Array()
	var far_drawn := 0
	var eye := Vector3.ZERO
	var box := AABB()
	var time := 0.0 # What moment the places are of. One frame ahead when a thread has just been waited for.
	var shown_time := 0.0 # What moment the picture has.
	var task := -1
	var node: MultiMeshInstance3D
	var far_node: MultiMeshInstance3D # Empty without a far_mesh.
	var look: ShaderMaterial
	var fear_place := Vector2.ZERO
	var fear_radius := 0.0
	var fear_until := -1.0


## Which squares are walls, and for each goal the way there from every square.
class Map:
	extends RefCounted
	var size := Vector2i.ZERO
	var walls := PackedByteArray()
	var ways: Array[PackedVector2Array] = []


## All figures sorted by the square they stand in, so that a figure finds its neighbors quickly.
class Lines:
	extends RefCounted
	const PLACES := 16384
	var starts := PackedInt32Array()
	var places := PackedVector2Array()
	var numbers := PackedInt32Array()


func _init() -> void:
	process_physics_priority = -90


func _ready() -> void:
	_tick = 1.0 / Engine.physics_ticks_per_second
	_begin.call_deferred() # So that _ready() of the scene can still set blocked.


## Lets the figures wear a model with a skeleton. Call it before the crowd is in the game, or in _ready() of the scene.
## clips: up to four names of clips that loop, with the speed in m/s that fits the feet, such as {"Idle": 0.0, "Walk": 1.4}.
## forward: where the model looks. All of it becomes one mesh; see docs/open-worlds.md for what is lost.
func dress(model: PackedScene, clips: Dictionary, forward := Vector3.BACK) -> void:
	_model = model
	_clips = clips
	_forward = forward
	colors = [Color.WHITE, Color(0.85, 0.85, 0.85), Color(0.7, 0.7, 0.7)]


## How many figures there are now.
func alive() -> int:
	var sum := 0
	for group in _groups:
		_wait(group)
		sum += group.places.size() - group.gone.count(1)
	return sum


## Where a figure is now.
func place_of(number: int) -> Vector3:
	var group := _group_of(number)
	var place := _now(group, number - group.first)
	return Vector3(place.x, terrain.height_at(place.x, place.y) if terrain else 0.0, place.y)


## Its speed in m/s.
func speed_of(number: int) -> Vector3:
	var group := _group_of(number)
	var going := group.speeds[number - group.first]
	return Vector3(going.x, 0.0, going.y)


## The numbers of the figures within a distance, measured along the ground.
func near(place: Vector3, distance: float) -> PackedInt32Array:
	var found := PackedInt32Array()
	var here := Vector2(place.x, place.z)
	for group in _groups:
		_wait(group)
		if not group.box.grow(distance + speed).has_point(Vector3(here.x, group.box.get_center().y, here.y)):
			continue
		for i in group.places.size():
			if group.gone[i] == 0 and _now(group, i).distance_to(here) <= distance:
				found.append(group.first + i)
	return found


## Sends a figure to one of the goals.
func send(number: int, goal: int) -> void:
	var group := _group_of(number)
	group.goals[number - group.first] = goal


## Everyone within a distance runs away from a place, for some seconds.
func scare(place: Vector3, distance: float, seconds := 5.0) -> void:
	for group in _groups:
		_wait(group)
		group.fear_place = Vector2(place.x, place.z)
		group.fear_radius = distance
		group.fear_until = _clock + seconds


## Takes a figure out of the crowd and gives where it stood, for example to put a real character there that can talk or
## fight. put_back() lets it walk on.
func take(number: int) -> Transform3D:
	var group := _group_of(number)
	var i := number - group.first
	var found := Transform3D(Basis(Vector3.UP, group.looks[i]), place_of(number))
	group.gone[i] = 1
	_write(group)
	_show(group)
	return found


func put_back(number: int, where: Transform3D) -> void:
	var group := _group_of(number)
	var i := number - group.first
	# The places of a group are of the moment it last decided, so that is where it has to come from.
	group.speeds[i] = Vector2.ZERO
	group.places[i] = Vector2(where.origin.x, where.origin.z)
	group.looks[i] = where.basis.get_euler().y
	group.gone[i] = 0
	_write(group)
	_show(group)


## For BcSave.
func save_state() -> Dictionary:
	if _groups.is_empty():
		return _kept
	var state := {"places": PackedVector2Array(), "speeds": PackedVector2Array(), "looks": PackedFloat32Array(), "turns": PackedFloat32Array(), "walks": PackedFloat32Array(), "goals": PackedInt32Array(), "gone": PackedByteArray()}
	for group in _groups:
		_wait(group)
		for i in group.places.size(): # All of the same moment.
			state.places.append(_now(group, i))
		for what: String in ["speeds", "looks", "turns", "walks", "goals", "gone"]:
			state[what].append_array(group.get(what))
	return state


func load_state(state: Dictionary) -> void:
	_kept = state
	if _groups.is_empty():
		return # _begin() does it.
	_wait_for_all()
	for group in _groups:
		var size := group.places.size()
		for what: String in ["places", "speeds", "looks", "turns", "walks", "goals", "gone"]:
			var all: Variant = state.get(what)
			if typeof(all) == typeof(group.get(what)) and all.size() == count:
				group.set(what, all.slice(group.first, group.first + size))
		for i in size:
			group.goals[i] = clampi(group.goals[i], 0, maxi(goals.size() - 1, 0))
		group.time = _clock
		_write(group)
		_show(group)
	_kept = {}


## Looks at the walls again and finds the ways to the goals, after either of them changed. It waits until that is done.
func find_ways() -> void:
	_wait_for_all()
	_map = Map.new()
	_map.size = Vector2i(maxi(1, ceili(area.size.x / square)), maxi(1, ceili(area.size.y / square)))
	if not blocked.is_valid():
		return
	_map.walls.resize(_map.size.x * _map.size.y)
	for i in _map.walls.size():
		@warning_ignore("integer_division")
		var middle := area.position + (Vector2(i % _map.size.x, i / _map.size.x) + Vector2(0.5, 0.5)) * square
		var y := terrain.height_at(middle.x, middle.y) if terrain else 0.0
		_map.walls[i] = int(blocked.call(Vector3(middle.x, y, middle.y)))
	for goal in goals:
		_map.ways.append(PackedVector2Array())
	if not goals.is_empty():
		WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(_find_way, goals.size(), -1, true, "BcCrowd"))


func _group_of(number: int) -> Group:
	@warning_ignore("integer_division")
	var group := _groups[number / GROUP]
	_wait(group)
	return group


## Where a figure is at this moment, between two decisions. After waiting for a group its places can be of the next frame.
func _now(group: Group, i: int) -> Vector2:
	return group.places[i] + group.speeds[i] * (_clock - group.time)


func _begin() -> void:
	if _model:
		var worn := _model.instantiate() as Node3D
		add_child(worn)
		_body = BcCrowdBody.make(worn, _clips, _forward)
		remove_child(worn)
		worn.queue_free()
		if _body:
			mesh = _body.mesh
			far_mesh = _body.far_mesh
			if not material:
				material = _body.material
	if not mesh:
		mesh = figure()
	_reach = (_body.box if _body else mesh.get_aabb()).size.length()
	if not material:
		material = ShaderMaterial.new()
		material.shader = preload("res://addons/bouldercat/crowd.gdshader")
	if terrain:
		terrain.height_at(0.0, 0.0) # Lets the ground get ready here, before other threads ask it something.
	find_ways()
	var random := RandomNumberGenerator.new()
	random.seed = crowd_seed
	for first in range(0, count, GROUP):
		var group := Group.new()
		group.first = first
		group.random.seed = hash([crowd_seed, first])
		for i in mini(GROUP, count - first):
			var place := Vector2.ZERO
			for attempt in 50:
				place = area.position + area.size * Vector2(random.randf(), random.randf())
				if not _is_wall(place):
					break
			group.places.append(place)
			group.speeds.append(Vector2.ZERO)
			group.looks.append(random.randf_range(-PI, PI))
			group.turns.append(0.0)
			group.walks.append(random.randf())
			group.paces.append(random.randf_range(0.8, 1.2))
			group.goals.append(random.randi_range(0, maxi(goals.size() - 1, 0)))
			group.tints.append(colors[random.randi() % colors.size()] if not colors.is_empty() else Color.WHITE)
			group.tints[i] = group.tints[i].srgb_to_linear()
		group.gone.resize(group.places.size())
		group.buffer.resize(group.places.size() * 20)
		group.look = material.duplicate()
		group.look.set_shader_parameter(&"bc_vertex_margin", _reach + speed * 3.0 * _tick * (FRAMES + 1))
		group.node = _drawing(group, mesh)
		if far_mesh:
			group.far_buffer.resize(group.buffer.size())
			group.far_node = _drawing(group, far_mesh)
		_groups.append(group)
		_write(group)
		_show(group)
	if _kept:
		load_state(_kept)


func _drawing(group: Group, shape: Mesh) -> MultiMeshInstance3D:
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_colors = true
	many.use_custom_data = true
	many.mesh = shape
	many.instance_count = group.places.size()
	var node := MultiMeshInstance3D.new()
	node.multimesh = many
	node.material_override = group.look
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	return node


func _physics_process(_delta: float) -> void:
	if _groups.is_empty():
		return
	_clock += _tick
	for group in _groups:
		_wait(group)
		if group.time != group.shown_time:
			_show(group)
	if _frame % FRAMES == 0:
		if _lines_task >= 0:
			WorkerThreadPool.wait_for_task_completion(_lines_task)
			var old := _lines
			_lines = _lines_next
			_lines_next = old
		_lines_next.places = PackedVector2Array()
		var absent := PackedByteArray()
		for group in _groups: # Nobody is deciding now: that was waited for above.
			_lines_next.places.append_array(group.places)
			absent.append_array(group.gone)
		_lines_task = WorkerThreadPool.add_task(_sort.bind(_lines_next, absent), true, "BcCrowd")
	var camera := get_viewport().get_camera_3d()
	for i in range(_frame % FRAMES, _groups.size(), FRAMES):
		if camera:
			_groups[i].eye = camera.global_position
		_groups[i].task = WorkerThreadPool.add_task(_decide.bind(_groups[i], _clock + _tick), true, "BcCrowd")
	_frame += 1


func _process(_delta: float) -> void:
	var now := _clock + Engine.get_physics_interpolation_fraction() * _tick
	for group in _groups:
		group.look.set_shader_parameter(&"bc_age", now - group.shown_time)
		if _body:
			group.look.set_shader_parameter(&"stand_phase", fposmod(now / _body.lengths[0], 1.0))


func _show(group: Group) -> void:
	_give(group.node.multimesh, group.buffer, group.drawn, group.box)
	if group.far_node:
		_give(group.far_node.multimesh, group.far_buffer, group.far_drawn, group.box)
	group.shown_time = group.time


func _give(many: MultiMesh, buffer: PackedFloat32Array, drawn: int, box: AABB) -> void:
	many.visible_instance_count = drawn
	if drawn > 0:
		many.custom_aabb = box
		many.buffer = buffer


func _wait(group: Group) -> void:
	if group.task >= 0:
		WorkerThreadPool.wait_for_task_completion(group.task)
		group.task = -1


func _wait_for_all() -> void:
	for group in _groups:
		_wait(group)
	if _lines_task >= 0:
		WorkerThreadPool.wait_for_task_completion(_lines_task)
		_lines_task = -1
		_lines = _lines_next
		_lines_next = Lines.new()


func _exit_tree() -> void:
	_wait_for_all()


## The usual figure, 1.8 m tall. Its UV2 tells crowd.gdshader what swings and what has the color of skin.
static func figure() -> ArrayMesh:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var swings := PackedVector2Array()
	var indices := PackedInt32Array()
	# Size, middle, and UV2.
	for part: Array in [
		[Vector3(0.42, 0.62, 0.24), Vector3(0, 1.14, 0), Vector2(0.5, 0.0)], [Vector3(0.22, 0.26, 0.24), Vector3(0, 1.62, 0), Vector2(0.5, 0.5)],
		[Vector3(0.17, 0.86, 0.19), Vector3(-0.11, 0.43, 0), Vector2(0.0, 0.0)], [Vector3(0.17, 0.86, 0.19), Vector3(0.11, 0.43, 0), Vector2(1.0, 0.0)],
		[Vector3(0.12, 0.62, 0.14), Vector3(-0.28, 1.12, 0), Vector2(1.0, 1.0)], [Vector3(0.12, 0.62, 0.14), Vector3(0.28, 1.12, 0), Vector2(0.0, 1.0)],
	]:
		var box := BoxMesh.new()
		box.size = part[0]
		var own := box.get_mesh_arrays()
		for index: int in own[Mesh.ARRAY_INDEX]:
			indices.append(index + points.size())
		for point: Vector3 in own[Mesh.ARRAY_VERTEX]:
			points.append(point + part[1])
			swings.append(part[2])
		normals.append_array(own[Mesh.ARRAY_NORMAL])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV2] = swings
	arrays[Mesh.ARRAY_INDEX] = indices
	var made := ArrayMesh.new()
	made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return made


# On other threads.

func _is_wall(place: Vector2) -> bool:
	if _map.walls.is_empty():
		return false
	var x := floori((place.x - area.position.x) / square)
	var y := floori((place.y - area.position.y) / square)
	return x >= 0 and y >= 0 and x < _map.size.x and y < _map.size.y and _map.walls[y * _map.size.x + x] != 0


## Fills the squares outward from a goal with the length of the way, and then lets every square point to the best neighbor.
func _find_way(goal: int) -> void:
	var wide := _map.size.x
	var length := PackedFloat32Array()
	length.resize(_map.walls.size())
	length.fill(INF)
	var start := Vector2i(((Vector2(goals[goal].x, goals[goal].z) - area.position) / square).floor()).clamp(Vector2i.ZERO, _map.size - Vector2i.ONE)
	length[start.y * wide + start.x] = 0.0
	var around: Array[Vector2i] = [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1), Vector2i(1, 1), Vector2i(-1, 1), Vector2i(1, -1), Vector2i(-1, -1)]
	var line: Array[int] = [start.y * wide + start.x]
	while not line.is_empty():
		var next: Array[int] = []
		for i in line:
			@warning_ignore("integer_division")
			var here := Vector2i(i % wide, i / wide)
			for k in 8:
				var there := here + around[k]
				if there.x < 0 or there.y < 0 or there.x >= wide or there.y >= _map.size.y:
					continue
				var j := there.y * wide + there.x
				var far := length[i] + (1.0 if k < 4 else 1.4142)
				if far >= length[j] - 0.001 or _map.walls[j] != 0:
					continue
				if k >= 4 and (_map.walls[here.y * wide + there.x] != 0 or _map.walls[there.y * wide + here.x] != 0):
					continue # Not through the corner of a wall.
				length[j] = far
				next.append(j)
		line = next
	var ways := PackedVector2Array()
	ways.resize(length.size())
	for i in length.size():
		@warning_ignore("integer_division")
		var here := Vector2i(i % wide, i / wide)
		var best := length[i]
		for k in 8:
			var there := here + around[k]
			if there.x < 0 or there.y < 0 or there.x >= wide or there.y >= _map.size.y:
				continue
			var far := length[there.y * wide + there.x]
			if far < best and (k < 4 or _map.walls[here.y * wide + there.x] == 0 and _map.walls[there.y * wide + here.x] == 0):
				best = far
				ways[i] = Vector2(around[k]).normalized()
	_map.ways[goal] = ways


func _sort(lines: Lines, absent: PackedByteArray) -> void:
	var wide := radius * 3.0
	var keys := PackedInt32Array()
	keys.resize(lines.places.size())
	var starts := PackedInt32Array()
	starts.resize(Lines.PLACES + 1)
	for i in keys.size():
		var place := lines.places[i]
		var key := (floori(place.x / wide) * 73 + floori(place.y / wide) * 9157) & (Lines.PLACES - 1)
		keys[i] = key
		starts[key + 1] += 1 - absent[i]
	for i in Lines.PLACES:
		starts[i + 1] += starts[i]
	var filled := starts.duplicate()
	var numbers := PackedInt32Array()
	numbers.resize(starts[Lines.PLACES])
	for i in keys.size():
		if absent[i] == 0:
			numbers[filled[keys[i]]] = i
			filled[keys[i]] += 1
	lines.starts = starts
	lines.numbers = numbers


func _decide(group: Group, time: float) -> void:
	var past := time - group.time
	var ahead := FRAMES * _tick
	var wide := radius * 3.0
	var afraid := group.fear_until > group.time
	var lines := _lines
	var has_lines := not lines.starts.is_empty()
	var walls := not _map.walls.is_empty()
	var has_ways := not _map.ways.is_empty()
	for i in group.places.size():
		if group.gone[i] != 0:
			continue
		var going := group.speeds[i]
		var place := group.places[i] + going * past
		var pace := speed * group.paces[i]
		var wish := Vector2.ZERO
		if not goals.is_empty():
			var goal := goals[group.goals[i]]
			var to_goal := Vector2(goal.x, goal.z) - place
			if to_goal.length_squared() < arrive_distance * arrive_distance and goals.size() > 1:
				group.goals[i] = (group.goals[i] + group.random.randi_range(1, goals.size() - 1)) % goals.size()
			wish = to_goal.normalized()
			if has_ways:
				var x := floori((place.x - area.position.x) / square)
				var y := floori((place.y - area.position.y) / square)
				if x >= 0 and y >= 0 and x < _map.size.x and y < _map.size.y:
					var way := _map.ways[group.goals[i]][y * _map.size.x + x]
					if way != Vector2.ZERO:
						wish = way
		if afraid and place.distance_to(group.fear_place) < group.fear_radius:
			wish = (place - group.fear_place).normalized()
			pace *= 2.5
		wish *= pace
		if has_lines:
			var cell_x := floori(place.x / wide)
			var cell_y := floori(place.y / wide)
			var me := group.first + i
			var aside := Vector2.ZERO
			for y in range(cell_y - 1, cell_y + 2):
				for x in range(cell_x - 1, cell_x + 2):
					var key := (x * 73 + y * 9157) & (Lines.PLACES - 1)
					for k in range(lines.starts[key], mini(lines.starts[key + 1], lines.starts[key] + 4)):
						var other := lines.numbers[k]
						var apart := place - lines.places[other]
						var distance := apart.length()
						if other != me and distance < wide:
							# Exactly on top of each other: both have to choose another side.
							aside += (apart / distance if distance > 0.01 else Vector2.from_angle(me * 2.4)) * (1.0 - distance / wide)
			wish = (wish + aside * maxf(speed, 1.0) * 2.0).limit_length(maxf(pace, 1.0))
		going = going.lerp(wish, 0.5)
		if walls:
			var then := place + going * ahead
			if _is_wall(then) and not _is_wall(place):
				if not _is_wall(Vector2(then.x, place.y)):
					going.y = 0.0
				elif not _is_wall(Vector2(place.x, then.y)):
					going.x = 0.0
				else:
					going = Vector2.ZERO
		group.places[i] = place
		group.looks[i] = wrapf(group.looks[i] + group.turns[i] * past, -PI, PI)
		var went := group.speeds[i].length()
		group.walks[i] = fposmod(group.walks[i] + went * past / (_body.stride_at(went) if _body else 1.5), 1.0)
		group.speeds[i] = going
	group.time = time
	_write(group)


## Writes a group the way the graphics card wants it: the near figures in one list and the far ones in another.
func _write(group: Group) -> void:
	var ahead := FRAMES * _tick
	var near_buffer := group.buffer
	var far_buffer := group.far_buffer
	var has_far := not far_buffer.is_empty()
	var near_at := 0
	var far_at := 0
	var box := AABB()
	for i in group.places.size():
		if group.gone[i] != 0:
			continue
		var place := group.places[i]
		var going := group.speeds[i]
		var y := 0.0
		var climb := 0.0
		if terrain:
			y = terrain.height_at(place.x, place.y)
			climb = (terrain.height_at(place.x + going.x * ahead, place.y + going.y * ahead) - y) / ahead
		var turn := 0.0
		if going.length_squared() > 0.04:
			turn = clampf(angle_difference(group.looks[i], atan2(-going.x, -going.y)) / ahead, -5.0, 5.0)
		group.turns[i] = turn
		var here := Vector3(place.x, y, place.y)
		box = AABB(here, Vector3.ZERO) if near_at + far_at == 0 else box.expand(here)
		var is_far := has_far and here.distance_squared_to(group.eye) > far_from * far_from
		var buffer := far_buffer if is_far else near_buffer
		var at := far_at if is_far else near_at
		if is_far:
			far_at += 20
		else:
			near_at += 20
		var c := cos(group.looks[i])
		var s := sin(group.looks[i])
		buffer[at] = c
		buffer[at + 1] = 0.0
		buffer[at + 2] = s
		buffer[at + 3] = place.x
		buffer[at + 4] = 0.0
		buffer[at + 5] = 1.0
		buffer[at + 6] = 0.0
		buffer[at + 7] = y
		buffer[at + 8] = -s
		buffer[at + 9] = 0.0
		buffer[at + 10] = c
		buffer[at + 11] = place.y
		var tint := group.tints[i]
		buffer[at + 12] = tint.r
		buffer[at + 13] = tint.g
		buffer[at + 14] = tint.b
		buffer[at + 15] = group.walks[i]
		buffer[at + 16] = going.x
		buffer[at + 17] = climb
		buffer[at + 18] = going.y
		buffer[at + 19] = turn
	group.buffer = near_buffer
	group.far_buffer = far_buffer
	@warning_ignore("integer_division")
	group.drawn = near_at / 20
	@warning_ignore("integer_division")
	group.far_drawn = far_at / 20
	group.box = box.grow(_reach + speed)
