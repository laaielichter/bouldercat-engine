class_name BcSave
extends RefCounted
## Saves and loads a whole game: BcSave.save_game("slot1") and BcSave.load_game("slot1"). It needs no node. What Unreal calls
## SaveGame, but it finds everything by itself. See docs/gameplay.md.
##
## - A node that has save_state() decides what is kept of it. Without load_state(state) the same properties are set again.
## - What was made during the game comes back, and what was taken away stays away.
## - The file holds only data. Loading one of somebody else runs none of its text, and makes only scenes of this game.

const FOLDER := "user://saves"

## Your own number. Make it one higher when old files need a change, and make that change in upgrade.
static var version := 1
## func(nodes: Dictionary, from: int) for a file with a lower version. nodes has the state of each node by its path.
static var upgrade := Callable()

static var _files: Dictionary[String, Dictionary] = {} # For each scene file its nodes, and whether they have save_state().
static var _next := {} # What is being loaded.
static var _view := _View.new()


## What is there while saving or loading. The path of a node is the same before and after.
class _View:
	extends RefCounted
	var paths: Dictionary[Node, String] = {}
	var nodes: Dictionary[String, Node] = {}
	var known: Dictionary[String, bool] = {} # What comes with a scene file, whether it is still there or not.
	var made: Dictionary[String, String] = {} # What doesn't, with the file that makes it.


## Saves the game as it is now. about: what the menu shows, such as {"place": "The old mill"}. slots() gives it back.
static func save_game(slot: String, about := {}) -> Error:
	var tree := Engine.get_main_loop() as SceneTree
	var path := _path_of_slot(slot)
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	if not tree.current_scene:
		push_error("BcSave: there is no scene now, so there is nothing to save.")
		return ERR_UNCONFIGURED
	var data := states_of(tree.current_scene)
	for node in tree.root.get_children():
		if node != tree.current_scene:
			var more := states_of(node, "/root/" + node.name)
			(data.nodes as Dictionary).merge(more.nodes)
			(data.made as Dictionary).merge(more.made)
			(data.gone as Array).append_array(more.gone)
	var head := {"bouldercat_save": 1, "version": version, "time": int(Time.get_unix_time_from_system()), "scene": tree.current_scene.scene_file_path, "about": _to_text(_only_data(about, "about")), "gone": data.gone, "made": data.made}
	# One line for each thing, so that people, agents and git can read it.
	var lines := PackedStringArray()
	for key: String in head:
		lines.append("%s: %s" % [JSON.stringify(key), JSON.stringify(head[key], "", false)])
	var states := PackedStringArray()
	for node_path: String in data.nodes:
		states.append("%s: %s" % [JSON.stringify(node_path), JSON.stringify(_to_text(data.nodes[node_path]), "", false, true)])
	lines.append("\"nodes\": {\n%s\n}" % ",\n".join(states))
	return _write(path, "{\n%s\n}\n" % ",\n".join(lines))


## Goes on where a slot was saved. When it gives OK, the scene of that moment comes at the end of this frame, with everything
## as it was. Otherwise nothing happens. When the last file is broken, the one before it is used.
static func load_game(slot: String) -> Error:
	var path := _path_of_slot(slot)
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	var data := _read(path)
	if data.is_empty():
		data = _read(path + ".old")
		if data.is_empty():
			return ERR_FILE_CORRUPT if FileAccess.file_exists(path) else ERR_FILE_NOT_FOUND
		push_warning("BcSave: the last file of '%s' is broken or gone, so the one before it is used." % slot)
	if data.version > version:
		push_warning("BcSave: '%s' was made by a newer version of this game." % slot)
		return ERR_FILE_UNRECOGNIZED
	if data.scene != "" and (not _is_ours(data.scene) or data.scene.ends_with(".gd") or not ResourceLoader.exists(data.scene)):
		push_warning("BcSave: '%s' was saved in the scene %s, which isn't there." % [slot, data.scene])
		return ERR_FILE_MISSING_DEPENDENCIES
	if data.version < version and upgrade.is_valid():
		upgrade.call(data.nodes, data.version)
	_next = data
	_switch.call_deferred()
	return OK


## What can be loaded, the newest first: {"slot", "time", "version", "about"}. time is in seconds since 1970.
static func slots() -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var names := {}
	for file in DirAccess.get_files_at(FOLDER) if DirAccess.dir_exists_absolute(FOLDER) else PackedStringArray():
		if file.ends_with(".json") or file.ends_with(".json.old"):
			names[file.trim_suffix(".old").trim_suffix(".json")] = true
	for slot: String in names:
		var data := _read(_path_of_slot(slot))
		if data.is_empty():
			data = _read(_path_of_slot(slot) + ".old")
		if not data.is_empty():
			found.append({"slot": slot, "time": data.time, "version": data.version, "about": data.about})
	found.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.time > b.time or a.time == b.time and a.slot < b.slot)
	return found


## Removes a slot for good.
static func remove(slot: String) -> void:
	var path := _path_of_slot(slot)
	for end: String in ["", ".old", ".new"]:
		if path and FileAccess.file_exists(path + end):
			DirAccess.remove_absolute(path + end)


## For save_state(), when a node has to remember another one: a text for node_at(). Empty for a node that is gone.
static func path_of(node: Variant) -> String:
	return _view.paths.get(node, "") if is_instance_valid(node) else ""


## For load_state(): the node of path_of(). All nodes are there then, but not all have their own state yet. Can be null.
static func node_at(path: String) -> Node:
	var node: Variant = _view.nodes.get(path)
	return node if is_instance_valid(node) and not (node as Node).is_queued_for_deletion() else null


## All states of a node and everything below it, for a part of a game. put_states() sets them again, on the same scene when
## it is fresh. {"nodes": the state for each path, "made": the file for what isn't in the scene, "gone": what is missing}.
static func states_of(top: Node, start := ".") -> Dictionary:
	var before := _view
	_view = _View.new()
	_begin(top, start)
	var gone: Array[String] = []
	for path in _view.known:
		if not _view.nodes.has(path) and _view.nodes.has(_above(path)):
			gone.append(path)
	var nodes := {}
	for path in _view.nodes:
		if _view.nodes[path].has_method(&"save_state"):
			nodes[path] = _state_of(_view.nodes[path])
	var made := _view.made
	_view = before
	return {"nodes": nodes, "made": made, "gone": gone}


static func put_states(top: Node, states: Dictionary, start := ".") -> void:
	var before := _view
	_view = _View.new()
	_begin(top, start)
	for path: String in states.gone:
		_take_away(path)
	# What _ready() made just now, but was gone when the game was saved.
	for path: String in _view.made.keys():
		var node := node_at(path)
		if node and not states.made.has(path) and (node.has_method(&"save_state") or _nodes_in(node.scene_file_path).values().has(true)):
			_take_away(path)
	var worlds: Dictionary[Node, bool] = {}
	var last: Dictionary[Node, Node] = {} # The one before it, for each parent, so that the order stays the same.
	for path: String in states.made:
		if not _is_below(path, start):
			continue
		var parent := node_at(_above(path))
		var node := node_at(path)
		if not node:
			node = _make(states.made[path]) if parent else null
			if not node:
				push_warning("BcSave: %s can't be made again%s." % [path, "" if parent else ", because what it is in isn't there"])
				continue
			if not path.get_file().contains("@"):
				node.name = path.get_file()
			parent.add_child(node)
			_look(node, path)
			if parent is BcWorld or parent is BcWorld2D:
				worlds[parent] = true
		if node.get_parent() == parent:
			if last.has(parent) and last[parent].get_index() + 1 != node.get_index():
				parent.move_child(node, last[parent].get_index() + int(last[parent].get_index() < node.get_index()))
			last[parent] = node
	for path: String in states.gone: # In what was made just now.
		_take_away(path)
	for path: String in states.nodes:
		var node := node_at(path)
		if node and node.has_method(&"save_state"):
			_give(node, states.nodes[path])
		elif _is_below(path, start):
			push_warning("BcSave: %s isn't there, so what was saved of it is left out." % path)
	for world in worlds:
		world.call(&"sort_children")
	_view = before


# What is there.

static func _begin(top: Node, start: String) -> void:
	_view.known[start] = true
	_add_known(top, start)
	_look(top, start)


## Gives every node its path. Tells whether there is something to save in it.
static func _look(node: Node, path: String) -> bool:
	_view.paths[node] = path
	_view.nodes[path] = node
	var has := node.has_method(&"save_state")
	var is_new := not _view.known.has(path)
	if is_new:
		_view.made[path] = _maker(node) # Now, so that it comes before what is below it.
		has = _add_known(node, path) or has
	var names := {}
	for child: Node in node.call(&"own_children") if node is BcWorld or node is BcWorld2D else node.get_children():
		if not child.is_queued_for_deletion():
			has = _look(child, _join(path, _name_of(child, names))) or has
	if is_new and not has:
		_view.made.erase(path)
	return has


static func _add_known(node: Node, path: String) -> bool:
	var has := false
	var inside := _nodes_in(node.scene_file_path)
	for below: String in inside:
		_view.known[path if below == "." else _join(path, below)] = inside[below]
		has = has or inside[below]
	return has


## The name, or for a node that got a number from Godot: what it is, and the how manyth.
static func _name_of(node: Node, names: Dictionary) -> String:
	var name := String(node.name)
	if name.begins_with("@"):
		var file := _maker(node).get_file()
		name = "@" + (file if file else node.get_class())
	var count: int = names.get(name, 0)
	names[name] = count + 1
	return "%s@%d" % [name, count] if count > 0 or name.begins_with("@") else name


static func _join(path: String, name: String) -> String:
	return name if path == "." else path + "/" + name


static func _above(path: String) -> String:
	return path.get_base_dir() if path.contains("/") else "."


static func _is_below(path: String, first: String) -> bool:
	return not path.begins_with("/") if first == "." else path == first or path.begins_with(first + "/")


## The nodes in a scene file, those in scenes within it too, with whether they have something to save.
static func _nodes_in(file: String) -> Dictionary:
	if file.is_empty() or not ResourceLoader.exists(file):
		return {}
	if not _files.has(file):
		var found := {}
		var scene := load(file) as PackedScene
		if scene:
			_list(scene, ".", found)
		_files[file] = found
	return _files[file]


static func _list(scene: PackedScene, start: String, found: Dictionary) -> void:
	var state := scene.get_state()
	for i in state.get_node_count():
		var path := str(state.get_node_path(i)).trim_prefix("./")
		var whole := start if path == "." else _join(start, path)
		found[whole] = found.get(whole, false)
		var inside := state.get_node_instance(i)
		if inside:
			_list(inside, whole, found)
		for j in state.get_node_property_count(i):
			if state.get_node_property_name(i, j) == &"script":
				var script := state.get_node_property_value(i, j) as Script
				found[whole] = script and script.get_script_method_list().any(func(method: Dictionary) -> bool: return method.name == "save_state")


## The file that makes a node like this one: its scene, or else its script. Empty when there is none.
static func _maker(node: Node) -> String:
	if _is_ours(node.scene_file_path):
		return node.scene_file_path
	var script := node.get_script() as Script
	return script.resource_path if script and _is_ours(script.resource_path) else ""


# Saving.

static func _state_of(node: Node) -> Dictionary:
	var state: Variant = node.call(&"save_state")
	if not state is Dictionary:
		push_error("BcSave: save_state() of %s has to give a Dictionary." % node.name)
		return {}
	if not node.has_method(&"load_state"):
		for key: Variant in state:
			if not str(key).get_slice(":", 0) in node:
				push_error("BcSave: %s gives '%s' in save_state(), but that is no property of it. Write load_state(state) to put it back." % [node.name, key])
	return _only_data(state, "save_state() of %s" % node.name)


## The same without what can't be in a file, and tells about that.
static func _only_data(state: Dictionary, whose: String) -> Dictionary:
	var kept := {}
	for key: Variant in state:
		var wrong := "a key that isn't a text" if not (key is String or key is StringName) else _not_data(state[key], 0)
		if wrong:
			push_error("BcSave: '%s' in %s has %s. Only data can be saved. For another node use BcSave.path_of(node)." % [key, whose, wrong])
		else:
			# A copy, because the game goes on with its own.
			kept[str(key)] = state[key].duplicate(true) if state[key] is Array or state[key] is Dictionary else state[key]
	return kept


static func _not_data(value: Variant, depth: int) -> String:
	if depth > 60:
		return "something in it that is in itself"
	if value is Object or value is Callable or value is Signal or value is RID:
		return "a node or another object in it" if value is Object else "a %s in it" % type_string(typeof(value))
	if value is Array or value is Dictionary:
		for one: Variant in value if value is Array else (value as Dictionary).keys() + (value as Dictionary).values():
			var wrong := _not_data(one, depth + 1)
			if wrong:
				return wrong
	return ""


static func _to_text(state: Dictionary) -> Dictionary:
	var texts := {}
	for key: String in state:
		texts[key] = JSON.from_native(state[key])
	return texts


## First a new file, and only when that is whole does it take the place of the last one. The last good one stays as ".old".
static func _write(path: String, text: String) -> Error:
	DirAccess.make_dir_recursive_absolute(FOLDER)
	var file := FileAccess.open(path + ".new", FileAccess.WRITE)
	if not file:
		push_warning("BcSave: %s can't be written: %s." % [path, error_string(FileAccess.get_open_error())])
		return FileAccess.get_open_error()
	file.store_string(text)
	file.close()
	if FileAccess.get_file_as_string(path + ".new") != text:
		push_warning("BcSave: %s can't be written. Is the disk full?" % path)
		return ERR_FILE_CANT_WRITE
	if not _read(path).is_empty():
		DirAccess.rename_absolute(path, path + ".old")
	return DirAccess.rename_absolute(path + ".new", path)


# Loading.

static func _path_of_slot(slot: String) -> String:
	if slot.is_valid_filename() and not slot.begins_with("."):
		return FOLDER.path_join(slot + ".json")
	push_error("BcSave: '%s' can't be the name of a slot. Use letters and numbers." % slot)
	return ""


## What is in a file, checked as far as BcSave uses it. Empty when it isn't there or isn't right.
static func _read(path: String) -> Dictionary:
	var json := JSON.new()
	if not FileAccess.file_exists(path) or json.parse(FileAccess.get_file_as_string(path)) != OK or not json.data is Dictionary:
		return {}
	var found: Dictionary = json.data
	var data := {}
	for key: String in ["version", "time", "bouldercat_save"]:
		if not (found.get(key) is float or found.get(key) is int):
			return {}
		data[key] = int(found[key])
	for key: String in ["about", "nodes", "made"]:
		if not found.get(key) is Dictionary:
			return {}
	if data.bouldercat_save != 1 or not found.get("scene") is String or not found.get("gone") is Array:
		return {}
	data.scene = found.scene
	data.gone = (found.gone as Array).filter(func(one: Variant) -> bool: return one is String)
	data.about = _from_text(found.about)
	data.made = {}
	for node_path: String in found.made:
		data.made[node_path] = str(found.made[node_path])
	data.nodes = {}
	for node_path: String in found.nodes:
		if not found.nodes[node_path] is Dictionary:
			return {}
		data.nodes[node_path] = _from_text(found.nodes[node_path])
	return data


static func _from_text(texts: Dictionary) -> Dictionary:
	var state := {}
	for key: String in texts:
		state[key] = JSON.to_native(texts[key]) # This makes no objects.
	return state


## A file of this game itself, and not one that was put next to a saved game.
static func _is_ours(path: String) -> bool:
	return path.begins_with("res://") and not path.contains("::") and not path.contains("..") and path.get_extension() in ["tscn", "scn", "gd"]


static func _switch() -> void:
	var tree := Engine.get_main_loop() as SceneTree
	var data := _next
	_next = {}
	if data.is_empty():
		return
	tree.paused = false
	if data.scene == "":
		_put_back(tree.current_scene, data)
		return
	var scene := load(data.scene) as PackedScene
	var top := scene.instantiate() if scene and scene.can_instantiate() else null
	if not top:
		push_error("BcSave: the scene %s can't be loaded." % data.scene)
		return
	# Right after _ready(), before anyone else sees the new scene.
	top.ready.connect(_put_back.bind(top, data), CONNECT_ONE_SHOT)
	tree.change_scene_to_node(top)
	_put_back(null, data) # The new scene can ask the autoloads things in _ready(). It can also change them, so they come again.


static func _put_back(top: Node, data: Dictionary) -> void:
	var tree := Engine.get_main_loop() as SceneTree
	for node in tree.root.get_children():
		if node != top:
			put_states(node, data, "/root/" + node.name)
	if top:
		put_states(top, data)


static func _take_away(path: String) -> void:
	var node := node_at(path)
	if node:
		node.free()
	_view.nodes.erase(path)


## Makes a node from a scene or script of this game that has something to load. The file can be from somebody else.
static func _make(file: String) -> Node:
	if not _is_ours(file) or not ResourceLoader.exists(file):
		return null
	if file.get_extension() == "gd":
		var script := load(file) as GDScript
		if not script or not script.can_instantiate() or not ClassDB.is_parent_class(script.get_instance_base_type(), &"Node"):
			return null
		for method in script.get_script_method_list():
			if method.name == "_init" and (method.args as Array).size() > (method.default_args as Array).size():
				return null
		return _with_state(script.new())
	var scene := load(file) as PackedScene
	return _with_state(scene.instantiate()) if scene and scene.can_instantiate() else null


static func _with_state(node: Node) -> Node:
	var todo: Array[Node] = [node]
	while not todo.is_empty():
		var one: Node = todo.pop_back()
		if one.has_method(&"save_state"):
			return node
		todo.append_array(one.get_children())
	node.free()
	return null


static func _give(node: Node, state: Dictionary) -> void:
	if node.has_method(&"load_state"):
		node.call(&"load_state", state)
		return
	# Only what save_state() gives now, and only when it is the same kind of value. So an old or strange file does no harm.
	var now: Dictionary = node.call(&"save_state")
	for key: Variant in now:
		if not state.has(str(key)):
			continue
		var value: Variant = state[str(key)]
		var both_numbers := (value is float or value is int) and (now[key] is float or now[key] is int)
		if typeof(value) != typeof(now[key]) and not both_numbers and now[key] != null:
			push_warning("BcSave: '%s' of %s was a %s in the file, so it stays as it is." % [key, node.name, type_string(typeof(value))])
			continue
		if now[key] is Array or now[key] is Dictionary: # Keeps the type of what is in it.
			var filled: Variant = now[key].duplicate()
			filled.assign(value)
			if filled.size() != value.size():
				continue
			value = filled
		node.set_indexed(NodePath(str(key)), value)
