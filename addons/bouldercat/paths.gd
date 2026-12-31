class_name BcPaths
extends Node3D
## Ways to walk through an open world, for NavigationAgent3D and BcSearch: over hills, around trees and houses, and through
## caves. They are made around what it follows, on other threads. What Unreal calls Navigation Invokers. See
## docs/open-worlds.md.
##
## It finds BcTerrain, BcCaves, BcScatter and everything else that stands still and is solid by itself.

## Ways changed somewhere, because it followed something or because something was built, broken or dug.
signal ways_changed

const _GROUP := &"bouldercat_paths"
const _TALL := 0.1 # Heights are rounded to this. Coarser, and pieces on a hill don't connect.

## So many meters around everything that it follows there are ways. Further away an agent walks to the edge of them first.
@export_range(8.0, 1000.0) var distance := 64.0
## Around whom, usually the player. Empty: the current camera.
@export var follow: Array[Node3D] = []
## How wide and tall the largest one that walks here is.
@export_range(0.1, 10.0) var radius := 0.5
@export_range(0.2, 20.0) var height := 1.8
## The highest step, and the steepest ground in degrees.
@export_range(0.0, 5.0) var step := 0.4
@export_range(0.0, 89.0) var steepest := 45.0
## Nobody walks over ground lower than this, for example because the sea is there. Bridges count, whatever their height.
@export var lowest := -1000000.0
## The physics layers of what is in the way.
@export_flags_3d_physics var mask := 1
## The width in meters of the pieces in which it is made.
@export_range(8.0, 256.0) var tile_size := 32.0
## Everything is seen in squares of this many meters. A door has to be wider than twice the radius and two of these.
@export_range(0.05, 1.0) var square := 0.25
## A map for itself, so that somebody much larger can have a second BcPaths. Give map() to its NavigationAgent3D.
@export var own_map := false

var _made: Dictionary[Vector2i, _Tile] = {}
var _coming: Dictionary[Vector2i, _Tile] = {}
var _old: Dictionary[Vector2i, bool] = {} # Has to be made again.
var _wanted: Array[Vector2i] = []
var _places: Array[Vector3] = []
var _seen: Array[Vector3] = []
var _shapes: Dictionary[int, Array] = {} # The triangles of bodies, by their id, for as long as pieces are being made.
var _map := RID()
var _always_wait := false
var _turn := 0


## One piece. It is made on another thread, from what the main thread collected.
class _Tile:
	extends RefCounted
	var key := Vector2i.ZERO
	var task := -1
	var ground: Array[BcTerrain] = []
	var gaps: Array[Rect2] = [] # Where BcCaves has its own ground.
	var solid := [] # Of bodies and caves: [triangles or arrays of a mesh, Transform3D].
	var trees := [] # [Callable that gives their places, outline, bottom, top].
	var bodies := 0 # A number that changes when a body comes, goes or moves.
	var squares := Vector3.ONE # How the map rounds.
	var mesh: NavigationMesh
	var region: NavigationRegion3D


func _init() -> void:
	process_physics_priority = -90 # After the ground and the cells, before whoever walks.


func _enter_tree() -> void:
	add_to_group(_GROUP)


func _ready() -> void:
	_always_wait = BcWorld.must_be_the_same()
	tile_size = roundf(tile_size / square) * square
	if own_map:
		_map = NavigationServer3D.map_create()
		NavigationServer3D.map_set_active(_map, true)
	if _always_wait:
		_take_in_now()


## The map that the ways are on.
func map() -> RID:
	return _map if own_map else get_world_3d().navigation_map


## A way to walk, as places to go to one after the other. Empty: there is none. Where the ways end before "to" it goes as near as it can.
func way(from: Vector3, to: Vector3) -> PackedVector3Array:
	return NavigationServer3D.map_get_path(map(), from, to, true)


## Whether somebody can walk from one place to within "close" meters of another. Both have to be within "distance" of what it follows.
func can_reach(from: Vector3, to: Vector3, close := 1.0) -> bool:
	var found := way(from, to)
	return not found.is_empty() and found[-1].distance_to(to) <= close


## Whether the ways around a place are made. Wait for ways_changed when they aren't.
func is_made(place: Vector3) -> bool:
	return _made.has(_tile_at(place))


## Makes everything around the places right now, for example after a jump to the other side of the world.
func load_now() -> void:
	_update(true)


## Makes the ways there again. What is solid is noticed by itself; this is for what isn't a body, such as a change of
## "lowest" or of what BcScatter leaves out.
func make_again(place: Vector3, around: float) -> void:
	for key: Vector2i in _made.keys() + _coming.keys():
		if _tile_distance(key, [place]) <= around + _border():
			_old[key] = true


## How much there is now: pieces, their polygons, and pieces that are being made.
func describe() -> Dictionary:
	var polygons := 0
	for tile: _Tile in _made.values():
		polygons += tile.mesh.get_polygon_count()
	return {"pieces": _made.size(), "polygons": polygons, "waiting": _coming.size()}


## The add-on calls this when ground, trees or caves change.
static func tell(node: Node, place: Vector3, around: float) -> void:
	if node.is_inside_tree():
		node.get_tree().call_group(_GROUP, &"make_again", place, around)


## And this before something changes that other threads read.
static func wait_for_threads(node: Node) -> void:
	if node.is_inside_tree():
		node.get_tree().call_group(_GROUP, &"_wait")


func _physics_process(_delta: float) -> void:
	_update(_always_wait)


func _update(wait: bool) -> void:
	_places = BcWorld.places_of(follow, self)
	if _places.is_empty():
		return
	var moved := _places.size() != _seen.size()
	for i in _places.size():
		moved = moved or _places[i].distance_squared_to(_seen[i]) > 4.0
	if moved:
		_seen = _places.duplicate()
		_choose()
	_look_for_changes()
	_begin_some(wait)
	var changed := false
	for key: Vector2i in _coming.keys():
		if wait or _coming[key].task < 0 or WorkerThreadPool.is_task_completed(_coming[key].task):
			_finish(key)
			changed = true
			if not wait: # The next one comes in the next frame.
				break
	if wait and not _always_wait:
		_put_all_on_the_map()
	elif wait and changed:
		NavigationServer3D.map_force_update(map())
	if changed:
		ways_changed.emit()


## In a game a new piece gets on the map some frames later, because regions and the map work on other threads. Here all of them get there
## now. A region that is still busy can't be hurried, so each piece gets a new one.
func _put_all_on_the_map() -> void:
	for tile: _Tile in _made.values():
		if tile.region:
			tile.region.free()
			tile.region = _new_region(tile, false)
	NavigationServer3D.map_force_update(map()) # What was asked of the server before counts from now on, also for the next line.
	var on_other_threads := NavigationServer3D.map_get_use_async_iterations(map())
	_take_in_now()
	NavigationServer3D.map_set_use_async_iterations(map(), on_other_threads)
	for tile: _Tile in _made.values():
		if tile.region:
			NavigationServer3D.region_set_use_async_iterations(tile.region.get_rid(), true)


## From here on the map takes in what is new without other threads, beginning now. When it is busy on another thread at the moment that
## this changes, Godot 4.8 never ends that work, and the map stays as it was. So something new is put on it, to see whether it notices.
func _take_in_now() -> void:
	for i in 5000:
		var before := NavigationServer3D.map_get_iteration_id(map())
		var something := NavigationServer3D.region_create()
		NavigationServer3D.region_set_map(something, map())
		NavigationServer3D.map_set_use_async_iterations(map(), false)
		NavigationServer3D.map_force_update(map())
		NavigationServer3D.free_rid(something)
		if NavigationServer3D.map_get_iteration_id(map()) != before:
			return
		NavigationServer3D.map_set_use_async_iterations(map(), true)
		NavigationServer3D.map_force_update(map())
		OS.delay_msec(1)


func _choose() -> void:
	for key: Vector2i in _made.keys():
		if _tile_distance(key, _places) > distance + tile_size:
			if _made[key].region:
				_made[key].region.queue_free()
			_made.erase(key)
			_old.erase(key)
	_wanted.clear()
	for place in _places:
		for z in range(floori((place.z - distance) / tile_size), floori((place.z + distance) / tile_size) + 1):
			for x in range(floori((place.x - distance) / tile_size), floori((place.x + distance) / tile_size) + 1):
				if not _wanted.has(Vector2i(x, z)) and _tile_distance(Vector2i(x, z), _places) <= distance:
					_wanted.append(Vector2i(x, z))
	if not _always_wait:
		_wanted.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return _tile_distance(a, _places) < _tile_distance(b, _places))


func _tile_at(place: Vector3) -> Vector2i:
	return Vector2i(floori(place.x / tile_size), floori(place.z / tile_size))


func _tile_distance(key: Vector2i, places: Array[Vector3]) -> float:
	var nearest := INF
	for place in places:
		var x := maxf(maxf(key.x * tile_size - place.x, place.x - (key.x + 1) * tile_size), 0.0)
		var z := maxf(maxf(key.y * tile_size - place.z, place.z - (key.y + 1) * tile_size), 0.0)
		nearest = minf(nearest, sqrt(x * x + z * z))
	return nearest


## What a piece has to know of its neighbors, so that both get the same edge.
func _border() -> float:
	return (ceilf(radius / square) + 3.0) * square


func _box(key: Vector2i) -> Rect2:
	return Rect2(Vector2(key) * tile_size, Vector2.ONE * tile_size).grow(_border())


## Collecting takes time here, so without waiting it is one piece in each frame.
func _begin_some(wait: bool) -> void:
	var began := false
	for key in _wanted:
		if _coming.has(key) or _made.has(key) and not _old.has(key):
			continue
		@warning_ignore("integer_division")
		if not wait and (began or _coming.size() >= maxi(1, OS.get_processor_count() / 2)):
			return
		if not wait and _all(&"bouldercat_ground").any(func(node: Node3D) -> bool: return node is BcCaves and (node as BcCaves).gap().intersects(_box(key)) and (node as BcCaves).is_busy()):
			continue
		_begin(key)
		began = true
	if not began:
		_shapes.clear()


# What is there.

## Asks the physics for one piece in every second frame whether something that stands still came, went or moved.
func _look_for_changes() -> void:
	if _made.is_empty() or Engine.get_physics_frames() % 2:
		return
	var keys := _made.keys()
	_turn = (_turn + 1) % keys.size()
	var key: Vector2i = keys[_turn]
	if not _coming.has(key) and not _old.has(key) and _number_of(_hits_in(key)) != _made[key].bodies:
		_old[key] = true
		_shapes.clear()


func _hits_in(key: Vector2i) -> Array[Dictionary]:
	var box := BoxShape3D.new()
	var area := _box(key)
	box.size = Vector3(area.size.x, 20000.0, area.size.y)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = box
	query.collision_mask = mask
	query.transform.origin = Vector3(area.get_center().x, 0.0, area.get_center().y)
	query.exclude = _known()
	return get_world_3d().direct_space_state.intersect_shape(query, 4096).filter(func(hit: Dictionary) -> bool:
		return (hit.collider is StaticBody3D and not hit.collider is AnimatableBody3D) or hit.collider is CSGShape3D or hit.collider is GridMap)


## A number that changes when one of them comes, goes, moves, or gets or loses a shape. Their order doesn't matter.
static func _number_of(hits: Array[Dictionary]) -> int:
	var number := 0
	for hit in hits:
		number += hash([hit.collider_id, hit.shape, (hit.collider as Node3D).global_transform])
	return number


## The bodies of ground, caves and trees. They are only there near the player, so what they stand for is asked from the nodes.
func _known() -> Array[RID]:
	var found: Array[RID] = []
	for node in _all(&"bouldercat_ground") + _all(&"bouldercat_scatter"):
		for child in node.get_children():
			if child is StaticBody3D:
				found.append((child as StaticBody3D).get_rid())
	return found


func _all(group: StringName) -> Array[Node]:
	return get_tree().get_nodes_in_group(group).filter(func(node: Node3D) -> bool: return node.get_world_3d() == get_world_3d())


func _begin(key: Vector2i) -> void:
	_old.erase(key)
	var tile := _Tile.new()
	tile.key = key
	var area := _box(key)
	for node in _all(&"bouldercat_ground"):
		if node is BcTerrain:
			(node as BcTerrain).height_at(0.0, 0.0) # Lets the ground get ready here, before other threads ask it something.
			tile.ground.append(node)
		elif (node as BcCaves).gap().intersects(area):
			var caves := node as BcCaves
			if caves.terrain:
				tile.gaps.append(caves.gap())
			for part: Array in caves.solid_in(area):
				tile.solid.append([part[0], Transform3D(Basis.IDENTITY, part[1])])
	for node: BcScatter in _all(&"bouldercat_scatter"):
		tile.trees.append_array(_trees_of(node, area))
	var hits := _hits_in(key)
	tile.bodies = _number_of(hits)
	var done := {}
	for hit in hits:
		if not done.has(hit.collider_id):
			done[hit.collider_id] = true
			var shape := _shape_of(hit.collider)
			if not shape.is_empty():
				tile.solid.append([shape, (hit.collider as Node3D).global_transform])
	var cell := NavigationServer3D.map_get_cell_size(map())
	tile.squares = Vector3(cell, NavigationServer3D.map_get_cell_height(map()), cell) * NavigationServer3D.map_get_merge_rasterizer_cell_scale(map())
	_coming[key] = tile
	tile.task = WorkerThreadPool.add_task(_make.bind(tile), false, "BcPaths")


## What a body is made of, as arrays of a mesh, counted from its own place.
func _shape_of(body: Node3D) -> Array:
	var id := body.get_instance_id()
	if not _shapes.has(id):
		var how := NavigationMesh.new()
		how.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
		how.geometry_collision_mask = mask
		var found := NavigationMeshSourceGeometryData3D.new()
		NavigationServer3D.parse_source_geometry_data(how, found, body)
		var arrays := []
		if found.has_data():
			var indices := found.get_indices()
			indices.reverse() # They come out the other way around than they go in.
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = found.get_vertices().to_byte_array().to_vector3_array()
			arrays[Mesh.ARRAY_INDEX] = indices
		_shapes[id] = arrays
	return _shapes[id]


## Trees are left out as outlines on the ground. That is much less work than their triangles, and nobody walks on top of them.
func _trees_of(trees: BcScatter, area: Rect2) -> Array:
	if not trees.collision_shape or not trees.mesh:
		return []
	var box := trees.collision_shape.get_debug_mesh().get_aabb()
	var top := trees.collision_height + box.end.y
	if top <= step or trees.collision_height + box.position.y >= height:
		return [] # One steps over it, or walks below it.
	var outline := PackedVector3Array()
	var corners := 4 if trees.collision_shape is BoxShape3D else 8
	for i in corners:
		var way_out := Vector3.FORWARD.rotated(Vector3.UP, (i + 0.5) * TAU / corners) / cos(PI / corners)
		outline.append(Vector3(way_out.x * box.size.x * 0.5, 0.0, way_out.z * box.size.z * 0.5))
	var found := []
	var wide := area.grow(maxf(box.size.x, box.size.z))
	var first := trees.cell_at(Vector3(wide.position.x, 0.0, wide.position.y))
	var last := trees.cell_at(Vector3(wide.end.x, 0.0, wide.end.y))
	for z in range(first.y, last.y + 1):
		for x in range(first.x, last.x + 1):
			found.append([trees.asks_for(Vector2i(x, z)), outline, maxf(box.size.x, box.size.z), top])
	return found


func _finish(key: Vector2i) -> void:
	var tile := _coming[key]
	if tile.task >= 0:
		WorkerThreadPool.wait_for_task_completion(tile.task)
	_coming.erase(key)
	if not _wanted.has(key):
		return
	var region: NavigationRegion3D = _made[key].region if _made.has(key) else null
	_made[key] = tile
	if tile.mesh.get_polygon_count() == 0:
		if region:
			region.queue_free()
		return
	# A map warns about other squares than its own. The places in the mesh stay as exact as they are.
	tile.mesh.cell_size = NavigationServer3D.map_get_cell_size(map())
	tile.mesh.cell_height = NavigationServer3D.map_get_cell_height(map())
	if region:
		region.navigation_mesh = tile.mesh
	else:
		region = _new_region(tile, not _always_wait)
	tile.region = region


func _new_region(tile: _Tile, on_other_threads: bool) -> NavigationRegion3D:
	var region := NavigationRegion3D.new()
	region.name = "Ways_%d_%d" % [tile.key.x, tile.key.y]
	NavigationServer3D.region_set_use_async_iterations(region.get_rid(), on_other_threads)
	region.navigation_mesh = tile.mesh
	add_child(region)
	if own_map:
		region.set_navigation_map(_map)
	return region


# On other threads.

func _make(tile: _Tile) -> void:
	var area := _box(tile.key)
	var source := NavigationMeshSourceGeometryData3D.new()
	for ground in tile.ground:
		source.add_faces(_ground_in(ground, area, tile.gaps), Transform3D.IDENTITY)
	for part: Array in tile.solid:
		if part[0] is Array:
			source.add_mesh_array(part[0], part[1])
		else:
			source.add_faces(part[0], part[1])
	for group: Array in tile.trees:
		for tree: Transform3D in (group[0] as Callable).call():
			if area.grow(group[2]).has_point(Vector2(tree.origin.x, tree.origin.z)):
				var bottom: float = tree.origin.y - 1.0 - group[2] # On a slope the ground on one side is lower.
				source.add_projected_obstruction(Transform3D(tree.basis.orthonormalized(), tree.origin) * (group[1] as PackedVector3Array), bottom, tree.origin.y + group[3] - bottom, false)
	tile.mesh = NavigationMesh.new()
	if not source.has_data():
		return
	var bounds := source.get_bounds()
	var low := floorf(bounds.position.y) - 1.0
	tile.mesh.cell_size = square
	tile.mesh.cell_height = _TALL
	tile.mesh.agent_radius = ceilf(radius / square - 0.001) * square
	tile.mesh.agent_height = ceilf(height / _TALL - 0.001) * _TALL
	tile.mesh.agent_max_climb = floorf(step / _TALL + 0.001) * _TALL
	tile.mesh.agent_max_slope = steepest
	tile.mesh.border_size = _border()
	tile.mesh.filter_low_hanging_obstacles = true
	tile.mesh.filter_walkable_low_height_spans = true
	tile.mesh.filter_baking_aabb = AABB(Vector3(area.position.x, low, area.position.y), Vector3(area.size.x, ceilf(bounds.end.y) + 1.0 + height - low, area.size.y))
	NavigationServer3D.bake_from_source_geometry_data(tile.mesh, source)
	_tidy(tile)


## The map takes places that are rounded to the same square for one place. So they become one here, and what has no width left
## after that goes. Otherwise it gives warnings, and here and there two pieces don't connect.
func _tidy(tile: _Tile) -> void:
	var points := tile.mesh.get_vertices()
	var inside := Rect2(Vector2(tile.key) * tile_size, Vector2.ONE * tile_size).grow(-0.01)
	var edge: Array[Vector3] = []
	var rest: Array[Vector3] = []
	for i in points.size():
		points[i].y = snappedf(points[i].y, _TALL) - _TALL * 0.7 # Never just on the line between two squares.
		if inside.has_point(Vector2(points[i].x, points[i].z)):
			rest.append(points[i])
		else:
			edge.append(points[i])
	edge.sort() # First and in the same order as in the neighbor, so that both keep the same ones.
	var numbers: Dictionary[Vector3i, int] = {}
	var kept := PackedVector3Array()
	for point in edge + rest:
		if not numbers.has(_rounded(point, tile.squares)):
			numbers[_rounded(point, tile.squares)] = kept.size()
			kept.append(point)
	var clean := NavigationMesh.new()
	clean.vertices = kept
	var used: Dictionary[Vector2i, bool] = {}
	for i in tile.mesh.get_polygon_count():
		var polygon := PackedInt32Array()
		for corner in tile.mesh.get_polygon(i):
			var number := numbers[_rounded(points[corner], tile.squares)]
			if not polygon.has(number):
				polygon.append(number)
		var sides: Array[Vector2i] = []
		for k in polygon.size():
			sides.append(Vector2i(polygon[k], polygon[(k + 1) % polygon.size()]))
		if polygon.size() < 3 or sides.any(func(side: Vector2i) -> bool: return used.has(side)):
			continue
		for side in sides:
			used[side] = true
		clean.add_polygon(polygon)
	tile.mesh = clean


static func _rounded(place: Vector3, squares: Vector3) -> Vector3i:
	return Vector3i((place / squares).floor())


## The same triangles as the solid ground has.
func _ground_in(ground: BcTerrain, area: Rect2, gaps: Array[Rect2]) -> PackedVector3Array:
	var wide := ground.step()
	var first := Vector2i((area.position / wide).floor())
	var row := ceili(area.end.x / wide) - first.x + 1
	var rows := ceili(area.end.y / wide) - first.y + 1
	var points := PackedVector3Array()
	for z in rows:
		for x in row:
			var place := Vector3((first.x + x) * wide, 0.0, (first.y + z) * wide)
			place.y = ground.height_at(place.x, place.z)
			points.append(place)
	var found := PackedVector3Array()
	for z in rows - 1:
		for x in row - 1:
			var i := z * row + x
			for corners: Array in [[i, i + 1, i + row], [i + 1, i + row + 1, i + row]]:
				var a := points[corners[0]]
				var b := points[corners[1]]
				var c := points[corners[2]]
				if (a.y + b.y + c.y) / 3.0 >= lowest and not gaps.any(func(gap: Rect2) -> bool: return gap.grow(0.01).has_point(Vector2(a.x, a.z)) and gap.grow(0.01).has_point(Vector2(b.x, b.z)) and gap.grow(0.01).has_point(Vector2(c.x, c.z))):
					found.append_array([a, b, c])
	return found


func _wait() -> void:
	for tile: _Tile in _coming.values():
		if tile.task >= 0:
			WorkerThreadPool.wait_for_task_completion(tile.task)
			tile.task = -1


func _exit_tree() -> void:
	_wait()
	_coming.clear()
	_seen.clear() # When it comes back into the tree it looks again.


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and _map.is_valid():
		NavigationServer3D.free_rid(_map)
