class_name BcTerrain
extends Node3D
## Ground without an end: hills from noise, from a picture, or from a function of yours. Fine near the camera, coarse far
## away, and with collision near what it follows. What Unreal calls Landscape. See docs/open-worlds.md.
##
## Keep it at the origin, without rotation or scale.

## BcCaves in it was dug or filled.
signal caves_changed(place: Vector3, radius: float)

## What makes the hills. Left empty, it makes its own from noise_seed.
@export var noise: Noise
@export var noise_seed := 1
## The highest hills in meters. Noise gives heights from -height to height, a picture from 0 to height.
@export var height := 40.0
## A picture of heights: black is low, white is high. It takes the place of the noise.
@export var height_map: Texture2D
## The width in meters of the ground that the picture covers, with its middle in the origin. Beyond it the edge goes on.
@export var map_size := 1024.0
## How far the ground is drawn.
@export var view_distance := 1500.0
## The width in meters of the finest pieces.
@export_range(8.0, 1024.0) var tile_size := 64.0
## Squares along one side of every piece, whatever its size. More is finer, and more work.
@export_range(4, 128) var quads := 32
## There is something to stand on this far around everything it follows. Keep it below tile_size. 0: nothing to stand on.
@export var collision_distance := 48.0
## Colors for flat ground from low to high, and for steep ground. Only used without a material of your own.
@export var low_color := Color(0.3, 0.42, 0.18)
@export var high_color := Color(0.5, 0.5, 0.42)
@export var steep_color := Color(0.4, 0.36, 0.32)
@export var material: Material
## What needs ground, usually the player, and whatever else can fall. Empty: the current camera.
@export var follow: Array[Node3D] = []

## Gives the height for x and z, in the place of noise and picture: func(x: float, z: float) -> float. It runs on several
## threads at once, so it may only read. Set it in _ready() of the scene; after a later change call rebuild().
var shape := Callable()

var _pixels := PackedFloat32Array()
var _pixels_size := Vector2i.ZERO
var _prepared := false
var _triangles := PackedInt32Array()
var _shown: Dictionary[Vector3i, MeshInstance3D] = {} # x, z and level. A level doubles the width of a piece.
var _waiting: Dictionary[Vector3i, _Piece] = {}
var _wanted: Dictionary[Vector3i, bool] = {}
var _solid: Dictionary[Vector2i, StaticBody3D] = {}
var _coming: Dictionary[Vector2i, _Piece] = {}
var _places: Array[Vector3] = []
var _seen: Array[Vector3] = []
var _high := PackedFloat32Array() # How far each of the places is above the ground, without the first tile_size meters.
var _always_wait := false
var _caves: Array[BcCaves] = []
var _roads: Array[BcRoad] = []


## One piece of ground, made on another thread.
class _Piece:
	extends RefCounted
	var task := -1
	var arrays := []
	var faces := PackedVector3Array()


func _init() -> void:
	process_physics_priority = -110 # Before BcWorld and the player.
	add_to_group(&"bouldercat_ground") # For BcPaths.


func _ready() -> void:
	if not material:
		var plain := StandardMaterial3D.new()
		plain.vertex_color_use_as_albedo = true
		plain.vertex_color_is_srgb = true
		plain.roughness = 1.0
		material = plain
	_always_wait = BcWorld.must_be_the_same()


## The height of the ground, with the roads over it. Works everywhere, also where nothing is drawn.
func height_at(x: float, z: float) -> float:
	if not _prepared:
		_prepare()
	return _natural_at(x, z) if _roads.is_empty() else height_before(_roads.size(), x, z)


## The height with only the first so many roads. Where roads cross, the first one decides.
func height_before(count: int, x: float, z: float) -> float:
	var y := _natural_at(x, z)
	for i in range(count - 1, -1, -1):
		y = _roads[i].ground_at(x, z, y)
	return y


func _natural_at(x: float, z: float) -> float:
	if shape.is_valid():
		return shape.call(x, z)
	if _pixels.is_empty():
		return noise.get_noise_2d(x, z) * height
	var px := clampf((x / map_size + 0.5) * (_pixels_size.x - 1), 0.0, _pixels_size.x - 1.001)
	var pz := clampf((z / map_size + 0.5) * (_pixels_size.y - 1), 0.0, _pixels_size.y - 1.001)
	var i := int(pz) * _pixels_size.x + int(px)
	var top := lerpf(_pixels[i], _pixels[i + 1], px - int(px))
	var bottom := lerpf(_pixels[i + _pixels_size.x], _pixels[i + _pixels_size.x + 1], px - int(px))
	return lerpf(top, bottom, pz - int(pz)) * height


## Which way is up from the ground. Its y is 1 on flat ground and 0 on a wall.
func normal_at(x: float, z: float) -> Vector3:
	return Vector3(height_at(x - 0.5, z) - height_at(x + 0.5, z), 1.0, height_at(x, z - 0.5) - height_at(x, z + 0.5)).normalized()


## The place on the ground below or above a place.
func on_ground(place: Vector3) -> Vector3:
	return Vector3(place.x, height_at(place.x, place.z), place.z)


## The highest ground now, also where BcCaves has its own and something was dug. Slower than height_at(), and not for other
## threads.
func surface_at(x: float, z: float) -> float:
	for caves in _caves:
		if caves.covers(x, z):
			return caves.top_at(x, z)
	return height_at(x, z)


## False on a road and in the mouth of a cave, so that no tree stands there. What was dug later doesn't count.
func is_ground(x: float, z: float) -> bool:
	for road in _roads:
		if road.covers(x, z, road.clear):
			return false
	for caves in _caves:
		if caves.covers(x, z) and caves.density_at(Vector3(x, height_at(x, z) - caves.square, z)) < 0.0:
			return false
	return true


## The color of ground that a height and a slope give. up is the y of its normal.
func color_at(y: float, up: float) -> Color:
	return low_color.lerp(high_color, smoothstep(0.0, 1.0, y / maxf(height, 0.001))).lerp(steep_color, smoothstep(0.12, 0.35, 1.0 - up))


## The width of the smallest squares of the ground.
func step() -> float:
	return tile_size / quads


## Leaves the ground open where caves have their own. BcCaves calls it by itself.
func add_caves(caves: BcCaves) -> void:
	if not _caves.has(caves):
		_caves.append(caves)
		rebuild()


func remove_caves(caves: BcCaves) -> void:
	if _caves.has(caves):
		_wait_for_all() # Other threads read the list.
		_caves.erase(caves)
		rebuild()


## Makes the ground flat along a road. BcRoad calls it by itself.
func add_road(road: BcRoad) -> void:
	if not _roads.has(road):
		_wait_for_all()
		_roads.append(road)
		rebuild()


func remove_road(road: BcRoad) -> void:
	if _roads.has(road):
		_wait_for_all()
		_roads.erase(road)
		rebuild()


## The roads that decide before the one with this number does.
func roads_before(count: int) -> Array[BcRoad]:
	return _roads.slice(0, count)


## Makes all the ground again, after shape, noise or a color was changed.
func rebuild() -> void:
	_wait_for_all()
	for node: Node3D in _shown.values() + _solid.values():
		node.queue_free()
	_shown.clear()
	_solid.clear()
	_seen.clear()
	_prepared = false
	for road in _roads:
		road.forget()
	BcPaths.tell(self, Vector3.ZERO, INF)


## Makes everything around the places right now, for example after a jump to the other side of the world.
func load_now() -> void:
	_update(true)


## How much there is now: drawn pieces, their triangles, pieces with collision, and pieces that are being made.
func describe() -> Dictionary:
	@warning_ignore("integer_division")
	return {"pieces": _shown.size(), "triangles": _shown.size() * _triangles.size() / 3, "solid": _solid.size(), "waiting": _waiting.size()}


func _prepare() -> void:
	if not noise:
		var hills := FastNoiseLite.new()
		hills.seed = noise_seed
		hills.frequency = 0.003
		hills.fractal_octaves = 5
		noise = hills
	_pixels.clear()
	if height_map and not shape.is_valid():
		var image := height_map.get_image()
		if image.is_compressed():
			image.decompress()
		image.convert(Image.FORMAT_RF)
		_pixels_size = image.get_size()
		_pixels = image.get_data().slice(0, _pixels_size.x * _pixels_size.y * 4).to_float32_array()
	_triangles = _make_triangles()
	for i in _roads.size():
		_roads[i].work_out(i)
	_prepared = true


## The same for every piece: the squares, and around them a strip straight down that hides cracks between fine and coarse.
func _make_triangles() -> PackedInt32Array:
	var found := PackedInt32Array()
	var row := quads + 1
	for z in quads:
		for x in quads:
			var i := z * row + x
			found.append_array([i, i + 1, i + row, i + 1, i + row + 1, i + row])
	var around := _around()
	var below := row * row
	for i in around.size():
		var next := (i + 1) % around.size()
		found.append_array([around[next], around[i], below + i, around[next], below + i, below + next])
	return found


## The points on the edge of a piece, clockwise from above.
func _around() -> PackedInt32Array:
	var found := PackedInt32Array()
	var row := quads + 1
	for i in quads:
		found.append(i)
	for i in quads:
		found.append(i * row + quads)
	for i in quads:
		found.append(quads * row + quads - i)
	for i in quads:
		found.append((quads - i) * row)
	return found


func _physics_process(_delta: float) -> void:
	_update(_always_wait)


func _update(wait: bool) -> void:
	_places = BcWorld.places_of(follow, self)
	if _places.is_empty():
		return
	if not _prepared:
		_prepare()
	var first := _seen.is_empty()
	var moved := _places.size() != _seen.size()
	for i in _places.size():
		moved = moved or _places[i].distance_squared_to(_seen[i]) > 4.0
	if moved:
		_seen = _places.duplicate()
		_choose()
		_make_solid()
	if not _waiting.is_empty():
		_show_ready(wait or first)


# Drawing. The ground is a tree of squares: a square that is near for its size is cut into four.

func _choose() -> void:
	_wanted.clear()
	var top := maxi(0, ceili(log(view_distance / tile_size) / log(2.0)))
	var width := tile_size * (1 << top)
	_high.clear()
	for place in _places:
		_high.append(maxf(absf(place.y - height_at(place.x, place.z)) - tile_size, 0.0))
	var done := {}
	for place in _places:
		for z in range(floori((place.z - view_distance) / width), floori((place.z + view_distance) / width) + 1):
			for x in range(floori((place.x - view_distance) / width), floori((place.x + view_distance) / width) + 1):
				if not done.has(Vector2i(x, z)):
					done[Vector2i(x, z)] = true
					_cut(Vector3i(x, z, top))
	for key: Vector3i in _waiting.keys():
		if not _wanted.has(key) and WorkerThreadPool.is_task_completed(_waiting[key].task):
			WorkerThreadPool.wait_for_task_completion(_waiting[key].task)
			_waiting.erase(key)
	for key in _wanted:
		if not _shown.has(key) and not _waiting.has(key):
			_waiting[key] = _begin(key, false)
	_swap()


func _cut(key: Vector3i) -> void:
	var width := tile_size * (1 << key.z)
	var nearest := INF
	for i in _places.size():
		var place := _places[i]
		var x := maxf(maxf(key.x * width - place.x, place.x - (key.x + 1) * width), 0.0)
		var z := maxf(maxf(key.y * width - place.z, place.z - (key.y + 1) * width), 0.0)
		nearest = minf(nearest, Vector3(x, _high[i], z).length())
	if nearest > view_distance:
		return
	# Where caves leave a gap the ground is always fine, because the gap follows the smallest squares.
	var gap := _caves.any(func(caves: BcCaves) -> bool: return caves.gap().intersects(Rect2(key.x * width, key.y * width, width, width)))
	if key.z == 0 or nearest >= width and not gap:
		_wanted[key] = true
		return
	for part: Vector2i in [Vector2i(0, 0), Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1)]:
		_cut(Vector3i(key.x * 2 + part.x, key.y * 2 + part.y, key.z - 1))


func _show_ready(wait: bool) -> void:
	var changed := false
	var began := Time.get_ticks_usec()
	for key: Vector3i in _waiting.keys():
		var piece := _waiting[key]
		if not wait and not WorkerThreadPool.is_task_completed(piece.task):
			continue
		WorkerThreadPool.wait_for_task_completion(piece.task)
		_waiting.erase(key)
		changed = true
		if _wanted.has(key):
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, piece.arrays)
			var node := MeshInstance3D.new()
			node.mesh = mesh
			node.material_override = material
			var width := tile_size * (1 << key.z)
			node.position = Vector3(key.x * width, 0.0, key.y * width)
			node.visible = false
			_shown[key] = node
			add_child(node)
		if not wait and Time.get_ticks_usec() - began > 1000: # The rest comes in the next frame.
			break
	if changed:
		_swap()


## A piece goes once everything that takes its place is there. Until then the new pieces stay hidden, so there is never a hole.
func _swap() -> void:
	var held: Array[Vector3i] = []
	for key: Vector3i in _shown.keys():
		if _wanted.has(key):
			continue
		var complete := true
		for other in _waiting:
			if _wanted.has(other) and _same_place(key, other):
				complete = false
				break
		if complete:
			_shown[key].queue_free()
			_shown.erase(key)
		elif _shown[key].visible:
			held.append(key)
	for key in _wanted:
		if _shown.has(key) and not _shown[key].visible:
			_shown[key].visible = not held.any(func(old: Vector3i) -> bool: return _same_place(old, key))


static func _same_place(a: Vector3i, b: Vector3i) -> bool:
	var level := maxi(a.z, b.z)
	return a.x >> (level - a.z) == b.x >> (level - b.z) and a.y >> (level - a.z) == b.y >> (level - b.z)


# Collision, always at the finest level. A piece is prepared early and waited for when it is needed, so it is there in the
# same frame on every computer.

func _make_solid() -> void:
	for tile: Vector2i in _solid.keys():
		if _tile_distance(tile) > collision_distance + tile_size:
			_solid[tile].queue_free()
			_solid.erase(tile)
	for tile: Vector2i in _coming.keys():
		if _tile_distance(tile) > collision_distance + tile_size * 2.0:
			WorkerThreadPool.wait_for_task_completion(_coming[tile].task)
			_coming.erase(tile)
	var reach := collision_distance + tile_size
	for place in _places if collision_distance > 0.0 else []:
		for z in range(floori((place.z - reach) / tile_size), floori((place.z + reach) / tile_size) + 1):
			for x in range(floori((place.x - reach) / tile_size), floori((place.x + reach) / tile_size) + 1):
				var tile := Vector2i(x, z)
				if not _solid.has(tile) and not _coming.has(tile) and _tile_distance(tile) <= reach:
					_coming[tile] = _begin(Vector3i(x, z, 0), true)
	for tile: Vector2i in _coming.keys():
		if _tile_distance(tile) > collision_distance:
			continue
		var piece := _coming[tile]
		WorkerThreadPool.wait_for_task_completion(piece.task)
		_coming.erase(tile)
		var ground := ConcavePolygonShape3D.new()
		ground.set_faces(piece.faces)
		var collision := CollisionShape3D.new()
		collision.shape = ground
		var body := StaticBody3D.new()
		body.name = "Ground_%d_%d" % [tile.x, tile.y]
		body.position = Vector3(tile.x * tile_size, 0.0, tile.y * tile_size)
		body.add_child(collision)
		_solid[tile] = body
		add_child(body)


func _tile_distance(tile: Vector2i) -> float:
	var nearest := INF
	for place in _places:
		var x := maxf(maxf(tile.x * tile_size - place.x, place.x - (tile.x + 1) * tile_size), 0.0)
		var z := maxf(maxf(tile.y * tile_size - place.z, place.z - (tile.y + 1) * tile_size), 0.0)
		nearest = minf(nearest, sqrt(x * x + z * z))
	return nearest


# On other threads.

func _begin(key: Vector3i, solid: bool) -> _Piece:
	var piece := _Piece.new()
	piece.task = WorkerThreadPool.add_task(_make.bind(piece, key, solid), solid, "BcTerrain")
	return piece


func _make(piece: _Piece, key: Vector3i, solid: bool) -> void:
	var step := tile_size * (1 << key.z) / quads
	var corner := Vector2(key.x, key.y) * step * quads
	var wide := quads + 3 # One row more on each side, for the normals.
	var heights := PackedFloat32Array()
	heights.resize(wide * wide)
	for z in wide:
		for x in wide:
			heights[z * wide + x] = height_at(corner.x + (x - 1) * step, corner.y + (z - 1) * step) if solid or _roads.is_empty() else _drawn_at(corner.x + (x - 1) * step, corner.y + (z - 1) * step, step)
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	for z in quads + 1:
		for x in quads + 1:
			var i := (z + 1) * wide + x + 1
			points.append(Vector3(x * step, heights[i], z * step))
			if not solid:
				var normal := Vector3(heights[i - 1] - heights[i + 1], 2.0 * step, heights[i - wide] - heights[i + wide]).normalized()
				normals.append(normal)
				colors.append(color_at(heights[i], normal.y))
	var triangles := _triangles
	for caves in _caves:
		if caves.gap().intersects(Rect2(corner, Vector2.ONE * step * quads)):
			triangles = _with_gap(triangles, points, corner, caves.gap())
	if solid:
		for i in range(0, triangles.size(), 3):
			if triangles[i] < points.size() and triangles[i + 1] < points.size() and triangles[i + 2] < points.size(): # Not the strip.
				piece.faces.append_array([points[triangles[i]], points[triangles[i + 1]], points[triangles[i + 2]]])
		return
	for i in _around():
		points.append(points[i] - Vector3(0, step * 2.0, 0))
		normals.append(normals[i])
		colors.append(colors[i])
	piece.arrays.resize(Mesh.ARRAY_MAX)
	piece.arrays[Mesh.ARRAY_VERTEX] = points
	piece.arrays[Mesh.ARRAY_NORMAL] = normals
	piece.arrays[Mesh.ARRAY_COLOR] = colors
	piece.arrays[Mesh.ARRAY_INDEX] = triangles


# A bit below the roads, and flat over a wider strip where the squares are large. So the ground never comes through a road.
func _drawn_at(x: float, z: float, squares: float) -> float:
	var y := _natural_at(x, z)
	var wider := minf((squares - step()) * 1.5, BcRoad.WIDEST)
	for i in range(_roads.size() - 1, -1, -1):
		y = _roads[i].ground_at(x, z, y, wider)
	for road in _roads:
		y = road.below(x, z, y, wider, squares * (0.02 + squares * 0.0015))
	return y


## The triangles without the squares inside a gap, and without the strip below those.
func _with_gap(triangles: PackedInt32Array, points: PackedVector3Array, corner: Vector2, gap: Rect2) -> PackedInt32Array:
	var found := PackedInt32Array()
	var inner := gap.grow(0.01)
	var count := points.size()
	for i in range(0, triangles.size(), 3):
		var inside := true
		for k in 3:
			var point := triangles[i + k]
			if point < count:
				inside = inside and inner.has_point(corner + Vector2(points[point].x, points[point].z))
		if not inside:
			found.append_array([triangles[i], triangles[i + 1], triangles[i + 2]])
	return found


func _wait_for_all() -> void:
	BcPaths.wait_for_threads(self)
	for piece: _Piece in _waiting.values() + _coming.values():
		WorkerThreadPool.wait_for_task_completion(piece.task)
	_waiting.clear()
	_coming.clear()


func _exit_tree() -> void:
	_wait_for_all()
	_seen.clear() # When it comes back into the tree it begins again.
