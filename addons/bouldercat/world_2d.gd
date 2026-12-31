class_name BcWorld2D
extends Node2D
## A 2D world without an end: tiles by a rule of yours, and things in cells. Only what is near the screen is in the game.
## Seen from the side or from above. See docs/open-worlds.md.
##
## Three ways to fill it, also together: a rule for the tiles, a function that puts things in a new cell, and a folder with a
## scene for each cell. All places count from this node. In a Parallax2D it is an endless background.

## A cell is there.
signal cell_loaded(cell: Vector2i, node: Node2D)
## A cell is about to go. What has to be remembered about it, remember it now.
signal cell_unloading(cell: Vector2i, node: Node2D)

## The tiles. tiles_from() makes them from a list of pictures.
@export var tile_set: TileSet
## Another number is another world, for random_of() and for a noise that you give this seed.
@export var world_seed := 1
## Tiles along one side of a cell. Without a tile_set a tile counts as 16 points.
@export_range(4, 256) var cell_tiles := 16
## A cell comes when it is nearer to the edge of the screen than this, in points.
@export var load_distance := 512.0
## It goes when it is this much further away than load_distance. So walking back and forth over a line costs nothing.
@export var keep_distance := 256.0
## The game waits for a cell that is nearer than this. Further ones arrive when they are ready, one per frame.
@export var wait_distance := 64.0
## A folder with a scene for each cell, "3_-2.tscn" for cell (3, -2). Places in it count from the corner of the cell.
@export_dir var folder := ""
## Whether a cell comes back as it was left: without what was taken away, and with the states of nodes that have
## save_state(). See BcSave.
@export var remember := true
## What else the world is there for, next to the screen: whatever has to stand on ground far away from it.
@export var follow: Array[Node2D] = []

## Which tile is where: func(place: Vector2i) -> Variant. The place counts in tiles, and y goes down. A whole number is the
## number of a picture of tiles_from(), or the source of another TileSet; -1 is nothing. A Vector2i is a tile of the first
## source. It runs on several threads at once, so it may only read. Set it in _ready() of the scene; after a later change call
## rebuild().
var rule := Callable()
## Puts things in a cell when it comes: func(cell: Vector2i, things: Node2D, random: RandomNumberGenerator) -> void. things stands
## in the corner of the cell, and random gives the same numbers for the same cell each time. What was taken away stays away.
var fill := Callable()

const _AROUND: Array[Vector2i] = [Vector2i.ZERO, Vector2i.UP, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.LEFT]

var _cells: Dictionary[Vector2i, Node2D] = {} # What is there now.
var _started: Dictionary[Vector2i, _Making] = {} # What is being made.
var _own: Dictionary[Vector2i, Node2D] = {} # The children that were put in by hand, for each cell.
var _left := {} # For each cell: how its things were left, as BcSave.states_of() gives it.
var _changed: Dictionary[Vector2i, Dictionary] = {} # For each cell: the tiles that are no longer as the rule says.
var _grids: Dictionary[int, Vector2i] = {} # How many tiles the picture of each source has next to and below each other.
var _levels: Dictionary[int, int] = {} # For each source with edges: 1 when nothing stops at it, and 2 when it is solid.
var _first_source := 0
var _solid: Dictionary[Vector3i, bool] = {}
var _near: Array[Rect2] = []
var _seen: Array[Rect2] = []
var _always_wait := false


## The tiles of a cell, made on another thread.
class _Making:
	extends RefCounted
	var task := -1
	var data := PackedByteArray()


func _init() -> void:
	process_physics_priority = -100 # The ground has to be there before the player moves,
	process_priority = 1000 # and what the camera sees after it moved.


func _ready() -> void:
	# In tests and in play the same game has to go the same way each time, however busy the computer is.
	_always_wait = BcWorld.must_be_the_same()
	_prepare()
	sort_children.call_deferred() # After _ready() of the scene, so its @onready variables still find them.


func _exit_tree() -> void:
	for cell in _started:
		if _started[cell].task >= 0:
			WorkerThreadPool.wait_for_task_completion(_started[cell].task)
	_started.clear()
	_seen.clear()


## Makes a TileSet from pictures, for rules that give the number of a picture. A picture that is larger than a tile is cut up, and
## goes on over the tiles next to each other. open: the numbers of the pictures that nothing stops at, such as flowers or a wall in the
## background. one_way: those that can be jumped through from below. edges: whether tiles next to nothing get a dark line there, and
## round corners. Not for pictures of more than 128 points.
static func tiles_from(pictures: Array[Texture2D], tile_size := 16, open: Array[int] = [], one_way: Array[int] = [], edges := true) -> TileSet:
	var made := TileSet.new()
	made.tile_size = Vector2i(tile_size, tile_size)
	made.add_physics_layer()
	var half := tile_size / 2.0
	var whole := PackedVector2Array([Vector2(-half, -half), Vector2(half, -half), Vector2(half, half), Vector2(-half, half)])
	for number in pictures.size():
		var source := TileSetAtlasSource.new()
		source.texture = pictures[number]
		var small := Vector2i(tile_size, tile_size).min(Vector2i(pictures[number].get_size()))
		if edges and small.x == tile_size and small.y == tile_size and pictures[number].get_width() <= 128 and pictures[number].get_height() <= 128:
			source.texture = _with_edges(pictures[number], tile_size)
			source.set_meta(&"edges", 1 if number in open else 2)
		source.texture_region_size = small
		made.add_source(source, number)
		var grid := source.get_atlas_grid_size()
		for y in grid.y:
			for x in grid.x:
				source.create_tile(Vector2i(x, y))
				if number in open:
					continue
				var data := source.get_tile_data(Vector2i(x, y), 0)
				data.add_collision_polygon(0)
				data.set_collision_polygon_points(0, 0, whole)
				data.set_collision_polygon_one_way(0, 0, number in one_way)
	return made


# The picture 16 times, in four rows: for each way in which the four sides can be free. 1 is above, 2 right, 4 below, 8 left.
static func _with_edges(picture: Texture2D, size: int) -> Texture2D:
	var image := picture.get_image()
	if image.is_compressed():
		image.decompress()
	image.clear_mipmaps()
	image.convert(Image.FORMAT_RGBA8)
	var grid := image.get_size() / size
	var sheet := Image.create_empty(grid.x * size * 4, grid.y * size * 4, false, Image.FORMAT_RGBA8)
	var line := maxf(size / 16.0, 1.0)
	var radius := size * 0.3
	for free in 16:
		var shape := Image.create_empty(size, size, false, Image.FORMAT_RGBA8) # What is left of the tile.
		var shade := Image.create_empty(size, size, false, Image.FORMAT_RGBA8) # And what goes over it.
		for y in size:
			for x in size:
				var from_side := Vector2(minf(size if free & 8 == 0 else x + 0.5, size if free & 2 == 0 else size - x - 0.5), minf(size if free & 1 == 0 else y + 0.5, size if free & 4 == 0 else size - y - 0.5))
				var inside := minf(from_side.x, from_side.y)
				if from_side.x < radius and from_side.y < radius:
					inside = radius - Vector2(radius, radius).distance_to(from_side)
				if inside > 0.0:
					shape.set_pixel(x, y, Color.WHITE)
				if inside < line:
					shade.set_pixel(x, y, Color(0, 0, 0, 0.6))
				elif inside < line * 2.0 and from_side.y == inside and free & 1 and y < size / 2.0:
					shade.set_pixel(x, y, Color(1, 1, 1, 0.25)) # Light from above.
				elif inside < line * 3.0:
					shade.set_pixel(x, y, Color(0, 0, 0, 0.15))
		for y in grid.y:
			for x in grid.x:
				var to := (Vector2i(free & 3, free >> 2) * grid + Vector2i(x, y)) * size
				var tile := image.get_region(Rect2i(Vector2i(x, y) * size, Vector2i(size, size)))
				tile.blend_rect(shade, Rect2i(0, 0, size, size), Vector2i.ZERO)
				sheet.blit_rect_mask(tile, shape, Rect2i(0, 0, size, size), to)
	return ImageTexture.create_from_image(sheet)


## The size of a tile in points.
func tile_size() -> Vector2:
	return Vector2(tile_set.tile_size) if tile_set else Vector2(16, 16)


## The size of a cell in points.
func cell_size() -> Vector2:
	return tile_size() * cell_tiles


## The cell that a place in the game is in.
func cell_at(place: Vector2) -> Vector2i:
	return Vector2i((place / cell_size()).floor())


## The corner of a cell at the left and the top.
func corner_of(cell: Vector2i) -> Vector2:
	return Vector2(cell) * cell_size()


## The tile that a place in the game is in, as the rule counts them.
func tile_place(at: Vector2) -> Vector2i:
	return Vector2i((at / tile_size()).floor())


## The middle of a tile, in the game.
func middle_of(place: Vector2i) -> Vector2:
	return (Vector2(place) + Vector2(0.5, 0.5)) * tile_size()


## What is there: what set_tile() put there, or else what the rule says. Works everywhere, also far from the screen.
func tile_at(place: Vector2i) -> Variant:
	var changed: Dictionary = _changed.get(_cell_of(place), {})
	if changed.has(place):
		return changed[place]
	return rule.call(place) if rule.is_valid() else -1


## Puts another tile there: what the rule can give, so -1 takes it away. The world remembers it, and so does BcSave.
func set_tile(place: Vector2i, tile: Variant) -> void:
	var cell := _cell_of(place)
	if not _changed.has(cell):
		_changed[cell] = {}
	_changed[cell][place] = tile
	_write_around(place)


## Whether bodies stop at the tile that is there.
func is_solid(place: Vector2i) -> bool:
	var tile := _known(tile_at(place), place, 0)
	if tile.x < 0 or not tile_set:
		return false
	if not _solid.has(tile):
		var source := tile_set.get_source(tile.x) as TileSetAtlasSource
		var data := source.get_tile_data(Vector2i(tile.y, tile.z), 0) if source and source.has_tile(Vector2i(tile.y, tile.z)) else null
		_solid[tile] = data != null and range(tile_set.get_physics_layers_count()).any(func(layer: int) -> bool: return data.get_collision_polygons_count(layer) > 0)
	return _solid[tile]


## Numbers that are the same each time for this cell of this world.
func random_of(cell: Vector2i) -> RandomNumberGenerator:
	var random := RandomNumberGenerator.new()
	random.seed = hash([world_seed, cell])
	return random


## The cells that are there now.
func loaded_cells() -> Array[Vector2i]:
	return _cells.keys()


## The node of a cell, or null when it isn't there.
func cell_node(cell: Vector2i) -> Node2D:
	return _cells.get(cell)


## Puts a new node in the cell where it stands. Its position counts from the origin, not from the corner of the cell.
## To take it out again, free it; that works too while its cell is away.
func put(node: Node2D) -> void:
	_move(node, cell_at(node.position))


## What was put in by hand or with put(), also what is in cells that are away now.
func own_children() -> Array[Node]:
	var cells := _cells.values()
	var found: Array[Node] = []
	for child in get_children():
		if not cells.has(child):
			found.append(child)
	for cell: Node2D in _own.values():
		for child in cell.get_children():
			if child.name not in [&"Tiles", &"Things"]:
				found.append(child)
	return found


## Gives what is a child of the world itself to the cell it stands in.
func sort_children() -> void:
	for child in own_children():
		if child.get_parent() == self and child is Node2D:
			_move(child, cell_at((child as Node2D).position))
	_seen.clear() # So that the next frame chooses again.


## Makes everything again, after rule, fill or tile_set was changed. What set_tile() changed stays.
func rebuild() -> void:
	_exit_tree()
	for cell: Vector2i in _cells.keys():
		_unload(cell)
	_prepare()


## Makes everything around the screen right now, for example after a jump to the other side of the world.
func load_now() -> void:
	_seen.clear()
	_update(true)


## How far a cell is from the screen, or from the nearest thing that is followed. 0 when it touches it.
func distance_to(cell: Vector2i) -> float:
	var nearest := INF
	var from := corner_of(cell)
	var to := from + cell_size()
	for part in _near:
		nearest = minf(nearest, Vector2(maxf(maxf(from.x - part.end.x, part.position.x - to.x), 0.0), maxf(maxf(from.y - part.end.y, part.position.y - to.y), 0.0)).length())
	return nearest


## For BcSave.
func save_state() -> Dictionary:
	for cell in _cells:
		_remember(cell)
	return {"cells": _left, "tiles": _changed}


func load_state(state: Dictionary) -> void:
	var before := _changed
	_left = state.get("cells", {})
	_changed = {}
	for cell: Vector2i in state.get("tiles", {}):
		_changed[cell] = state.tiles[cell]
	for cell: Vector2i in before:
		for place: Vector2i in before[cell]:
			_write_around(place)
	for cell in _cells:
		_write_changes(cell)
		_put_back(cell)


func _physics_process(_delta: float) -> void:
	_update(_always_wait)


func _process(_delta: float) -> void:
	_update(_always_wait)


func _prepare() -> void:
	_grids.clear()
	_levels.clear()
	_solid.clear()
	if not tile_set:
		return
	if tile_set.tile_shape != TileSet.TILE_SHAPE_SQUARE:
		push_error("BcWorld2D: only square tiles work here, not isometric ones or hexagons.")
	_first_source = tile_set.get_source_id(0) if tile_set.get_source_count() else 0
	for i in tile_set.get_source_count():
		var source := tile_set.get_source(tile_set.get_source_id(i)) as TileSetAtlasSource
		if source and source.texture:
			_grids[tile_set.get_source_id(i)] = source.get_atlas_grid_size()
			if source.has_meta(&"edges"):
				_grids[tile_set.get_source_id(i)] /= 4
				_levels[tile_set.get_source_id(i)] = source.get_meta(&"edges")


func _update(wait: bool) -> void:
	_near = [get_global_transform_with_canvas().affine_inverse() * get_viewport().get_visible_rect()]
	for node: Variant in follow:
		if is_instance_valid(node) and (node as Node2D).is_inside_tree():
			_near.append(Rect2(to_local((node as Node2D).global_position), Vector2.ZERO))
	var moved := _near.size() != _seen.size()
	for i in _near.size():
		moved = moved or _near[i].position.distance_squared_to(_seen[i].position) > 100.0 or _near[i].end.distance_squared_to(_seen[i].end) > 100.0
	if moved:
		_seen = _near.duplicate()
		_choose()
	if not _started.is_empty():
		_finish_some(wait)


func _choose() -> void:
	for cell: Vector2i in _cells.keys():
		if distance_to(cell) > load_distance + keep_distance:
			_unload(cell)
	for part in _near:
		var first := cell_at(part.position - Vector2.ONE * load_distance)
		var last := cell_at(part.end + Vector2.ONE * load_distance)
		for y in range(first.y, last.y + 1):
			for x in range(first.x, last.x + 1):
				var cell := Vector2i(x, y)
				if not _cells.has(cell) and not _started.has(cell) and distance_to(cell) <= load_distance:
					_start(cell)


func _start(cell: Vector2i) -> void:
	var making := _Making.new()
	if rule.is_valid() and tile_set:
		making.task = WorkerThreadPool.add_task(_make_tiles.bind(making, cell * cell_tiles))
	if ResourceLoader.exists(_path(cell)):
		ResourceLoader.load_threaded_request(_path(cell))
	_started[cell] = making


# On another thread. In the form in which a TileMapLayer keeps its tiles: 12 bytes for each.
func _make_tiles(making: _Making, first: Vector2i) -> void:
	var wide := cell_tiles + 2 # With one more on each side, for the edges.
	var tiles := []
	tiles.resize(wide * wide)
	for i in wide * wide:
		@warning_ignore("integer_division")
		tiles[i] = rule.call(first + Vector2i(i % wide - 1, i / wide - 1))
	var data := PackedByteArray()
	data.resize(2 + 12 * cell_tiles * cell_tiles)
	data.fill(0)
	var at := 2
	for y in cell_tiles:
		for x in cell_tiles:
			var i := (y + 1) * wide + x + 1
			var tile := _known(tiles[i], first + Vector2i(x, y), _free(tiles[i], tiles[i - wide], tiles[i + 1], tiles[i + wide], tiles[i - 1]))
			if tile.x < 0:
				continue
			data.encode_u16(at, x)
			data.encode_u16(at + 2, y)
			data.encode_u16(at + 4, tile.x)
			data.encode_u16(at + 6, tile.y)
			data.encode_u16(at + 8, tile.z)
			at += 12
	making.data = data.slice(0, at)


## What a rule gives as source, column and row. A source of -1 is nothing. free: which of its sides have an edge.
func _known(tile: Variant, place: Vector2i, free: int) -> Vector3i:
	if tile is int:
		var grid: Vector2i = _grids.get(tile, Vector2i.ZERO)
		if grid.x < 1 or grid.y < 1:
			return Vector3i(-1, 0, 0)
		return Vector3i(tile, posmod(place.x, grid.x) + (free & 3) * grid.x, posmod(place.y, grid.y) + (free >> 2) * grid.y)
	if tile is Vector2i and (tile as Vector2i).x >= 0:
		return Vector3i(_first_source, (tile as Vector2i).x, (tile as Vector2i).y)
	return Vector3i(-1, 0, 0)


## The sides of a tile that have an edge: where there is nothing, and for a solid one also where nothing stops a body.
func _free(tile: Variant, above: Variant, right: Variant, below: Variant, left: Variant) -> int:
	var level: int = _levels.get(tile, 0) if tile is int else 0
	return 0 if level == 0 else int(_level(above) < level) | int(_level(right) < level) << 1 | int(_level(below) < level) << 2 | int(_level(left) < level) << 3


func _level(tile: Variant) -> int:
	if tile is int:
		return _levels.get(tile, 2) if _grids.has(tile) else 0
	return 2 if tile is Vector2i and (tile as Vector2i).x >= 0 else 0


func _finish_some(wait: bool) -> void:
	var order := _started.keys()
	if not wait: # Otherwise all of them come now.
		order.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return distance_to(a) < distance_to(b))
	var one_more := true
	for cell: Vector2i in order:
		var must := wait or distance_to(cell) <= wait_distance
		if not must and not (one_more and _is_ready(cell)):
			continue
		one_more = one_more and must
		_finish(cell)


func _is_ready(cell: Vector2i) -> bool:
	var task := _started[cell].task
	return (task < 0 or WorkerThreadPool.is_task_completed(task)) and (not ResourceLoader.exists(_path(cell)) or ResourceLoader.load_threaded_get_status(_path(cell)) != ResourceLoader.THREAD_LOAD_IN_PROGRESS)


func _finish(cell: Vector2i) -> void:
	var making := _started[cell]
	_started.erase(cell)
	if making.task >= 0:
		WorkerThreadPool.wait_for_task_completion(making.task)
	var scene := ResourceLoader.load_threaded_get(_path(cell)) as PackedScene if ResourceLoader.exists(_path(cell)) else null
	if distance_to(cell) > load_distance + keep_distance: # It came too late.
		return
	var node: Node2D = _own[cell] if _own.has(cell) else _empty_cell(cell)
	_cells[cell] = node
	var layer: TileMapLayer = null
	if tile_set:
		layer = TileMapLayer.new()
		layer.name = "Tiles"
		layer.position = corner_of(cell)
		layer.tile_set = tile_set
		if making.data.size() > 2:
			layer.tile_map_data = making.data
		node.add_child(layer)
		node.move_child(layer, 0)
		_write_changes(cell)
	var things: Node = scene.instantiate() if scene else Node2D.new() if fill.is_valid() else null
	if things:
		things.name = "Things"
		if things is Node2D:
			(things as Node2D).position = corner_of(cell)
		node.add_child(things)
	add_child(node)
	if layer:
		layer.update_internals() # Now, and not in the next frame: this one may show it already.
	if things and fill.is_valid():
		var before := things.get_child_count()
		fill.call(cell, things, random_of(cell))
		var made: Array[StringName] = []
		for child: Node in things.get_children().slice(before):
			if String(child.name).begins_with("@"): # So that it has the same name the next time.
				child.name = "Thing%d" % child.get_index()
			made.append(child.name)
		things.set_meta(&"made", made)
	_put_back(cell)
	cell_loaded.emit(cell, node)


func _unload(cell: Vector2i) -> void:
	var node := _cells[cell]
	cell_unloading.emit(cell, node)
	_remember(cell)
	_cells.erase(cell)
	if not _own.has(cell):
		node.queue_free()
		return
	# Children that were put in by hand are kept as they are, for when the cell comes back.
	for made: StringName in [&"Tiles", &"Things"]:
		var part := node.get_node_or_null(NodePath(made))
		if part:
			node.remove_child(part)
			part.queue_free()
	for child in node.get_children(): # What walked to another cell belongs there now.
		if child is Node2D and cell_at((child as Node2D).position) != cell:
			_move(child, cell_at((child as Node2D).position))
	remove_child(node)


func _path(cell: Vector2i) -> String:
	return "" if folder.is_empty() else folder.path_join("%d_%d.tscn" % [cell.x, cell.y])


func _cell_of(place: Vector2i) -> Vector2i:
	return Vector2i(floori(float(place.x) / cell_tiles), floori(float(place.y) / cell_tiles))


func _write(place: Vector2i) -> void:
	var cell := _cell_of(place)
	var layer := _cells[cell].get_node_or_null(^"Tiles") as TileMapLayer if _cells.has(cell) else null
	if layer:
		var tile: Variant = tile_at(place)
		var known := _known(tile, place, _free(tile, tile_at(place + Vector2i.UP), tile_at(place + Vector2i.RIGHT), tile_at(place + Vector2i.DOWN), tile_at(place + Vector2i.LEFT)))
		layer.set_cell(place - cell * cell_tiles, known.x, Vector2i(known.y, known.z) if known.x >= 0 else Vector2i(-1, -1))


## A tile that changed, and those next to it, because their edges depend on it.
func _write_around(place: Vector2i) -> void:
	for step in _AROUND:
		_write(place + step)


## Everything that isn't as the rule says, in a cell that came.
func _write_changes(cell: Vector2i) -> void:
	for beside in _AROUND:
		for place: Vector2i in _changed.get(cell + beside, {}):
			for step in _AROUND:
				if _cell_of(place + step) == cell:
					_write(place + step)


func _remember(cell: Vector2i) -> void:
	var things := _cells[cell].get_node_or_null(^"Things")
	if things and remember:
		var left := BcSave.states_of(things)
		left.taken = things.get_meta(&"made", []).filter(func(part: StringName) -> bool: return not things.has_node(NodePath(part)) or things.get_node(NodePath(part)).is_queued_for_deletion())
		_left.erase(cell)
		if left.values().any(func(part: Variant) -> bool: return not part.is_empty()):
			_left[cell] = left


func _put_back(cell: Vector2i) -> void:
	var things := _cells[cell].get_node_or_null(^"Things")
	if things and remember and _left.has(cell):
		for part: String in _left[cell].taken:
			if things.has_node(part):
				things.get_node(part).free()
		BcSave.put_states(things, _left[cell])


## Gives a node to the cell it stands in. When that cell is far away, the node leaves the game until the cell comes back.
func _move(node: Node, cell: Vector2i) -> void:
	if not _own.has(cell):
		_own[cell] = _cells[cell] if _cells.has(cell) else _empty_cell(cell)
	node.owner = null
	if node.get_parent():
		node.get_parent().remove_child(node)
	_own[cell].add_child(node) # A cell stands in the origin, so the place of the node stays the same.


static func _empty_cell(cell: Vector2i) -> Node2D:
	var node := Node2D.new()
	node.name = "Cell_%d_%d" % [cell.x, cell.y]
	return node


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for node: Variant in _own.values():
			if is_instance_valid(node) and not (node as Node).is_inside_tree() and not (node as Node).get_parent():
				(node as Node).free()
