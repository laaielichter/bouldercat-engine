extends RefCounted
## Looks at values of a running game from the outside, twice in every frame: after its physics and after everything else.
## For "debug --watch" and "debug --changes". It only reads.
##
## A name is that of a node with a property, as in "until" of play: "Main/Player:velocity:y", or "Player:velocity.y" when
## there is one node called Player, and also "Player:weapon.ammo". Without a property it stands for the node itself: whether
## it is there. Another name is looked for in agent_state().

const MOST_ROWS := 3000
const PARTS := { # Of the values that have parts with a name.
	TYPE_VECTOR2: ["x", "y"], TYPE_VECTOR2I: ["x", "y"], TYPE_VECTOR3: ["x", "y", "z"], TYPE_VECTOR3I: ["x", "y", "z"],
	TYPE_VECTOR4: ["x", "y", "z", "w"], TYPE_VECTOR4I: ["x", "y", "z", "w"], TYPE_QUATERNION: ["x", "y", "z", "w"],
	TYPE_COLOR: ["r", "g", "b", "a", "h", "s", "v"], TYPE_RECT2: ["position", "size", "end"], TYPE_RECT2I: ["position", "size", "end"],
	TYPE_AABB: ["position", "size", "end"], TYPE_TRANSFORM2D: ["x", "y", "origin"], TYPE_TRANSFORM3D: ["basis", "origin"],
	TYPE_BASIS: ["x", "y", "z"], TYPE_PLANE: ["normal", "d"],
}

var harness: SceneTree
var names: PackedStringArray
var every := 1
var everything := false # Also rows in which nothing changed.
var changes := false # Look for changes instead of making a table.
var condition := {} # For changes: only the moment at which this begins to hold, such as {"<": 1}.
var most := 1 # So many changes.
var stop_at := {} # Numbers of looks after which the debugger takes over.

var looks := 0
var moment := "" # What ran before this look: "physics" with the input before it, or "process".
var frame := 0
var test := ""
var begin := 0 # Of this test, in frames of the engine.
var last := [] # For each name what it was: [is it there, value].
var ids := {} # Of each path: the node that was found.
var full := {} # Of each path: where the node is.
var known := {} # The names that were there at least once.
var rows := 0
var told := 0
var low: Variant = null # Of the first name, when it is a number.
var high: Variant = null


func _init(tree: SceneTree, job: Dictionary) -> void:
	harness = tree
	names = PackedStringArray(job.names)
	every = int(job.get("every", 1))
	everything = job.get("all", false)
	changes = job.get("changes", false)
	condition = job.get("condition", {})
	most = int(job.get("most", 1))
	for number: float in job.get("stop_at", []):
		stop_at[int(number)] = true
	tree._send({"event": "following", "id": str(get_instance_id())}) # A number of JSON is too short for it.
	tree.physics_frame.connect(_look.bind("process"))
	tree.process_frame.connect(_look.bind("physics"))


func _look(before: String) -> void:
	looks += 1
	moment = before
	var name: String = harness.test_running
	if name != test: # Each test has a game of its own.
		test = name
		begin = Engine.get_process_frames()
		last = []
		ids = {}
	frame = harness.frame if harness.mode != "test" else Engine.get_process_frames() - begin
	if not changes and (before == "process" or frame % every != 0):
		return
	var now := values()
	if changes:
		_compare(now)
	elif everything or last.is_empty() or not _equal(now, last):
		rows += 1
		if rows <= MOST_ROWS:
			harness._send({"event": "row", "frame": frame, "values": now.map(func(one: Array) -> Variant: return one[1] if one[0] else "-"), "test": test})
		last = now
	if looks in stop_at:
		_hand_over()


## The debugger stops in this function, and goes on from here line by line.
func _hand_over() -> void:
	pass # The line at which it stops.


func _compare(now: Array) -> void:
	var before := last
	last = now
	if now[0][0] and (now[0][1] is float or now[0][1] is int):
		low = now[0][1] if low == null else minf(low, now[0][1])
		high = now[0][1] if high == null else maxf(high, now[0][1])
	if told >= most or before.is_empty() or not before[0][0] or _equal(now, before):
		return
	if condition and (_holds(before[0]) or not _holds(now[0])):
		return
	told += 1
	harness._send({"event": "change", "look": looks, "during": moment, "frame": frame, "from": before[0][1], "to": now[0][1] if now[0][0] else "gone", "test": test, "engine": _movers()})


func _holds(one: Array) -> bool:
	for sign: String in condition:
		if not one[0] or not harness._holds(one[1], sign, condition[sign]):
			return false
	return true


func _equal(now: Array, before: Array) -> bool:
	for i in now.size():
		if now[i][0] != before[i][0] or not harness._same(now[i][1], before[i][1]):
			return false
	return true


## Of every name: [is it there, its value].
func values() -> Array:
	var state: Variant = null
	var result := []
	for name in names:
		var path := name.get_slice(":", 0)
		var node := _node(path)
		if node == null:
			if name == path and not path in ids: # Not a node that has gone, so maybe the game tells it.
				if name in ["done", "sounds"]:
					_first_time(name, "agent_state")
					result.append(harness._look_up(name, {}))
					continue
				if state == null:
					state = harness._state()
				if name in state:
					_first_time(name, "agent_state")
					result.append([true, harness._plain(state[name])])
					continue
			result.append([false, null])
			continue
		if name == path:
			_first_time(name, full[path])
			result.append([true, true])
			continue
		var one := _walk(node, name.trim_prefix(path + ":").replace(".", ":").split(":"))
		if one[0]:
			_first_time(name, full[path] + name.trim_prefix(path))
		result.append(one)
	return result


## From a node to one of its values: [is it there, its value as JSON can hold it].
func _walk(node: Node, parts: PackedStringArray) -> Array:
	var value: Variant = node
	for part in parts:
		if value is Object:
			if not is_instance_valid(value):
				return [false, null]
			if part in value:
				value = value.get(part)
			elif part == "on_floor" and value.has_method("is_on_floor"):
				value = value.is_on_floor()
			else:
				return [false, null]
		elif value is Dictionary:
			var keys: Array = value.keys().filter(func(key: Variant) -> bool: return str(key) == part)
			if keys.is_empty():
				return [false, null]
			value = value[keys[0]]
		elif part in PARTS.get(typeof(value), []):
			value = value[part]
		elif typeof(value) >= TYPE_ARRAY and part.is_valid_int() and int(part) < value.size() and int(part) >= 0:
			value = value[int(part)]
		else:
			return [false, null]
	if value is float and not is_finite(value):
		return [true, str(value)] # "nan" or "inf".
	return [true, null if value is Object and not is_instance_valid(value) else harness._plain(value)]


func _first_time(name: String, whole: String) -> void:
	if name in known:
		return
	known[name] = whole
	var by := ""
	if whole == "agent_state":
		for node: Node in harness._agents("agent_state"):
			if name in node.agent_state():
				by = str(node.get_path()).trim_prefix("/root/")
				break
	harness._send({"event": "known", "name": name, "whole": whole, "by": by})


## At the end: what there was to choose from, for each name that nothing had, and what became of the value.
func close() -> void:
	for name in names:
		if name in known:
			continue
		var node := _node(name.get_slice(":", 0))
		var has := PackedStringArray()
		if node:
			for own: bool in [true, false]: # First the variables of its script.
				for property in node.get_property_list():
					if not property.usage & (PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP) and own == bool(property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE):
						has.append(property.name)
		else:
			for other in harness.root.find_children("*", "", true, false).slice(0, 2000):
				has.append(str(other.get_path()).trim_prefix("/root/"))
			has.append_array(harness._state().keys())
		harness._send({"event": "unknown", "name": name, "node": full[name.get_slice(":", 0)] if node else "", "has": has})
	if changes and not last.is_empty():
		harness._send({"event": "last", "there": last[0][0], "value": last[0][1], "low": low, "high": high, "held": not condition.is_empty() and _holds(last[0])})


## Null when it isn't there. One that will be freed at the end of the frame counts as gone.
func _node(path: String) -> Node:
	if path in ids and is_instance_id_valid(ids[path]):
		var known := instance_from_id(ids[path]) as Node
		return known if known and known.is_inside_tree() and not known.is_queued_for_deletion() else null
	var node := harness.root.get_node_or_null(NodePath(path))
	if node == null and not path.begins_with("/"):
		for other in harness.root.find_children(path.get_file(), "", true, false):
			if ("/" + str(other.get_path())).ends_with("/" + path) and not other.is_queued_for_deletion():
				node = other
				break
	if node:
		ids[path] = node.get_instance_id()
		full[path] = str(node.get_path()).trim_prefix("/root/")
	return node


## For the debugger, which calls this at every line: how many looks there were, and the value.
func now() -> String:
	var one: Array = values()[0]
	return Marshalls.utf8_to_base64(JSON.stringify([looks, one[1] if one[0] else "gone"]))


## What in the engine could change this value without a line of a script.
func _movers() -> PackedStringArray:
	var result := PackedStringArray()
	var path := names[0].get_slice(":", 0)
	var property := names[0].trim_prefix(path).trim_prefix(":").replace(".", ":").get_slice(":", 0)
	var node := _node(path)
	if node == null:
		return result
	for player: AnimationMixer in harness.root.find_children("*", "AnimationMixer", true, false):
		var from := player.get_node_or_null(player.root_node)
		if not player.active or from == null:
			continue
		for name in player.get_animation_list():
			if player is AnimationPlayer and player.current_animation != name and player.assigned_animation != name:
				continue
			var animation := player.get_animation(name)
			for track in animation.get_track_count():
				var where := animation.track_get_path(track)
				if from.get_node_or_null(NodePath(where.get_concatenated_names())) != node:
					continue
				var kind := animation.track_get_type(track)
				if where.get_concatenated_subnames().get_slice(":", 0) == property or kind in [Animation.TYPE_POSITION_3D, Animation.TYPE_ROTATION_3D, Animation.TYPE_SCALE_3D] and property in ["position", "rotation", "scale", "transform", "global_position", "global_transform", "quaternion", "basis"]:
					result.append("the animation '%s' of %s, which has a track for it" % [name, str(player.get_path()).trim_prefix("/root/")])
					break
	if node is RigidBody2D or node is RigidBody3D:
		result.append("the physics, because it is a %s" % node.get_class())
	if node is Control and node.get_parent() is Container and property in ["position", "size", "global_position", "scale", "rotation"]:
		result.append("its parent %s, a %s, which places what is in it" % [node.get_parent().name, node.get_parent().get_class()])
	var tweens := harness.get_processed_tweens().filter(func(tween: Tween) -> bool: return tween.is_running())
	if tweens:
		result.append("a tween (%d running)" % tweens.size())
	return result
