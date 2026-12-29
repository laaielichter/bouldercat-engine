class_name BcWorld
extends Node3D
## A world too large to have in the game at once. It is cut into square cells, and only the cells near what it follows are
## there. What Unreal calls World Partition. See docs/open-worlds.md.
##
## Two ways to fill it, also together: put nodes in it as children, or make a folder with a scene for each cell.
## A script can also make the cells: extend this class, as BcScatter does.

## A cell is there. For a cell from the folder this is the time to put back what was changed before.
signal cell_loaded(cell: Vector2i, node: Node3D)
## A cell is about to go. What has to be remembered about it, remember it now.
signal cell_unloading(cell: Vector2i, node: Node3D)

## The length and width of a cell in meters. Cell (0, 0) goes from x = 0, z = 0 to x = cell_size, z = cell_size.
@export_range(1.0, 10000.0) var cell_size := 64.0
## A cell comes when its edge is nearer than this.
@export var load_distance := 128.0
## It goes when its edge is this much further away than load_distance. So walking back and forth over a line costs nothing.
@export var keep_distance := 32.0
## The game waits for a cell that is nearer than this. Further ones arrive when they are ready, one per frame.
@export var wait_distance := 1.0
## A folder with a scene for each cell, "3_-2.tscn" for cell (3, -2). Places in it count from the corner of the cell.
@export_dir var folder := ""
## Scenes named "3_-2_far.tscn" take the place of a cell from load_distance up to this distance. 0: none.
@export var far_distance := 0.0
## Whether a cell from the folder comes back as it was left: without what was taken away, and with the states of nodes that
## have save_state(). See BcSave.
@export var remember := true
## What the world is there for, usually the player. Empty: the current camera.
@export var follow: Array[Node3D] = []

var _cells: Dictionary[Vector2i, Node3D] = {} # What is there now.
var _started: Dictionary[Vector2i, bool] = {} # What is being loaded.
var _far: Dictionary[Vector2i, Node3D] = {}
var _far_started: Dictionary[Vector2i, String] = {}
var _own: Dictionary[Vector2i, Node3D] = {} # The children that were put in by hand, for each cell.
var _left := {} # For each cell from the folder: how it was left, as BcSave.states_of() gives it.
var _places: Array[Vector3] = []
var _seen: Array[Vector3] = []
var _always_wait := false


func _init() -> void:
	process_physics_priority = -100 # The ground has to be there before the player moves.


func _ready() -> void:
	# In tests and in play the same game has to go the same way each time, however busy the computer is.
	_always_wait = must_be_the_same()
	sort_children.call_deferred() # After _ready() of the scene, so its @onready variables still find them.


## Whether this run must not depend on how fast the computer is: tests, play, train and shot, but not bench or a real game.
static func must_be_the_same() -> bool:
	if not OS.has_environment("BOULDERCAT_JOB"):
		return DisplayServer.get_name() == "headless"
	var job: Variant = JSON.parse_string(OS.get_environment("BOULDERCAT_JOB"))
	return not (job is Dictionary and (job as Dictionary).get("mode") == "bench" and not (job as Dictionary).get("counts", false))


## The cell a place is in.
func cell_at(place: Vector3) -> Vector2i:
	return Vector2i(floori(place.x / cell_size), floori(place.z / cell_size))


## The corner of a cell with the smallest x and z.
func corner_of(cell: Vector2i) -> Vector3:
	return Vector3(cell.x * cell_size, 0.0, cell.y * cell_size)


## The cells that are there now.
func loaded_cells() -> Array[Vector2i]:
	return _cells.keys()


## The node of a cell, or null when it isn't there.
func cell_node(cell: Vector2i) -> Node3D:
	return _cells.get(cell)


## Puts a new node in the cell where it stands. Its position counts from the origin, not from the corner of the cell.
## To take it out again, free it; that works too while its cell is away.
func put(node: Node3D) -> void:
	_move(node, cell_at(node.position))


## What was put in by hand or with put(), also what is in cells that are away now. Not what comes from the folder.
func own_children() -> Array[Node]:
	var cells: Array = _cells.values() + _far.values()
	var found: Array[Node] = []
	for child in get_children():
		if not cells.has(child):
			found.append(child)
	for cell: Node3D in _own.values():
		for child in cell.get_children():
			if child.name != &"Scene":
				found.append(child)
	return found


## Gives what is a child of the world itself to the cell it stands in.
func sort_children() -> void:
	for child in own_children():
		if child.get_parent() == self and child is Node3D:
			_move(child, cell_at((child as Node3D).global_position))
	_seen.clear() # So that the next frame chooses again.


## For BcSave.
func save_state() -> Dictionary:
	for cell in _cells:
		_remember(cell)
	return {"cells": _left}


func load_state(state: Dictionary) -> void:
	_left = state.get("cells", {})
	for cell in _cells:
		_put_back(cell)


## Loads everything around the places right now, for example after a jump to the other side of the world.
func load_now() -> void:
	_update(true)


## How far a cell is from the nearest thing that is followed. 0 inside it.
func distance_to(cell: Vector2i) -> float:
	var nearest := INF
	for place in _places:
		var x := maxf(maxf(cell.x * cell_size - place.x, place.x - (cell.x + 1) * cell_size), 0.0)
		var z := maxf(maxf(cell.y * cell_size - place.z, place.z - (cell.y + 1) * cell_size), 0.0)
		nearest = minf(nearest, sqrt(x * x + z * z))
	return nearest


## Where the followed things are now. Things that were freed don't count.
static func places_of(followed: Array[Node3D], of: Node) -> Array[Vector3]:
	var found: Array[Vector3] = []
	for node: Variant in followed:
		if is_instance_valid(node) and (node as Node3D).is_inside_tree():
			found.append((node as Node3D).global_position)
	if found.is_empty() and followed.is_empty():
		var camera := of.get_viewport().get_camera_3d()
		if camera:
			found.append(camera.global_position)
	return found


func _physics_process(_delta: float) -> void:
	_update(_always_wait)


func _update(wait: bool) -> void:
	_places = places_of(follow, self)
	if _places.is_empty():
		return
	var moved := _places.size() != _seen.size()
	for i in _places.size():
		moved = moved or _places[i].distance_squared_to(_seen[i]) > 1.0
	if moved:
		_seen = _places.duplicate()
		_choose()
	if not _started.is_empty():
		_finish_some(wait)
	if not _far_started.is_empty():
		_finish_far(wait)


func _choose() -> void:
	for cell: Vector2i in _cells.keys():
		if distance_to(cell) > load_distance + keep_distance:
			_unload(cell)
	for cell in _cells_within(load_distance):
		if not _cells.has(cell) and not _started.has(cell) and _start_cell(cell):
			_started[cell] = true
	if far_distance <= 0.0:
		return
	for cell: Vector2i in _far.keys():
		if distance_to(cell) > far_distance + keep_distance:
			_far[cell].queue_free()
			_far.erase(cell)
	for cell in _cells_within(far_distance):
		var path := _path(cell, "_far")
		if not _far.has(cell) and not _far_started.has(cell) and ResourceLoader.exists(path):
			ResourceLoader.load_threaded_request(path)
			_far_started[cell] = path


func _cells_within(distance: float) -> Array[Vector2i]:
	var found: Dictionary[Vector2i, bool] = {}
	for place in _places:
		var first := cell_at(place - Vector3(distance, 0, distance))
		var last := cell_at(place + Vector3(distance, 0, distance))
		for z in range(first.y, last.y + 1):
			for x in range(first.x, last.x + 1):
				if not found.has(Vector2i(x, z)) and distance_to(Vector2i(x, z)) <= distance:
					found[Vector2i(x, z)] = true
	return found.keys()


func _finish_some(wait: bool) -> void:
	var order := _started.keys()
	order.sort_custom(func(a: Vector2i, b: Vector2i) -> bool: return distance_to(a) < distance_to(b))
	var one_more := true
	for cell: Vector2i in order:
		var must := wait or distance_to(cell) < wait_distance
		if not must and not (one_more and _cell_is_ready(cell)):
			continue
		one_more = one_more and must
		_started.erase(cell)
		var node := _finish_cell(cell)
		if distance_to(cell) > load_distance + keep_distance: # It came too late.
			_drop_cell(cell, node)
			continue
		_cells[cell] = node
		if not node.is_inside_tree():
			add_child(node)
		_put_back(cell)
		if _far.has(cell):
			_far[cell].hide()
		cell_loaded.emit(cell, node)


func _finish_far(wait: bool) -> void:
	for cell: Vector2i in _far_started.keys():
		var path := _far_started[cell]
		if not wait and ResourceLoader.load_threaded_get_status(path) == ResourceLoader.THREAD_LOAD_IN_PROGRESS:
			continue
		_far_started.erase(cell)
		var scene := ResourceLoader.load_threaded_get(path) as PackedScene
		if scene:
			var node := scene.instantiate() as Node3D
			node.position = corner_of(cell)
			node.visible = not _cells.has(cell)
			_far[cell] = node
			add_child(node)
		if not wait:
			return


func _unload(cell: Vector2i) -> void:
	var node := _cells[cell]
	cell_unloading.emit(cell, node)
	_remember(cell)
	_cells.erase(cell)
	if _far.has(cell):
		_far[cell].show()
	_drop_cell(cell, node)


func _path(cell: Vector2i, end := "") -> String:
	return "" if folder.is_empty() else folder.path_join("%d_%d%s.tscn" % [cell.x, cell.y, end])


func _remember(cell: Vector2i) -> void:
	var scene := _cells[cell].get_node_or_null(^"Scene")
	if scene and remember:
		var left := BcSave.states_of(scene)
		_left.erase(cell)
		if left.values().any(func(part: Variant) -> bool: return not part.is_empty()):
			_left[cell] = left


func _put_back(cell: Vector2i) -> void:
	var scene := _cells[cell].get_node_or_null(^"Scene")
	if scene and remember and _left.has(cell):
		BcSave.put_states(scene, _left[cell])


## Gives a node to the cell it stands in. When that cell is far away, the node leaves the game until the cell comes back.
func _move(node: Node, cell: Vector2i) -> void:
	if not _own.has(cell):
		_own[cell] = _cells[cell] if _cells.has(cell) else _empty_cell(cell)
	node.owner = null
	if node.get_parent():
		node.get_parent().remove_child(node)
	_own[cell].add_child(node) # A cell stands in the origin, so the place of the node stays the same.
	if not _cells.has(cell) and not _started.has(cell) and distance_to(cell) <= load_distance:
		_cells[cell] = _own[cell]
		add_child(_own[cell])
		cell_loaded.emit(cell, _own[cell])


static func _empty_cell(cell: Vector2i) -> Node3D:
	var node := Node3D.new()
	node.name = "Cell_%d_%d" % [cell.x, cell.y]
	return node


# The four functions below are what BcScatter does in its own way.

## Begins to load a cell, on other threads. Returns false when there is nothing in it.
func _start_cell(cell: Vector2i) -> bool:
	var path := _path(cell)
	if ResourceLoader.exists(path):
		return ResourceLoader.load_threaded_request(path) == OK
	return _own.has(cell)


func _cell_is_ready(cell: Vector2i) -> bool:
	var path := _path(cell)
	return not ResourceLoader.exists(path) or ResourceLoader.load_threaded_get_status(path) != ResourceLoader.THREAD_LOAD_IN_PROGRESS


## Waits until the cell is ready and gives its node.
func _finish_cell(cell: Vector2i) -> Node3D:
	var node: Node3D = _own[cell] if _own.has(cell) else _empty_cell(cell)
	var path := _path(cell)
	if ResourceLoader.exists(path):
		var scene := ResourceLoader.load_threaded_get(path) as PackedScene
		if scene:
			var content := scene.instantiate()
			content.name = "Scene"
			if content is Node3D:
				(content as Node3D).position = corner_of(cell)
			node.add_child(content)
	return node


## Takes a cell away. Children that were put in by hand are kept as they are, for when the cell comes back.
func _drop_cell(cell: Vector2i, node: Node3D) -> void:
	if not _own.has(cell):
		node.queue_free()
		return
	var scene := node.get_node_or_null(^"Scene")
	if scene:
		node.remove_child(scene)
		scene.queue_free()
	if node.is_inside_tree():
		for child in node.get_children(): # What walked to another cell belongs there now.
			if child is Node3D and cell_at((child as Node3D).global_position) != cell:
				_move(child, cell_at((child as Node3D).global_position))
		remove_child(node)


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		for node: Variant in _own.values():
			if is_instance_valid(node) and not (node as Node).is_inside_tree() and not (node as Node).get_parent():
				(node as Node).free()
