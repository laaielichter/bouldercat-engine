extends SceneTree
## Runs a project for the bouldercat command line: check, run, test, shot, bench and play.
##
## Started with "--script <this file>", so nothing has to be added to the project. Autoloads of the project are there as
## usual. The job arrives as JSON in the environment variable BOULDERCAT_JOB. Results go to stderr as one line of JSON
## behind the marker below. This script never evaluates text from the project or from an agent as code.

const MARK := "@@BC "
const MOST_VALUES := 24 # Variables that are told with an error.
const SKIP_FOLDERS := [".godot", ".git", ".bouldercat"]

var job: Dictionary
var mode := ""
var frame := 0 # Since the scene is there.
var ready_to_go := false
var failed := false
var answered := false

# bench
var last_usec := 0
var work_began := 0
var frame_times := PackedFloat32Array()
var cpu_times := PackedFloat32Array()
var gpu_times := PackedFloat32Array()
var process_began := 0
var parts := {"physics": 0.0, "process": 0.0, "drawing": 0.0} # Milliseconds of the processor, of all frames together.
var peaks := {}
var counted := {} # Of what can make a frame slow, how much there was in the frame before.
var came := {"shaders": [], "nodes": [], "resources": []} # And how much came in each frame.

# run
var growth: RefCounted # runtime/growth.gd
var follower: RefCounted # runtime/follow.gd or runtime/why.gd
var test_running := "" # The name of the test.

# agent_rules()
var rules_broken := {}

# play
var frames_left := 0
var held := {}
var pending_image := ""
var mouse_position := Vector2.ZERO
var mouse_held := "" # left, right, middle or nothing
var fingers := {} # Where each finger is on the screen.
var slides := {} # Where each finger goes: {"from", "to"}.
var slide_frames := Vector2i.ZERO # How many frames of them are gone, and how many there are.
var sending := false
var told_twice := {} # Names in agent_state() that were reported already.
var eyes: RefCounted # runtime/eyes.gd, once it is needed.
var strip: Array[Image] = []
var strip_frames := []
var _undrawn := 0
var script_errors := _ScriptErrors.new()
var tester: _Tester # While a test runs. What goes wrong with its input is its failure.
var players := {} # Every node that can play sound, with the last sound it began.
var sounds := [] # That began since the step did.
var spoken := {} # What is said in each file of BcTalk and BcQuests, for check.
var ears: RefCounted # runtime/ears.gd, when somebody wants to know how the game sounds.
var net: RefCounted # runtime/net.gd, when several games play together.
var hands: RefCounted # runtime/hands.gd, once the game plays itself.
var first_speed := 1.0 # Engine.time_scale when the game had begun.
var measured := {} # The least and the most of what "measure" names, since the step began.

## On a virtual screen the pointer moves along, for games that ask where it is. The events that gives would be double.
class _OnlyOurMouse:
	extends Node
	var harness: SceneTree

	func _input(event: InputEvent) -> void:
		if event is InputEventMouseMotion and not harness.sending:
			get_viewport().set_input_as_handled()


func _init() -> void:
	if '"sound":' in OS.get_environment("BOULDERCAT_JOB"): # Only for the sound: the smallest pictures there can be.
		ProjectSettings.set_setting("display/window/size/window_width_override", 16)
		ProjectSettings.set_setting("display/window/size/window_height_override", 16)
	# For test --coverage. The autoloads of the game are made before _initialize().
	var lines: Variant = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("BOULDERCAT_COVERAGE"))) if OS.has_environment("BOULDERCAT_COVERAGE") else null
	if lines is Dictionary:
		printerr("BOULDERCAT_COVERAGE %d" % get_instance_id())
		for file: String in lines:
			for line: float in lines[file]:
				EngineDebugger.insert_breakpoint(int(line), file)


## The debugger asks this for a script with a space in its path.
func forget_line(file: String, line: int) -> String:
	EngineDebugger.remove_breakpoint(line, file)
	return "Removed breakpoint at %s:%d" % [file, line] # As its command delete says it.


func _initialize() -> void:
	var parsed: Variant = JSON.parse_string(OS.get_environment("BOULDERCAT_JOB"))
	if not parsed is Dictionary:
		_send({"event": "fatal", "message": "BOULDERCAT_JOB is missing or is not a JSON object"})
		answered = true
		quit(3)
		return
	job = parsed
	mode = str(job.get("mode", ""))
	seed(int(job.get("seed", 1)))
	if mode not in ["check", "facts", "bench"]:
		script_errors.harness = self
		OS.add_logger(script_errors)
	if job.get("sound"):
		ears = _part("ears")
	if job.get("touch", false):
		Input.emulate_touch_from_mouse = true # Now DisplayServer.is_touchscreen_available() says yes.
	if job.get("net", false):
		net = _part("net")
		multiplayer_poll = false # Nothing may leave before our own connection is there.
	_start.call_deferred()


func _start() -> void:
	if mode == "check":
		_check()
		return
	if mode == "facts": # For changing a scene.
		var path := str(job.get("load", ""))
		if path and ResourceLoader.load(path, "PackedScene") == null:
			_send({"event": "problem", "code": "not_loaded", "message": "The engine can't load the scene with these changes (%s)." % path})
		_finish({} if path else {"facts": _facts()})
		return
	if mode in ["play", "test"] or job.get("steps") or ears:
		node_added.connect(_meet)
		_meet_all(root)
	if debug_collisions_hint and mode in ["play", "shot"]:
		node_added.connect(_color_shape)
	await process_frame
	if DisplayServer.get_name() == "headless":
		# Without a window the size would be 64 x 64, and everything that is placed by the size of the screen ends up wrong.
		var size: Array = job.get("size", [1152, 648])
		root.size = Vector2i(int(size[0]), int(size[1]))
	for what: String in ["follow", "why"]:
		if job.has(what):
			follower = load((get_script() as Script).resource_path.get_base_dir() + "/%s.gd" % what).new(self, job[what])
	if mode == "test":
		await _test()
		return
	if ears:
		ears.first = Engine.get_process_frames()
	if not _open_scene():
		return
	await process_frame
	if mode == "bench":
		# Nothing may hold the frame rate back: not the limit of the project, and not the saving mode without a window.
		Engine.max_fps = 0
		_no_limit_of_dlss()
		OS.low_processor_usage_mode = false
		OS.low_processor_usage_mode_sleep_usec = 1
		RenderingServer.viewport_set_measure_render_time(root.get_viewport_rid(), true)
		physics_frame.connect(_bench_begins)
		process_frame.connect(_bench_processes)
		RenderingServer.frame_pre_draw.connect(_bench_draws)
	if mode == "graphics" and Engine.has_singleton("BouldercatDLSS"):
		_no_limit_of_dlss()
	if mode == "play" and job.get("virtual_screen", false):
		var filter := _OnlyOurMouse.new()
		filter.harness = self
		root.add_child(filter)
	last_usec = Time.get_ticks_usec()
	ready_to_go = true
	if mode == "shot":
		await _shot()


func _process(_delta: float) -> bool:
	if not players.is_empty():
		_listen()
	if not slides.is_empty():
		_slide()
	if ready_to_go or mode == "test":
		_check_rules()
	if not ready_to_go:
		return false
	frame += 1
	if job.get("unseen", false):
		_draw_nothing(true)
	# Godot draws nothing in a window that is minimized, and on a Mac nothing behind another window either. After the nodes had their turn.
	if RenderingServer.render_loop_enabled and mode != "bench" and DisplayServer.get_name() != "headless" and not DisplayServer.window_can_draw():
		RenderingServer.force_draw.call_deferred(false, 1.0 / 60.0)
	match mode:
		"run":
			_run_frame(int(job.get("frames", 60)))
		"bench":
			_bench_frame()
		"graphics":
			if frame >= int(job.get("frames", 120)):
				_finish(_graphics())
		"play":
			_play_frame()
			if job.get("virtual_screen", false):
				_draw_nothing(true)
	return false


func _run_frame(frames: int) -> void:
	if growth == null:
		growth = load((get_script() as Script).resource_path.get_base_dir() + "/growth.gd").new(frames)
	if frames >= growth.SHORTEST:
		growth.count(self, frame)
	if frame >= frames:
		for problem: Dictionary in growth.problems(frames):
			_send(problem)
		_finish({"frames": frame, "nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT)})


# What the game says must hold in every frame. Each rule is reported once, with what the game knew at that moment.
func _check_rules() -> void:
	if mode == "bench":
		return
	for node in get_nodes_in_group("agent"):
		if not node.has_method("agent_rules") or not node.is_node_ready():
			continue
		var rules: Variant = node.agent_rules()
		if not rules is Dictionary:
			continue
		for rule: Variant in rules:
			var key := "%d %s" % [node.get_instance_id(), rule]
			if rules[rule] or key in rules_broken:
				continue
			rules_broken[key] = true
			var state: Variant = node.agent_state() if node.has_method("agent_state") else {}
			_send({
				"event": "problem", "code": "rule_broken", "message": "Broken rule: %s." % str(rule).trim_suffix("."), "file": (node.get_script() as Script).resource_path,
				"hint": "At frame %d of %s, with %s." % [frame if frame else Engine.get_process_frames(), node.name, JSON.stringify(_plain(state)).left(600)],
			})


# The engine is about to stop. Without a result it was the game that asked for it.
func _finalize() -> void:
	if script_errors.harness:
		OS.remove_logger(script_errors)
	if ears:
		ears.write()
	if not answered:
		_send({"event": "quit", "mode": mode, "frames": frame})


func _send(message: Dictionary) -> void:
	printerr(MARK + JSON.stringify(_plain(message)))


func _finish(data: Dictionary, code := 0) -> void:
	if follower:
		follower.close()
	ready_to_go = false
	answered = true
	data["event"] = "result"
	_send(data)
	quit(code)


func _fail(code: String, message: String, hint := "") -> void:
	failed = true
	_send({"event": "problem", "code": code, "message": message, "hint": hint})
	_finish({}, 1)


func _open_scene() -> bool:
	var path := str(job.get("scene", ""))
	if path.is_empty():
		path = str(ProjectSettings.get_setting("application/run/main_scene", ""))
	if path.is_empty():
		_fail("no_main_scene", "The project has no main scene.", "Set application/run/main_scene in project.godot, or pass --scene res://name.tscn.")
		return false
	if not ResourceLoader.exists(path):
		_fail("scene_not_found", "The scene %s does not exist." % path)
		return false
	if change_scene_to_file(path) != OK:
		_fail("scene_not_loaded", "The scene %s could not be loaded." % path, "Run 'bouldercat check' for the errors in it.")
		return false
	return true


# Values as JSON can hold them.
func _plain(value: Variant) -> Variant:
	match typeof(value):
		TYPE_NIL, TYPE_BOOL, TYPE_INT, TYPE_STRING:
			return value
		TYPE_FLOAT:
			return snappedf(value, 0.0001) if is_finite(value) else null
		TYPE_STRING_NAME, TYPE_NODE_PATH:
			return str(value)
		TYPE_VECTOR2, TYPE_VECTOR2I:
			return [_plain(value.x), _plain(value.y)]
		TYPE_VECTOR3, TYPE_VECTOR3I:
			return [_plain(value.x), _plain(value.y), _plain(value.z)]
		TYPE_VECTOR4, TYPE_QUATERNION:
			return [_plain(value.x), _plain(value.y), _plain(value.z), _plain(value.w)]
		TYPE_COLOR:
			return value.to_html()
		TYPE_DICTIONARY:
			var result := {}
			for key: Variant in value:
				result[str(key)] = _plain(value[key])
			return result
		TYPE_ARRAY, TYPE_PACKED_BYTE_ARRAY, TYPE_PACKED_INT32_ARRAY, TYPE_PACKED_INT64_ARRAY, TYPE_PACKED_FLOAT32_ARRAY, TYPE_PACKED_FLOAT64_ARRAY, TYPE_PACKED_STRING_ARRAY, TYPE_PACKED_VECTOR2_ARRAY, TYPE_PACKED_VECTOR3_ARRAY:
			var result := []
			for item: Variant in value:
				result.append(_plain(item))
			return result
	return str(value)


func _files(folder: String, endings: PackedStringArray, result: PackedStringArray) -> void:
	for name in DirAccess.get_directories_at(folder):
		if name not in SKIP_FOLDERS and not FileAccess.file_exists(folder.path_join(name).path_join(".gdignore")):
			_files(folder.path_join(name), endings, result)
	for name in DirAccess.get_files_at(folder):
		if name.get_extension() in endings:
			result.append(folder.path_join(name))


#region check

func _check() -> void:
	var files := PackedStringArray()
	# An error is reported once, for the file that is loaded first. So whatever is used by others goes before them.
	for ending: String in job.get("only", ["gdshader", "gd", "tres", "res", "tscn", "scn"]):
		_files("res://", [ending], files)
	var counts := {}
	for path in files:
		# Errors in the file go to the log, where the command line picks them up with file and line.
		_send({"event": "file", "path": path})
		var resource := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REUSE)
		if resource is Shader:
			resource.get_rid() # Only now it is compiled.
		if resource == null:
			_send({"event": "problem", "code": "not_loaded", "message": "%s could not be loaded." % path, "file": path})
		counts[path.get_extension()] = int(counts.get(path.get_extension(), 0)) + 1
	var in_csharp := PackedStringArray() # The compiler has looked at these.
	_files("res://", ["cs"], in_csharp)
	if in_csharp:
		counts["cs"] = in_csharp.size()
	if "only" in job: # For tools/bouldercat/rename.py.
		return _finish({"files": counts})
	_check_texts(counts)
	var main_scene := str(ProjectSettings.get_setting("application/run/main_scene", ""))
	if main_scene.is_empty():
		_send({"event": "problem", "severity": "warning", "code": "no_main_scene", "message": "The project has no main scene.", "file": "res://project.godot", "hint": "Set application/run/main_scene in project.godot."})
	elif not ResourceLoader.exists(main_scene):
		_send({"event": "problem", "code": "scene_not_found", "message": "The main scene %s does not exist." % main_scene, "file": "res://project.godot"})
	_finish({"files": counts, "facts": _facts()})


# The files of BcTalk and BcQuests. Names that a file uses have to be known somewhere, or they are typing errors.
func _check_texts(counts: Dictionary) -> void:
	var files := PackedStringArray()
	_files("res://", ["talk"], files)
	var quests := PackedStringArray()
	_files("res://", ["quests"], quests)
	var script := _reader_of("talk", files)
	var quest_script := _reader_of("quests", quests)
	if script == null and quest_script == null:
		return
	var others := PackedStringArray()
	_files("res://", ["gd", "tscn", "tres"], others)
	var words := {}
	var word := RegEx.create_from_string("[A-Za-z_][A-Za-z0-9_]*")
	for path in others:
		if not path.begins_with("res://addons/bouldercat/"):
			for found in word.search_all(FileAccess.get_file_as_string(path)):
				words[found.get_string()] = true
	if script == null:
		files.clear()
	elif files:
		counts["talk"] = files.size()
	if quest_script == null:
		quests.clear()
	else:
		counts["quests"] = quests.size()
	for path in files:
		words.merge(script.names_in(path).set)
		spoken[path] = script.texts_in(path)
	for path in quests:
		words.merge(quest_script.names_in(path).set)
		spoken[path] = quest_script.texts_in(path)
		for id: String in quest_script.names_in(path).quests:
			words["quest_" + id] = true
	_check_quests(quest_script, quests, files, words)
	for path in files:
		for problem: Dictionary in script.problems_in(path):
			_send(problem.merged({"event": "problem", "file": path}))
		var names: Dictionary = script.names_in(path)
		for name: String in names.used:
			if not words.has(name):
				_send({"event": "problem", "severity": "warning", "code": "talk_unknown_value", "message": "'%s' is never set, not in a conversation and not in a script." % name, "file": path, "line": names.used[name], "hint": "A typing error? Otherwise set it in BcTalk.values or as a variable of the script of BcTalk.game."})
		var is_first := true
		for place: String in names.places:
			if not is_first and not names.reached.has(place) and not words.has(place):
				_send({"event": "problem", "severity": "warning", "code": "talk_unreachable", "message": "Nothing goes to the place '%s'." % place, "file": path, "line": names.places[place], "hint": "Go there with '-> %s', or begin there with start(file, \"%s\")." % [place, place]})
			is_first = false


func _reader_of(name: String, files: PackedStringArray) -> GDScript:
	var path := "res://addons/bouldercat/%s.gd" % name
	var script := load(path) as GDScript if files and ResourceLoader.exists(path) else null
	return script if script and script.can_instantiate() else null


func _check_quests(script: GDScript, files: PackedStringArray, talks: PackedStringArray, words: Dictionary) -> void:
	# What a conversation or another quest tells with "event talk "anna"" counts too, and so do the things in it.
	var told := {}
	var word := RegEx.create_from_string("[A-Za-z_][A-Za-z0-9_]*")
	for path in talks + files:
		for line in FileAccess.get_file_as_string(path).split("\n"):
			if line.strip_edges().begins_with("event ") or line.strip_edges().begins_with("give "):
				for found in word.search_all(line):
					told[found.get_string()] = true
	told.merge(words)
	for path in files:
		for problem: Dictionary in script.problems_in(path):
			_send(problem.merged({"event": "problem", "file": path}))
		var names: Dictionary = script.names_in(path)
		for name: String in names.used:
			if not words.has(name):
				_send({"event": "problem", "severity": "warning", "code": "quest_unknown_value", "message": "'%s' is never set, not in a quest, a conversation or a script." % name, "file": path, "line": names.used[name], "hint": "A typing error? Otherwise make it a variable of the script of BcQuests.game."})
		for name: String in names.told:
			if not told.has(name):
				_send({"event": "problem", "severity": "warning", "code": "quest_never", "message": "Nothing ever tells '%s', so this goal can't be reached." % name, "file": path, "line": names.told[name], "hint": "Call tell(\"%s\") of BcQuests where it happens." % name})
		for name: String in names.things:
			if not told.has(name):
				_send({"event": "problem", "severity": "warning", "code": "quest_never", "message": "There is no '%s' in any script, scene or conversation, so this goal can't be reached." % name, "file": path, "line": names.things[name], "hint": "A typing error?"})
		for name: String in names.waiting:
			if not told.has(name):
				_send({"event": "problem", "severity": "warning", "code": "quest_never", "message": "Nothing begins the quest '%s'." % name, "file": path, "line": names.waiting[name], "hint": "Write 'when' with a condition below it, call begin(\"%s\"), or write event begin_quest \"%s\" in a conversation." % [name, name]})


# What tools/bouldercat/scenes.py needs to find mistakes in the text of scenes: the classes they use, and every script.
func _facts() -> Dictionary:
	var classes := {}
	var names := []
	var types: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(str(job.types)))
	var scripts := {}
	var virtuals := {} # Of each class that a script extends: what the engine calls by itself.
	var files := PackedStringArray()
	_files("res://", ["gd", "cs"] if ClassDB.class_exists("CSharpScript") else ["gd"], files)
	for path in files:
		var script := load(path) as Script
		if script == null or not script.get_instance_base_type(): # In C# a file can hold something that is no node or resource.
			continue
		if not script.can_instantiate() and not script.is_abstract():
			continue
		var methods := _names(script.get_script_method_list())
		scripts[path] = {
			"name": script.get_global_name(), "base": script.get_instance_base_type(), "properties": _property_types(script.get_script_property_list()), "parent": script.get_base_script().resource_path if script.get_base_script() else "",
			"signals": _names(script.get_script_signal_list()), "methods": methods, "own_set": methods.has("_set") or methods.has("_get_property_list"),
		}
		var base := script.get_instance_base_type()
		if base not in virtuals:
			virtuals[base] = ClassDB.class_get_method_list(base).filter(func(method: Dictionary) -> bool: return method.flags & METHOD_FLAG_VIRTUAL).map(func(method: Dictionary) -> String: return method.name)
		if mode == "facts" and script.get_instance_base_type() not in types:
			types[str(script.get_instance_base_type())] = [] # A script can be named instead of a class.
	for type: String in types:
		if not ClassDB.class_exists(type) or not ClassDB.can_instantiate(type):
			names = Array(ClassDB.get_class_list()) # To say what was meant.
			continue
		var parents := []
		var parent := type
		while parent:
			parents.append(parent)
			parent = ClassDB.get_parent_class(parent)
		# Of a real object, because some properties are not in the list of the class, such as those of a theme.
		var object: Object = ClassDB.instantiate(type)
		var properties := _property_types(object.get_property_list())
		for name: String in types[type]:
			if name not in properties and name in object: # Some are only listed when they are of use.
				properties[name] = TYPE_NIL
		classes[type] = {"parents": parents, "properties": properties, "signals": _names(object.get_signal_list()), "methods": _names(object.get_method_list())}
		if not object is RefCounted:
			object.free()
	return {"classes": classes, "scripts": scripts, "names": names, "files": files, "actions": InputMap.get_actions(), "virtuals": virtuals, "spoken": spoken}


func _names(list: Array[Dictionary]) -> Dictionary:
	var result := {}
	for item in list:
		result[item.name] = 0
	return result


# The Variant.Type of each property. For a resource also its classes, when all of them are of the engine.
func _property_types(list: Array[Dictionary]) -> Dictionary:
	var result := {}
	for item in list:
		if item.usage & (PROPERTY_USAGE_CATEGORY | PROPERTY_USAGE_GROUP | PROPERTY_USAGE_SUBGROUP):
			continue
		result[item.name] = item.type
		if item.type == TYPE_OBJECT and item.hint == PROPERTY_HINT_RESOURCE_TYPE:
			var wanted := Array(str(item.hint_string).split(",", false)).filter(func(name: String) -> bool: return not name.begins_with("-"))
			if not wanted.is_empty() and wanted.all(func(name: String) -> bool: return ClassDB.class_exists(name)):
				result[item.name] = [item.type, wanted]
	return result

#endregion
#region test

## What a test function gets as its argument.
class _Tester:
	extends RefCounted
	var tree: SceneTree
	var failures := []
	var checks := 0
	var opened: Array[Node] = []

	func ok(condition: bool, message := "expected true") -> bool:
		checks += 1
		if not condition:
			fail(message)
		return condition

	func eq(actual: Variant, expected: Variant, message := "") -> bool:
		checks += 1
		if actual is StringName and expected is String or actual is String and expected is StringName:
			actual = str(actual) # The names of nodes and actions, compared with a text.
			expected = str(expected)
		if actual == null and expected == null: # A property without an object has another type than null.
			return true
		if typeof(actual) == typeof(expected) or (actual is float or actual is int) and (expected is float or expected is int):
			if actual == expected:
				return true
		var close := _apart(actual, expected)
		fail("%sexpected %s, got %s%s" % [message + ": " if message else "", var_to_str(expected), var_to_str(actual), ". That is nearly the same: use t.near()" if close < 0.001 else ""])
		return false

	## For numbers, vectors, colors and lists of numbers. The margin holds for each number in them.
	func near(actual: Variant, expected: Variant, margin := 0.001, message := "") -> bool:
		checks += 1
		var apart := _apart(actual, expected)
		if apart <= margin:
			return true
		var before := message + ": " if message else ""
		if apart == INF:
			fail("%sexpected about %s, got %s, and those can't be compared" % [before, var_to_str(expected), var_to_str(actual)])
		else:
			fail("%sexpected %s (margin %s), got %s: %s apart" % [before, var_to_str(expected), String.num(margin), var_to_str(actual), String.num(apart, 6)])
		return false

	# The largest difference between two numbers in the same place. INF when these are different kinds of things.
	func _apart(a: Variant, b: Variant) -> float:
		var kinds: Array[String] = []
		for value: Variant in [a, b]:
			var kind := type_string(typeof(value)).trim_suffix("i")
			kinds.append("float" if kind == "int" else "Array" if kind.ends_with("Array") else kind)
		var left := _numbers(a)
		var right := _numbers(b)
		if kinds[0] != kinds[1] or left.is_empty() or left.size() != right.size():
			return INF
		var result := 0.0
		for i in left.size():
			var difference := absf(left[i] - right[i])
			if is_nan(difference):
				return INF
			result = maxf(result, difference)
		return result

	func _numbers(value: Variant) -> PackedFloat64Array:
		match typeof(value):
			TYPE_INT, TYPE_FLOAT:
				return [value]
			TYPE_VECTOR2, TYPE_VECTOR2I:
				return [value.x, value.y]
			TYPE_VECTOR3, TYPE_VECTOR3I:
				return [value.x, value.y, value.z]
			TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_QUATERNION:
				return [value.x, value.y, value.z, value.w]
			TYPE_COLOR:
				return [value.r, value.g, value.b, value.a]
			TYPE_RECT2, TYPE_RECT2I, TYPE_AABB:
				return _numbers(value.position) + _numbers(value.size)
			TYPE_BASIS, TYPE_TRANSFORM2D:
				return _numbers(value.x) + _numbers(value.y) + (_numbers(value.z) if value is Basis else _numbers(value.origin))
			TYPE_TRANSFORM3D:
				return _numbers(value.basis) + _numbers(value.origin)
		var result := PackedFloat64Array()
		if value is Array or type_string(typeof(value)).ends_with("Array"):
			for item: Variant in value:
				var numbers := _numbers(item)
				if numbers.is_empty():
					return []
				result.append_array(numbers)
		return result

	func fail(message: String) -> void:
		var where := _where()
		failures.append({"message": message, "file": where.get("source", ""), "line": where.get("line", 0), "values": tree.moment().get("values", {})})

	# The line of the test. After an await it can't be known any more, so whoever waits asks before.
	func _where() -> Dictionary:
		for level: Dictionary in get_stack():
			if not str(level.source).ends_with("harness.gd"):
				return level
		return waiting_at

	var waiting_at := {}

	## Opens a scene for this test. It is removed again when the test is done.
	func scene(path: String) -> Node:
		var packed := load(path) as PackedScene if ResourceLoader.exists(path) else null
		if packed == null:
			checks += 1
			fail("the scene %s could not be loaded" % path)
			return null
		var node: Node = packed.instantiate()
		opened.append(node)
		tree.root.add_child(node)
		tree.current_scene = node # As in a real game, so that it can load another one.
		await tree.process_frame
		return node

	## Fails for each text or button that is outside the screen, cut off, covered, or over another one.
	func layout() -> void:
		waiting_at = _where()
		await tree.process_frame
		await tree.process_frame
		checks += 1
		for problem: Dictionary in tree.layout_problems():
			fail(problem.message)

	## Lets the game run for a number of physics frames, optionally while input actions are held.
	func frames(count: int, actions: Variant = []) -> void:
		waiting_at = _where()
		tree.begin_step({"actions": actions})
		for i in count:
			await tree.physics_frame
		await tree.process_frame # The signal comes before the last frame, and that has to see the actions too.
		tree.begin_step({})

	## Lets the game run until something is true: what a function returns, or conditions as in a step of play. At least one frame.
	func until(condition: Variant, most := 600, actions: Variant = []) -> bool:
		waiting_at = _where()
		checks += 1
		tree.begin_step({"actions": actions})
		var why := await _wait(condition, most)
		tree.begin_step({})
		if why:
			fail("not reached in %d frames: %s" % [most, why])
		return why.is_empty()

	## A step of play: the same fields, and what is held stays held when the next step names it too.
	func step(command: Dictionary) -> void:
		waiting_at = _where()
		for problem: String in tree.unknown_in_step(command):
			fail(problem)
			return
		tree.begin_step(command)
		var count: int = tree.frames_of(command)
		if command.has("until"):
			checks += 1
			var why := await _wait(command.until, count, command)
			if why:
				fail("not reached in %d frames: %s" % [count, why])
		else:
			for i in count:
				await tree.physics_frame
				if command.has("bot") and i < count - 1:
					await tree.process_frame
					tree.go_on(command)
			await tree.process_frame
		if command.has("expect"):
			checks += command.expect.size()
			for problem: String in tree.unmet(command.expect):
				fail(problem)

	# Why it didn't happen. Nothing when it did.
	func _wait(condition: Variant, most: int, command := {}) -> String:
		var why := ""
		for i in most:
			if i > 0:
				tree.go_on(command)
			await tree.physics_frame
			await tree.process_frame
			if condition is Callable:
				var answer: Variant = condition.call()
				if not answer is bool:
					return "the function gives %s, not true or false" % var_to_str(answer)
				why = "" if answer else "the function still gives false"
			else:
				why = "; ".join(tree.unmet(condition))
			if why.is_empty():
				break
		return why


## Counts the errors of scripts, because each ends a function halfway. And tells what the variables held at that moment.
class _ScriptErrors:
	extends Logger
	var harness: SceneTree
	var count := 0
	var told := {} # Places in scripts. An error often comes back in every frame.
	var one_at_a_time := Mutex.new()

	func _log_error(_function: String, file: String, line: int, _code: String, _rationale: String, _editor_notify: bool, error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != Logger.ERROR_TYPE_SCRIPT:
			return
		one_at_a_time.lock()
		count += 1
		var place := "%s:%d" % [file, line]
		if place not in told:
			told[place] = true
			var moment: Dictionary = harness.moment()
			if not moment.is_empty():
				harness._send({"event": "values", "file": file, "line": line, "moment": moment})
		one_at_a_time.unlock()


## Where the script of the game is now: what its variables hold, and who called it. Only the variables that this function uses.
func moment() -> Dictionary:
	var calls := PackedStringArray()
	var values := {}
	for trace in Engine.capture_script_backtraces(true):
		for i in trace.get_frame_count():
			var file := trace.get_frame_file(i)
			if file == (get_script() as Script).resource_path:
				if calls.is_empty():
					continue
				break
			if calls.is_empty():
				for k in trace.get_local_variable_count(i):
					var name := trace.get_local_variable_name(i, k)
					if not name.begins_with("@") and not is_same(trace.get_local_variable_value(i, k), tester):
						values[name] = _shown(trace.get_local_variable_value(i, k))
				var used := _words_of_function(file, trace.get_frame_line(i))
				for k in trace.get_member_variable_count(i):
					var name := trace.get_member_variable_name(i, k)
					if name in used:
						values["self." + name if name in values else name] = _shown(trace.get_member_variable_value(i, k))
			calls.append("%s (%s:%d)" % [trace.get_frame_function(i), file, trace.get_frame_line(i)])
	if calls.is_empty():
		return {}
	for name: String in values.keys().slice(MOST_VALUES):
		values.erase(name)
	return {"values": values, "called_from": calls.slice(1, 7)}


func _words_of_function(path: String, line: int) -> Dictionary:
	var lines := FileAccess.get_file_as_string(path).split("\n")
	var words := {}
	if line < 1 or line > lines.size():
		return words
	var first := line - 1
	while first > 0 and not lines[first].strip_edges().trim_prefix("static ").begins_with("func "):
		first -= 1
	var depth := lines[first].length() - lines[first].strip_edges(true, false).length()
	var word := RegEx.create_from_string("[^\\W\\d]\\w*")
	for i in range(first, lines.size()):
		var text := lines[i].strip_edges(true, false)
		if i > first and text and not text.begins_with("#") and lines[i].length() - text.length() <= depth:
			break
		for found in word.search_all(text):
			words[found.get_string()] = true
	return words


# A value in a few words. Never calls a script of the game.
func _shown(value: Variant, inside := false) -> Variant:
	match typeof(value):
		TYPE_OBJECT:
			if not is_instance_valid(value):
				return null if str(value) == "<null>" else "freed"
			if value is Node:
				return "%s (%s)" % [value.get_path(), value.get_class()] if value.is_inside_tree() else "%s (%s), not in the tree" % [value.name, value.get_class()]
			if value is Resource and value.resource_path:
				return "%s (%s)" % [value.resource_path, value.get_class()]
			var script := value.get_script() as Script
			return "%s (%s)" % [script.get_global_name(), value.get_class()] if script and script.get_global_name() else value.get_class()
		TYPE_FLOAT:
			return snappedf(value, 0.0001) if is_finite(value) else str(value) # "nan" and "inf" say what is wrong.
		TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH:
			return str(value) if str(value).length() <= 100 else "%s... (%d letters)" % [str(value).left(100), str(value).length()]
		TYPE_DICTIONARY:
			if inside:
				return "%d entries" % value.size()
			var some := {}
			for key: Variant in value.keys().slice(0, 8):
				some[str(_shown(key, true))] = _shown(value[key], true)
			if value.size() > 8:
				some["..."] = "%d more" % (value.size() - 8)
			return some
		TYPE_BOOL, TYPE_NIL, TYPE_INT, TYPE_VECTOR2, TYPE_VECTOR2I, TYPE_VECTOR3, TYPE_VECTOR3I, TYPE_VECTOR4, TYPE_VECTOR4I, TYPE_QUATERNION, TYPE_COLOR:
			return _plain(value)
	if typeof(value) >= TYPE_ARRAY:
		if inside:
			return "%d items" % value.size()
		var some := []
		for i in mini(value.size(), 8):
			some.append(_shown(value[i], true))
		if value.size() > 8:
			some.append("... %d more" % (value.size() - 8))
		return some
	return str(value).left(100)


func _test() -> void:
	var files := PackedStringArray()
	_files("res://", ["gd"], files)
	var filter := str(job.get("filter", ""))
	var passed := 0
	var tests := []
	var normal_speed := Engine.time_scale
	for path in files:
		if not path.get_file().begins_with("test_"):
			continue
		var script := load(path) as GDScript
		if script == null or not script.can_instantiate():
			_send({"event": "problem", "code": "test_not_loaded", "message": "%s could not be loaded." % path, "file": path})
			continue
		var takes := {} # How many arguments each function has.
		for method in script.get_script_method_list():
			takes[str(method.name)] = (method.args as Array).size()
		for name: String in takes:
			if not name.begins_with("test_") or (filter and not (path + ":" + name).contains(filter)):
				continue
			tester = _Tester.new()
			tester.tree = self
			seed(int(job.get("seed", 1))) # So that a test does the same when it runs alone.
			var object: Object = script.new()
			if object is Node:
				root.add_child(object)
			_send({"event": "test", "file": path, "name": name})
			test_running = name
			var skipped := false
			var before := script_errors.count
			script_errors.told.clear()
			for step: String in ["before_each", name, "after_each"]:
				if step in takes and not (skipped and step == name):
					await object.callv(step, [tester] if takes[step] > 0 else [])
				if step == "before_each":
					skipped = script_errors.count > before or not tester.failures.is_empty()
			begin_step({})
			mouse_position = Vector2.ZERO
			for node in tester.opened:
				if is_instance_valid(node):
					node.queue_free()
			if object is Node:
				object.queue_free()
			elif not object is RefCounted:
				object.free()
			# What a test leaves behind must not change the next one.
			if current_scene:
				unload_current_scene()
			paused = false
			Engine.time_scale = normal_speed
			await process_frame
			for failure: Dictionary in tester.failures:
				_send({"event": "problem", "code": "test_failed", "message": "%s: %s" % [name, failure.message], "file": failure.file if failure.file else path, "line": failure.line, "moment": {"values": failure.values}})
			if skipped:
				_send({"event": "problem", "code": "test_skipped", "message": "%s wasn't run, because before_each went wrong." % name, "file": path})
			elif tester.checks == 0 and tester.failures.is_empty():
				_send({"event": "problem", "severity": "warning", "code": "test_checks_nothing", "message": "%s checks nothing." % name, "file": path, "hint": "Give the function an argument and use it: func %s(t): t.eq(1 + 1, 2)" % name})
			var good := tester.failures.is_empty() and not skipped
			passed += int(good)
			tests.append({"file": path, "name": name, "ok": good, "checks": tester.checks})
			_send({"event": "tested", "test": tests.back()})
			tester = null
			test_running = ""
	_finish({"tests": tests, "passed": passed, "failed": tests.size() - passed})

#endregion
#region shot

func _picture(path: String) -> Dictionary:
	return _save(root.get_texture().get_image(), path)


# Several pictures in one, from left to right and from top to bottom, so that movement can be seen at a glance.
func _together(images: Array[Image]) -> Image:
	if images.is_empty() or images.any(func(image: Image) -> bool: return image == null or image.is_empty()):
		return null
	const GAP := 6
	var columns := ceili(sqrt(images.size()))
	var width := mini(images[0].get_width(), 1920 / columns)
	var height := maxi(1, roundi(images[0].get_height() * float(width) / images[0].get_width()))
	var rows := ceili(images.size() / float(columns))
	var sheet := Image.create_empty(columns * (width + GAP) - GAP, rows * (height + GAP) - GAP, false, Image.FORMAT_RGBA8)
	sheet.fill(Color.MAGENTA) # Hardly any game has this, so the edges are clear.
	for i in range(images.size(), columns * rows):
		sheet.fill_rect(Rect2i(i % columns * (width + GAP), i / columns * (height + GAP), width, height), Color.BLACK)
	for i in images.size():
		var image := images[i]
		image.convert(Image.FORMAT_RGBA8)
		image.resize(width, height, Image.INTERPOLATE_LANCZOS)
		sheet.blit_rect(image, Rect2i(0, 0, width, height), Vector2i(i % columns * (width + GAP), i / columns * (height + GAP)))
	return sheet


func _save(image: Image, path: String) -> Dictionary:
	if image == null or image.is_empty():
		return {}
	var limit := int(job.get("image_width", 0))
	if limit > 0 and image.get_width() > limit:
		image.resize(limit, maxi(1, roundi(image.get_height() * float(limit) / image.get_width())), Image.INTERPOLATE_LANCZOS)
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	if image.save_png(path) != OK:
		return {}
	# One plain color usually means that nothing is drawn.
	var small := image.duplicate() as Image
	small.resize(16, 9, Image.INTERPOLATE_BILINEAR)
	var darkest := 1.0
	var lightest := 0.0
	for y in small.get_height():
		for x in small.get_width():
			var light := small.get_pixel(x, y).get_luminance()
			darkest = minf(darkest, light)
			lightest = maxf(lightest, light)
	return {"path": path, "width": image.get_width(), "height": image.get_height(), "darkest": darkest, "lightest": lightest}


# The other scripts in this folder, loaded only when they are needed.
func _part(name: String) -> RefCounted:
	return load((get_script() as Script).resource_path.get_base_dir().path_join(name + ".gd")).new(self)


func _eyes() -> RefCounted:
	if eyes == null:
		eyes = _part("eyes")
	return eyes


func _earlier(path: String, size: Vector2i) -> Image:
	var before := Image.load_from_file(path) if FileAccess.file_exists(path) else null
	if before == null or before.is_empty():
		_send({"event": "problem", "code": "no_baseline", "message": "There is no picture %s to compare with." % path, "hint": "Make it with shot --output, before the change."})
		return null
	if before.get_size() != size:
		_send({"event": "problem", "code": "other_size", "message": "%s is %d x %d, but this picture is %d x %d." % [path, before.get_width(), before.get_height(), size.x, size.y], "hint": "Pass the same --size."})
		return null
	return before


func _shot() -> void:
	var pictures := []
	var images: Array[Image] = []
	var seen_with := ""
	var stage: Node = null
	if job.get("scene"): # The game itself has to have a camera. One part of it doesn't.
		stage = load((get_script() as Script).resource_path.get_base_dir().path_join("stage.gd")).new()
		root.add_child(stage)
		seen_with = stage.begin(current_scene)
	for step: Dictionary in job.get("steps", []):
		await _play_before(step)
	var began := frame if job.get("steps") else 0
	var number := 0
	for moment: float in job.get("moments", [1.0]):
		if seen_with:
			stage.turn(float(number) / job.moments.size())
			await process_frame
		number += 1
		var at := began + int(moment * 60.0)
		while frame < at:
			_draw_nothing(at - frame > _draws_before())
			await process_frame
		_draw_nothing(false)
		await RenderingServer.frame_post_draw
		var image := root.get_texture().get_image()
		_send_layout(image)
		if job.get("strip", false):
			images.append(image)
			continue
		# Read first: the new picture may take its place.
		var before := _earlier(str(job.baseline).replace("%d", str(pictures.size())), image.get_size()) if job.get("baseline") else null
		var picture := _save(image, str(job.output).replace("%d", str(pictures.size())))
		if picture.is_empty():
			_fail("no_picture", "No picture could be made.")
			return
		if job.get("describe", false):
			picture.merge(_eyes().describe(image))
		if before:
			picture["compared"] = _eyes().compare(before, image, str(picture.path).get_basename() + "_changed.png")
		picture["seconds"] = snappedf(frame / 60.0, 0.01) if job.get("steps") else moment
		if picture.lightest - picture.darkest < 0.004:
			_send({"event": "problem", "severity": "warning", "code": "plain_picture", "message": "The picture at %.2f s has one plain color." % moment, "hint": "Is there a current camera, a light, and something in front of it?"})
		pictures.append(picture)
	if not images.is_empty():
		var picture := _save(_together(images), str(job.output).replace("%d", "strip"))
		if picture.is_empty():
			_fail("no_picture", "No picture could be made.")
			return
		picture["moments"] = job.moments
		pictures.append(picture)
	var asked := Vector2i(int(job.size[0]), int(job.size[1]))
	if root.size != asked and job.size_was_asked: # The usual size is too large for some screens, and nobody has to know.
		_send({"event": "problem", "severity": "warning", "code": "other_window_size", "message": "The window became %d x %d, not %d x %d." % [root.size.x, root.size.y, asked.x, asked.y], "hint": "The screen may be smaller than that, or a script or setting of the project changes the size."})
	_finish({"pictures": pictures, "seen_with": seen_with, "renderer": RenderingServer.get_current_rendering_method(), "gpu": RenderingServer.get_video_adapter_name()})

# What happens before the first picture: a step as in play.
func _play_before(step: Dictionary) -> void:
	begin_step(step)
	for i in frames_of(step):
		if i > 0:
			go_on(step)
		_draw_nothing(true)
		await process_frame
		if step.has("until") and unmet(step.until).is_empty():
			break
	_tell_unmet(step)


# A processor that imitates a graphics card can need a second for each frame. Then only what comes into a picture is drawn.
func _draw_nothing(wanted: bool, draws := 1) -> void:
	wanted = wanted and not _is_drawing_needed()
	if wanted != RenderingServer.render_loop_enabled:
		return
	RenderingServer.render_loop_enabled = not wanted
	# Godot still draws while something new has to go to the card. So the window itself is switched off as well.
	RenderingServer.viewport_set_update_mode(root.get_viewport_rid(), RenderingServer.VIEWPORT_UPDATE_DISABLED if wanted else RenderingServer.VIEWPORT_UPDATE_WHEN_VISIBLE)
	var undrawn := Engine.get_process_frames() - Engine.get_frames_drawn()
	if wanted:
		_undrawn = undrawn
		return
	draws = mini(draws, undrawn - _undrawn)
	for i in draws:
		RenderingServer.force_draw(false, (undrawn - _undrawn) / 60.0 / draws) # TIME in shaders goes on as if all was drawn.


# For a picture of this very moment.
func _draw_now() -> void:
	_draw_nothing(false, _draws_before())
	RenderingServer.force_draw(false)


# So many frames are drawn before a picture, because light that builds up in steps has to look right.
func _draws_before() -> int:
	return 5 if RenderingServer.get_current_rendering_method() == "gl_compatibility" else 20


func _has_graphics_card() -> bool:
	return RenderingServer.get_video_adapter_type() != RenderingDevice.DEVICE_TYPE_CPU and not "llvmpipe" in RenderingServer.get_video_adapter_name()


# What moves only while it is drawn, or notices that it is, has to be drawn.
func _is_drawing_needed() -> bool:
	if _has_graphics_card():
		return true
	if RenderingServer.frame_post_draw.has_connections():
		return true
	for type: String in ["VisibleOnScreenNotifier2D", "VisibleOnScreenNotifier3D", "GPUParticles2D", "GPUParticles3D"]:
		for node in root.find_children("*", type, true, false):
			if node.is_visible_in_tree() and node.get(&"emitting") != false:
				return true
	return root.find_children("*", "SubViewport", true, false).any(func(view: SubViewport) -> bool: return view.render_target_update_mode != SubViewport.UPDATE_DISABLED)


# With --shapes. What moves, what stands still and what only notices look the same in the engine.
func _color_shape(node: Node) -> void:
	if not (node is CollisionShape2D or node is CollisionPolygon2D or node is CollisionShape3D or node is CollisionPolygon3D):
		return
	var owner_ := node.get_parent()
	var color := Color(0.1, 0.7, 1.0)
	if owner_ is Area2D or owner_ is Area3D:
		color = Color(1.0, 0.9, 0.0)
	elif owner_ is CharacterBody2D or owner_ is CharacterBody3D or owner_ is RigidBody2D or owner_ is RigidBody3D:
		color = Color(1.0, 0.0, 0.8)
	if &"debug_color" in node:
		color.a = 0.45 if node is Node2D else 1.0
		node.debug_color = color

#endregion
#region layout

# What is wrong with the texts and buttons on the screen. Only what is certain: whatever moves with a camera or scrolls may
# be anywhere.
func layout_problems(picture: Image = null) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if current_scene == null and root.get_child_count() == 0:
		return found
	var shown: Array[Dictionary] = []
	_collect_controls(root, 0, false, shown)
	# In the order in which they are drawn. Sorting has to keep the order of the tree, so that is part of it.
	for i in shown.size():
		shown[i].order = i
	shown.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.order < b.order if a.layer == b.layer else a.layer < b.layer)
	var screen := root.get_visible_rect()
	var texts: Array[Dictionary] = []
	var missing := {} # The letters that a font doesn't have, and in which texts.
	for i in shown.size():
		var item := shown[i]
		var control: Control = item.control
		var text := _text_of(control)
		if text.is_empty() and not control is BaseButton:
			continue
		var name := "%s \"%s\"" % [root.get_path_to(control), text.left(40).replace("\n", " ")]
		var area: Rect2 = item.rect if control is BaseButton else _text_area(control, item)
		if not area.has_area():
			continue
		for letter in _missing_letters(control):
			missing.get_or_add(letter, []).append(name)
		if not item.moves:
			if not screen.intersects(area):
				found.append({"code": "layout_outside", "message": "%s is outside the screen: %s." % [name, _rect_text(area)], "hint": "The screen is %d x %d. Hide it with visible = false if that is on purpose." % [screen.size.x, screen.size.y]})
				continue
			if not screen.grow(1.0).encloses(area):
				found.append({"code": "layout_outside", "message": "%s is partly outside the screen: %s." % [name, _rect_text(area)], "hint": "The screen is %d x %d. Use anchors or a container." % [screen.size.x, screen.size.y]})
		if _is_cut_off(control):
			found.append({"code": "layout_cut_off", "message": "The text of %s doesn't fit in %d x %d." % [name, control.size.x, control.size.y], "hint": "Make it larger, the text shorter, or the letters smaller."})
		if control is BaseButton and not control.disabled and not item.moves and control.mouse_filter != Control.MOUSE_FILTER_IGNORE:
			var middle: Vector2 = item.rect.get_center()
			for j in range(i + 1, shown.size()):
				var other: Control = shown[j].control
				if shown[j].rect.has_point(middle) and other.mouse_filter != Control.MOUSE_FILTER_IGNORE and not control.is_ancestor_of(other):
					found.append({"code": "layout_button_covered", "message": "%s can't be clicked: %s lies on top of it and catches the mouse." % [name, root.get_path_to(other)], "hint": "Set mouse_filter = 2 on what lies on top, or put the button after it in the tree."})
					break
		texts.append({"control": control, "name": name, "area": area, "at": i, "layer": item.layer})
	if not missing.is_empty():
		var first: Array = missing.values()[0]
		found.append({"code": "layout_missing_letters", "message": "The font has no %s, for example in %s. Here another font of this computer may help out, but in a browser and on other computers these are empty boxes." % [" ".join(missing.keys().slice(0, 12)), first[0]], "hint": "Write it in words, use a picture, or give the game a font that has them."})
	if picture and not picture.is_empty():
		found.append_array(_eyes().hard_to_read(texts.filter(func(text: Dictionary) -> bool: return _text_of(text.control) and not _hidden_between(shown, text.at, shown.size() - 1, text.area)), picture))
	for a in texts.size():
		for b in range(a + 1, texts.size()):
			if texts[a].layer != texts[b].layer or (texts[a].control as Node).is_ancestor_of(texts[b].control):
				continue
			var both: Rect2 = texts[a].area.intersection(texts[b].area)
			if both.size.x > 3.0 and both.size.y > 3.0 and not _hidden_between(shown, texts[a].at, texts[b].at, both):
				found.append({"code": "layout_overlap", "message": "%s and %s lie over each other." % [texts[a].name, texts[b].name], "hint": "Give them another place, or put them in a VBoxContainer or HBoxContainer."})
	return found


func _send_layout(picture: Image = null) -> void:
	for problem in layout_problems(picture):
		_send(problem.merged({"event": "problem", "severity": "warning"}))


func _collect_controls(node: Node, layer: int, moves: bool, result: Array[Dictionary]) -> void:
	if node is Window and node != root or node is SubViewport:
		return # These have a screen of their own.
	if node is CanvasLayer:
		if not node.visible:
			return
		layer = node.layer
		moves = node.follow_viewport_enabled
	elif node is CanvasItem:
		if not node.visible or node.modulate.a < 0.05:
			return
		if node is Node2D or node is ScrollContainer or node is GraphEdit:
			moves = true
		if node is Control:
			result.append({"control": node, "layer": layer, "moves": moves or root.get_camera_2d() != null and node.get_canvas_layer_node() == null, "rect": node.get_global_transform_with_canvas() * Rect2(Vector2.ZERO, node.size)})
	elif node is Node3D:
		moves = true # A sign that follows something in the world.
	for child in node.get_children():
		_collect_controls(child, layer, moves, result)


func _text_of(control: Control) -> String:
	if control is Label or control is Button:
		return str(control.text).strip_edges()
	return str(control.get_parsed_text()).strip_edges() if control is RichTextLabel else ""


# Where the letters are. A label is often much larger than its text.
func _text_area(control: Control, item: Dictionary) -> Rect2:
	if not control is Label:
		return item.rect
	var area := Rect2()
	var count := mini(control.get_total_character_count(), 400)
	for i in count:
		var letter: Rect2 = control.get_character_bounds(i)
		if letter.has_area():
			area = letter if not area.has_area() else area.merge(letter)
	return control.get_global_transform_with_canvas() * area


func _font_of(control: Control) -> Font:
	if control is Label and control.label_settings and control.label_settings.font:
		return control.label_settings.font
	return control.get_theme_font(&"normal_font" if control is RichTextLabel else &"font")


func _missing_letters(control: Control) -> PackedStringArray:
	var result := PackedStringArray()
	var text := _text_of(control)
	if text.is_empty() or control is RichTextLabel and "[font" in control.text:
		return result
	var font := _font_of(control)
	for letter in (text if control is RichTextLabel else str(control.atr(text))).left(2000):
		var code := letter.unicode_at(0)
		# Not for what is never drawn: ends of lines, joiners, and signs that only change the one before.
		if code > 126 and not font.has_char(code) and letter not in result and not (code < 160 or code in [0xAD, 0xFEFF, 0xFFFC] or code >= 0x200B and code <= 0x200F or code >= 0x2028 and code <= 0x202E or code >= 0x2060 and code <= 0x2064 or code >= 0xFE00 and code <= 0xFE0F):
			result.append(letter)
	return result


func _is_cut_off(control: Control) -> bool:
	if control is Label:
		if control.max_lines_visible < 0 and control.visible_ratio >= 1.0 and control.get_visible_line_count() < control.get_line_count():
			return true
		if control.autowrap_mode == TextServer.AUTOWRAP_OFF and (control.clip_text or control.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING):
			var settings: LabelSettings = control.label_settings
			var size: int = settings.font_size if settings else control.get_theme_font_size("font_size")
			return _font_of(control).get_multiline_string_size(control.text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x > control.size.x + 1.0
	elif control is Button and control.text and control.autowrap_mode == TextServer.AUTOWRAP_OFF and (control.clip_text or control.text_overrun_behavior != TextServer.OVERRUN_NO_TRIMMING):
		return control.get_theme_font("font").get_string_size(control.text, HORIZONTAL_ALIGNMENT_LEFT, -1, control.get_theme_font_size("font_size")).x > control.size.x + 1.0
	elif control is RichTextLabel:
		return not control.scroll_active and control.visible_ratio >= 1.0 and control.get_content_height() > control.size.y + 1.0
	return false


# Whether something is drawn between two texts that hides the lower one, such as the panel of a menu.
func _hidden_between(shown: Array[Dictionary], from: int, to: int, area: Rect2) -> bool:
	for i in range(from + 1, to + 1):
		var control: Control = shown[i].control
		if (control is Panel or control is PanelContainer or control is ColorRect or control is TextureRect or control is NinePatchRect or control is Button and not control.flat) and shown[i].rect.encloses(area):
			return true
	return false


func _rect_text(area: Rect2) -> String:
	return "x %d to %d, y %d to %d" % [area.position.x, area.end.x, area.position.y, area.end.y]

#endregion
#region graphics

# What of the graphics card is really used at this moment, and otherwise why not.
func _graphics() -> Dictionary:
	var dlss := Engine.get_singleton("BouldercatDLSS")
	var upscaler := Engine.get_singleton("BouldercatUpscaler")
	var kind: String = upscaler.get_kind()
	var found := {"upscaler": {"on": kind != "", "kind": kind, "version": upscaler.get_version(), "why": upscaler.get_message()}}
	if dlss.can_framegen():
		var extra: int = dlss.get_framegen()
		found["extra_frames"] = {"on": extra > 0, "count": extra, "most": dlss.framegen_max(), "why": dlss.get_framegen_reason(), "switch": "framegen"}
	else:
		var makes: bool = upscaler.has_method("is_generating_frames") and upscaler.is_generating_frames()
		found["extra_frames"] = {"on": makes, "count": int(makes), "most": int(upscaler.has_method("can_generate_frames") and upscaler.can_generate_frames()), "why": upscaler.get_frames_message() if upscaler.has_method("get_frames_message") else "", "switch": "fsr_framegen"}
	if upscaler.has_method("get_low_latency_kind"):
		var how: String = upscaler.get_low_latency_kind()
		found["low_latency"] = {"on": upscaler.is_low_latency(), "kind": how, "why": "" if upscaler.is_low_latency() else "This card can do it, but it was not chosen." if how else "Neither Reflex nor Anti-Lag 2 is there."}
	else:
		found["low_latency"] = {"on": dlss.can_reflex() and dlss.get_reflex() > 0, "why": ""}
	if dlss.has_method("get_rays_reason"):
		var reason: String = dlss.get_rays_reason()
		found["ray_reconstruction"] = {"on": reason == "on", "why": "" if reason == "on" else reason, "switch": "ray_reconstruction"}
	else:
		found["ray_reconstruction"] = {"on": false, "why": "This build of the engine is too old for it."}
	for item: Array in [["rays", "BouldercatRays", "get_surface_count", "surfaces"], ["clusters", "BouldercatClusters", "get_mesh_count", "meshes"]]:
		if Engine.has_singleton(item[1]):
			var part := Engine.get_singleton(item[1])
			found[item[0]] = {"on": part.is_enabled(), item[3]: part.call(item[2]), "why": part.get_message(), "switch": item[0]}
		else:
			found[item[0]] = {"on": false, "why": "This build of the engine is too old for it."}
	var folders: Array[String] = []
	for folder in ["dlss", "fsr", "xess"]:
		if DirAccess.dir_exists_absolute(OS.get_executable_path().get_base_dir().path_join(folder)):
			folders.append(folder)
	var world := root.get_world_3d()
	var environment: Environment = world.environment if world else null
	var effects := {}
	for effect in ["ssao", "ssil", "ssr", "sdfgi"]:
		effects[effect] = environment != null and environment.get(effect + "_enabled")
	return {"techniques": found, "folders": folders, "effects": effects, "renderer": RenderingServer.get_current_rendering_method(), "driver": RenderingServer.get_current_rendering_driver_name(), "gpu": RenderingServer.get_video_adapter_name(), "graphics_card": RenderingServer.get_video_adapter_type() != RenderingDevice.DEVICE_TYPE_CPU}

#endregion
#region bench

func _bench_begins() -> void:
	if work_began == 0:
		work_began = Time.get_ticks_usec()


func _bench_processes() -> void:
	_bench_begins()
	process_began = Time.get_ticks_usec()


# What the processor did for this frame, without waiting for the graphics card. That one's time is of a few frames ago.
func _bench_draws() -> void:
	var viewport := root.get_viewport_rid()
	if work_began and not frame_times.is_empty():
		var now := Time.get_ticks_usec()
		var drawing := RenderingServer.viewport_get_measured_render_time_cpu(viewport) + RenderingServer.get_frame_setup_time_cpu()
		parts.physics += (process_began - work_began) / 1000.0
		parts.process += (now - process_began) / 1000.0
		parts.drawing += drawing
		cpu_times.append((now - work_began) / 1000.0 + drawing)
		gpu_times.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport))
	work_began = 0


# The state of addons/bouldercat/adapt.gd, when the game has it.
func _adapted() -> Dictionary:
	for node in root.get_children():
		var script := node.get_script() as Script
		if script and script.resource_path == "res://addons/bouldercat/adapt.gd":
			return node.call("describe")
	return {}


# With NVIDIA's files the engine stays just below the refresh rate of the screen. The game may set that again.
func _no_limit_of_dlss() -> void:
	if Engine.has_singleton("BouldercatDLSS"):
		var dlss := Engine.get_singleton("BouldercatDLSS")
		if dlss.get_target_fps() != 0:
			dlss.set_target_fps(0)


func _bench_frame() -> void:
	_no_limit_of_dlss()
	var now := Time.get_ticks_usec()
	var elapsed := (now - last_usec) / 1000.0
	last_usec = now
	var warmup := float(job.get("warmup", 2.0))
	var seconds := float(job.get("seconds", 10.0))
	var clock := float(job.get("clock", 0.0)) + (float(job.step) if job.get("counts") else elapsed / 1000.0)
	job["clock"] = clock
	for node in get_nodes_in_group("agent"):
		if node.has_method("agent_bench"):
			node.agent_bench(clamp((clock - warmup) / seconds, 0.0, 1.0))
	var counts := {"shaders": 0, "nodes": Performance.get_monitor(Performance.OBJECT_NODE_COUNT), "resources": Performance.get_monitor(Performance.OBJECT_RESOURCE_COUNT)}
	for kind: RenderingServer.RenderingInfo in [RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_CANVAS, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_MESH, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_SURFACE, RenderingServer.RENDERING_INFO_PIPELINE_COMPILATIONS_DRAW]:
		counts.shaders += RenderingServer.get_rendering_info(kind)
	var before := counted
	counted = counts
	if clock < warmup:
		return
	if job.get("profile") and frame_times.is_empty():
		_send({"event": "measuring"})
		EngineDebugger.profiler_enable("scripts", true)
	frame_times.append(elapsed)
	for name: String in came:
		came[name].append(int(counts[name] - before.get(name, counts[name])))
	for item: Array in [["draw_calls", Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME], ["primitives", Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME], ["video_memory_mb", Performance.RENDER_VIDEO_MEM_USED], ["memory_mb", Performance.MEMORY_STATIC], ["nodes", Performance.OBJECT_NODE_COUNT]]:
		var value: float = Performance.get_monitor(item[1])
		if str(item[0]).ends_with("_mb"):
			value /= 1048576.0
		peaks[item[0]] = maxf(peaks.get(item[0], 0.0), value)
	if clock >= warmup + seconds:
		if job.get("profile"):
			EngineDebugger.profiler_enable("scripts", false) # This prints what it found.
		for part: String in parts:
			parts[part] /= maxi(1, cpu_times.size())
		_finish({"cpu_parts_ms": parts, "frame_ms": Array(frame_times), "peaks": peaks, "renderer": RenderingServer.get_current_rendering_method(), "driver": RenderingServer.get_current_rendering_driver_name(), "gpu": RenderingServer.get_video_adapter_name(), "size": [root.size.x, root.size.y], "gpu_type": RenderingServer.get_video_adapter_type(), "processor": OS.get_processor_name(), "threads": OS.get_processor_count(), "cpu_ms": Array(cpu_times), "gpu_ms": Array(gpu_times), "adapt": _adapted(), "came": came})

#endregion
#region play

func _agents(method: String) -> Array[Node]:
	var result: Array[Node] = []
	for node in get_nodes_in_group("agent"):
		if node.has_method(method):
			result.append(node)
	return result


func _reset_agents() -> void:
	for node in _agents("agent_reset"):
		node.agent_reset(int(job.get("seed", 1)))


func _event(event: InputEvent) -> void:
	Input.parse_input_event(event)


# Something in the input that can't be done.
func _wrong_input(code: String, message: String, hint: String) -> bool:
	if tester:
		tester.fail("%s %s" % [message, hint])
	else:
		_send({"event": "problem", "code": code, "message": message, "hint": hint})
	return false


func _apply_action(name: String, strength: float) -> bool:
	if not InputMap.has_action(name):
		return _wrong_input("unknown_action", "There is no input action '%s'." % name, "Actions of this project: %s" % ", ".join(_project_actions()))
	var event := InputEventAction.new()
	event.action = name
	event.pressed = strength > 0.0
	event.strength = strength
	_event(event)
	return true


func _project_actions() -> PackedStringArray:
	var result := PackedStringArray()
	for name in InputMap.get_actions():
		if not str(name).begins_with("ui_") or name in [&"ui_accept", &"ui_cancel", &"ui_left", &"ui_right", &"ui_up", &"ui_down"]:
			result.append(name)
	return result


const PAD_BUTTONS := ["a", "b", "x", "y", "back", "guide", "start", "left_stick", "right_stick", "left_shoulder", "right_shoulder", "dpad_up", "dpad_down", "dpad_left", "dpad_right"] # In the order of JoyButton.
const PAD_AXES := ["left:0", "left:1", "right:0", "right:1", "left_trigger", "right_trigger"] # In the order of JoyAxis.
const IN_STEP := {
	"": ["frames", "until", "expect", "bot", "actions", "keys", "mouse", "touch", "gamepad", "type"], "mouse": ["x", "y", "click", "double", "hold", "wheel"],
	"gamepad": ["buttons", "left", "right", "left_trigger", "right_trigger"],
}


# For a step in a test. Those of play are looked at by the command line.
func unknown_in_step(command: Dictionary) -> PackedStringArray:
	var result := PackedStringArray()
	for part: String in IN_STEP:
		var fields: Dictionary = command if part.is_empty() else command.get(part, {})
		for name: Variant in fields:
			if not name in IN_STEP[part]:
				result.append("a step has no '%s'. Known: %s" % [part + "." + str(name) if part else str(name), ", ".join(IN_STEP[part])])
	for finger: Variant in command.get("touch", []):
		if finger != null and not (finger is Dictionary and finger.keys().all(func(name: Variant) -> bool: return name in ["x", "y", "to"])):
			result.append("a finger in touch is null or has x, y and to, not %s" % var_to_str(finger))
	return result


# Everything named here is held during this step, everything else is let go.
func begin_step(command: Dictionary) -> void:
	sounds = []
	if hands:
		hands.recorded.clear()
	if command.has("bot") and not _hands().are_there():
		_wrong_input("no_agent_play", "The game can't play itself: no node of the group \"agent\" has agent_play().", "Write a function agent_play() that gives what a player would hold now, such as [\"move_right\", \"jump\"]. See docs/playing.md.")
	_apply_input(_hands().input(command.bot) if command.has("bot") else command)


# How long a step takes at most.
func frames_of(step: Dictionary) -> int:
	return int(step.get("frames", 600 if step.has("until") else 1))


# When another window comes to the front, Godot lets go of everything that is held. What an agent holds stays held.
func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and (held or mouse_held):
		_hold_again()
		_hold_again.call_deferred() # Not every system lets go before it tells.


func _hold_again() -> void:
	for entry: String in held:
		var name := entry.trim_prefix("axis/") if entry.begins_with("axis/") else entry.get_slice(":", 1)
		var still := false
		match entry.get_slice("/" if entry.begins_with("axis/") else ":", 0):
			"axis":
				still = is_equal_approx(Input.get_joy_axis(0, PAD_AXES.find(name) as JoyAxis), held[entry])
			"action":
				still = Input.is_action_pressed(name)
			"button":
				still = Input.is_joy_button_pressed(0, PAD_BUTTONS.find(name) as JoyButton)
			"key":
				still = Input.is_physical_key_pressed(OS.find_keycode_from_string(name))
		if not still:
			_hold(entry, held[entry])
	if mouse_held and not Input.get_mouse_button_mask() & _mouse_mask():
		_mouse_button(mouse_held, true)
	_flush()


# Before each later frame of a step. Only a game that plays itself does something else then.
func go_on(command: Dictionary) -> void:
	if command.has("bot"):
		_apply_input(_hands().input(command.bot))


func _hands() -> RefCounted:
	if hands == null:
		hands = _part("hands")
		hands.begin(int(job.get("seed", 1)))
	return hands


func _apply_input(command: Dictionary) -> void:
	var wanted := {}
	var actions: Variant = command.get("actions", {})
	if actions is Array:
		for name: Variant in actions:
			wanted["action:" + str(name)] = 1.0
	elif actions is Dictionary:
		for name: Variant in actions:
			if float(actions[name]) != 0.0:
				wanted["action:" + str(name)] = float(actions[name])
	for name: Variant in command.get("keys", []):
		wanted["key:" + str(name)] = 1.0
	var pad: Dictionary = command.get("gamepad", {})
	for name: Variant in pad.get("buttons", []):
		wanted["button:" + str(name)] = 1.0
	for axis: String in PAD_AXES:
		var place: Variant = pad.get(axis.get_slice(":", 0), 0.0)
		var value := float(place[int(axis.get_slice(":", 1))] if place is Array else place)
		if value != 0.0:
			wanted["axis/" + axis] = clampf(value, -1.0, 1.0)
	for entry: String in held:
		if entry not in wanted:
			_hold(entry, 0.0)
	for entry: String in wanted.keys():
		if held.get(entry, 0.0) != wanted[entry] and not _hold(entry, wanted[entry]):
			wanted.erase(entry)
	held = wanted

	var mouse: Variant = command.get("mouse")
	var hold := str(mouse.get("hold", "")) if mouse is Dictionary else ""
	if mouse_held and mouse_held != hold:
		_mouse_button(mouse_held, false)
		mouse_held = ""
	if mouse is Dictionary:
		# The step has the coordinates of the game, the engine expects those of the window.
		var to_window := root.get_final_transform()
		var place := Vector2(float(mouse.get("x", mouse_position.x)), float(mouse.get("y", mouse_position.y)))
		var motion := InputEventMouseMotion.new()
		motion.position = to_window * place
		motion.global_position = motion.position
		motion.relative = to_window.basis_xform(place - mouse_position)
		motion.button_mask = _mouse_mask()
		if job.get("virtual_screen", false):
			Input.warp_mouse(motion.position)
		_event(motion)
		mouse_position = place
		if mouse.has("click"):
			_mouse_click(str(mouse.click))
		if mouse.has("double"):
			_mouse_click(str(mouse.double))
			_mouse_click(str(mouse.double), true)
		var wheel := int(mouse.get("wheel", 0))
		for i in absi(wheel):
			_mouse_click("down" if wheel > 0 else "up")
		if hold and mouse_held != hold:
			mouse_held = hold
			_mouse_button(hold, true)
	_touch(command)
	_flush()
	var text := str(command.get("type", ""))
	if text:
		_type(text)


# Each finger that is named is down during this step, and stays down when the next step names it too. Its number is its place.
func _touch(command: Dictionary) -> void:
	var wanted: Array = command.get("touch", [])
	slides.clear()
	slide_frames = Vector2i(0, int(command.get("frames", 1)))
	var were_down := fingers.keys()
	were_down.sort()
	for index: int in were_down:
		if index >= wanted.size() or wanted[index] == null:
			_finger(index, false)
			fingers.erase(index)
	for index in wanted.size():
		var finger: Variant = wanted[index]
		if finger == null:
			continue
		var is_down := index in fingers
		var before: Vector2 = fingers.get(index, Vector2.ZERO)
		var place := Vector2(float(finger.get("x", before.x)), float(finger.get("y", before.y)))
		if not is_down:
			fingers[index] = place
			_finger(index, true)
		elif place != before:
			_drag(index, place)
		if finger.has("to"):
			slides[index] = {"from": place, "to": Vector2(float(finger.to[0]), float(finger.to[1]))}


func _finger(index: int, pressed: bool) -> void:
	var event := InputEventScreenTouch.new()
	event.index = index
	event.position = root.get_final_transform() * (fingers[index] as Vector2)
	event.pressed = pressed
	_event(event)


func _drag(index: int, place: Vector2) -> void:
	var to_window := root.get_final_transform()
	var event := InputEventScreenDrag.new()
	event.index = index
	event.position = to_window * place
	event.relative = to_window.basis_xform(place - fingers[index])
	event.screen_relative = event.relative
	event.velocity = event.relative * Engine.physics_ticks_per_second
	event.screen_velocity = event.velocity
	event.pressure = 1.0
	fingers[index] = place
	_event(event)


# Evenly over the frames of the step.
func _slide() -> void:
	slide_frames.x += 1
	for index: int in slides:
		_drag(index, (slides[index].from as Vector2).lerp(slides[index].to, minf(1.0, float(slide_frames.x) / slide_frames.y)))
	_flush()
	if slide_frames.x >= slide_frames.y:
		slides.clear()


func _flush() -> void:
	sending = true
	Input.flush_buffered_events()
	sending = false


# One key after another, to whatever has the focus. In the same step a click comes first, so that can give it.
func _type(text: String) -> void:
	if not ([root] + root.get_embedded_subwindows()).any(func(window: Window) -> bool: return window.gui_get_focus_owner() != null):
		_send({"event": "problem", "severity": "warning", "code": "no_focus", "message": "Nothing has the focus, so only a game that reads the keys itself gets this text.", "hint": "Click on the field first, in the same step or the one before."})
	for i in text.length():
		var code := text.unicode_at(i)
		var letter := text[i]
		var event := InputEventKey.new()
		event.unicode = code if code >= 32 else 0
		event.keycode = {10: KEY_ENTER, 9: KEY_TAB}.get(code, letter.to_upper().unicode_at(0) if code < 128 else 0)
		event.physical_keycode = event.keycode
		event.shift_pressed = letter != letter.to_lower()
		for pressed: bool in [true, false]:
			event = event.duplicate()
			event.pressed = pressed
			_event(event)
		_flush() # Now, because the game may move the focus.


func _mouse_mask() -> int:
	return {"left": MOUSE_BUTTON_MASK_LEFT, "right": MOUSE_BUTTON_MASK_RIGHT, "middle": MOUSE_BUTTON_MASK_MIDDLE}.get(mouse_held, 0)


func _mouse_click(name: String, second := false) -> void:
	for pressed: bool in [true, false]:
		_mouse_button(name, pressed, second and pressed)


func _mouse_button(name: String, pressed: bool, double := false) -> void:
	var button := InputEventMouseButton.new()
	button.button_index = {"left": MOUSE_BUTTON_LEFT, "right": MOUSE_BUTTON_RIGHT, "middle": MOUSE_BUTTON_MIDDLE, "up": MOUSE_BUTTON_WHEEL_UP, "down": MOUSE_BUTTON_WHEEL_DOWN}[name]
	button.pressed = pressed
	button.double_click = double
	button.factor = 1.0
	button.button_mask = _mouse_mask() if pressed else 0
	button.position = root.get_final_transform() * mouse_position
	button.global_position = button.position
	_event(button)


# False when there is no such action, key or button.
func _hold(entry: String, strength: float) -> bool:
	if entry.begins_with("axis/"):
		var motion := InputEventJoypadMotion.new()
		motion.axis = PAD_AXES.find(entry.trim_prefix("axis/")) as JoyAxis
		motion.axis_value = strength
		_event(motion)
		return true
	var name := entry.get_slice(":", 1)
	if entry.begins_with("action:"):
		return _apply_action(name, strength)
	if entry.begins_with("button:"):
		if name not in PAD_BUTTONS:
			return _wrong_input("unknown_button", "A gamepad has no button '%s'." % name, "There are: %s. Sticks and triggers are fields of their own." % ", ".join(PAD_BUTTONS))
		var button := InputEventJoypadButton.new()
		button.button_index = PAD_BUTTONS.find(name) as JoyButton
		button.pressed = strength > 0.0
		button.pressure = strength
		_event(button)
		return true
	var event := InputEventKey.new()
	event.keycode = OS.find_keycode_from_string(name)
	event.physical_keycode = event.keycode
	event.pressed = strength > 0.0
	if event.keycode == KEY_NONE:
		return _wrong_input("unknown_key", "There is no key '%s'." % name, "Names as in OS.find_keycode_from_string(): A, Space, Escape, Left, F1.")
	_event(event)
	return true


# Sounds. Nobody hears them, so what begins to play is written down.

func _meet(node: Node) -> void:
	if net:
		net.meet(node)
	if node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D:
		if node not in players:
			players[node] = 0
			if not node.finished.is_connected(_finished.bind(node)): # It was in the tree before.
				node.finished.connect(_finished.bind(node))
			node.tree_exited.connect(func() -> void: players.erase(node), CONNECT_ONE_SHOT)


func _meet_all(node: Node) -> void:
	_meet(node)
	for child in node.get_children(true):
		_meet_all(child)


func _listen() -> void:
	for player: Node in players:
		if player.has_stream_playback():
			var playback: int = player.get_stream_playback().get_instance_id()
			if playback != players[player]:
				players[player] = playback
				_heard(player)
		else:
			players[player] = 0


# Shorter than a frame took.
func _finished(player: Node) -> void:
	if players.get(player, 1) == 0:
		_heard(player)


# One that a script has made has no path, but it can have a name.
func _name_of(stream: AudioStream) -> String:
	return stream.resource_path if stream.resource_path else stream.resource_name if stream.resource_name else stream.get_class()


func _heard(player: Node) -> void:
	var stream: AudioStream = player.stream
	var bus := AudioServer.get_bus_index(player.bus)
	var sound := {"node": str(root.get_path_to(player)), "file": _name_of(stream) if stream else "", "volume_db": snappedf(player.volume_db, 0.1), "bus": str(player.bus)}
	while bus > 0 and not AudioServer.is_bus_mute(bus):
		bus = AudioServer.get_bus_index(AudioServer.get_bus_send(bus))
	if player.volume_db <= -60.0 or bus >= 0 and AudioServer.is_bus_mute(bus):
		sound["silent"] = true
	sounds.append(sound)
	if ears:
		ears.began(player, player.get_stream_playback() if player.has_stream_playback() else null)


func _describe(node: Node, result: Array, texts: Array, limit: int) -> void:
	if (node is CanvasItem or node is CanvasLayer or node is Node3D or node is Window) and not node.visible:
		return
	if (node is Label or node is Button or node is RichTextLabel) and str(node.text).strip_edges() and texts.size() < limit:
		var entry := {"text": str(node.text).left(200), "path": str(root.get_path_to(node))}
		if node is Button:
			if node.get_viewport() == root:
				var middle: Vector2 = node.get_global_transform_with_canvas() * (node.size / 2.0)
				entry["click"] = {"x": roundi(middle.x), "y": roundi(middle.y)}
			entry["disabled"] = node.disabled
		texts.append(entry)
	if node is CollisionObject2D or node is CollisionObject3D or node is Camera2D or node is Camera3D or node.is_in_group("agent"):
		if result.size() < limit:
			var entry := {"path": str(root.get_path_to(node)), "type": node.get_class()}
			if node is Node2D or node is Node3D:
				entry["position"] = node.global_position
			if node is CharacterBody2D or node is CharacterBody3D:
				entry["velocity"] = node.velocity
				entry["on_floor"] = node.is_on_floor()
			elif node is RigidBody2D or node is RigidBody3D:
				entry["velocity"] = node.linear_velocity
			result.append(entry)
	elif (node is AnimationMixer or node is AnimatedSprite2D or node is AnimatedSprite3D) and result.size() < limit:
		var playing := _animation_of(node)
		if playing:
			result.append({"path": str(root.get_path_to(node)), "type": node.get_class()}.merged(playing))
	for child in node.get_children():
		_describe(child, result, texts, limit)


# The name of the animation that plays, and how far it is, from 0 to 1. Empty when nothing plays.
func _animation_of(node: Node) -> Dictionary:
	if node is AnimationPlayer:
		if node.is_playing() and node.current_animation:
			return {"animation": node.current_animation, "progress": snappedf(node.current_animation_position / maxf(node.current_animation_length, 0.001), 0.01)}
	elif node is AnimationTree:
		var states: Variant = node.get(&"parameters/playback") if node.active else null
		if states is AnimationNodeStateMachinePlayback and states.is_playing():
			return {"animation": states.get_current_node(), "progress": snappedf(fposmod(states.get_current_play_position() / maxf(states.get_current_length(), 0.001), 1.0), 0.01)}
	elif (node is AnimatedSprite2D or node is AnimatedSprite3D) and node.is_playing() and node.sprite_frames:
		return {"animation": node.animation, "progress": snappedf((node.frame + node.frame_progress) / maxi(1, node.sprite_frames.get_frame_count(node.animation)), 0.01)}
	return {}


func _state() -> Dictionary:
	var state := {}
	var from := {}
	for node in _agents("agent_state"):
		var part: Variant = node.agent_state()
		if not part is Dictionary:
			continue
		for name: Variant in part:
			if name in from and not name in told_twice:
				told_twice[name] = true
				_send({"event": "problem", "severity": "warning", "code": "state_twice", "message": "Both %s and %s give '%s' in agent_state(). Only that of the first is used." % [root.get_path_to(from[name]), root.get_path_to(node), name], "hint": "Give one of them another name, such as enemy_%s." % name})
			elif not name in from:
				from[name] = node
		state.merge(part)
	return state


# What the game says must be the same for all players, with how far apart it may be.
func _same_everywhere() -> Dictionary:
	var result := {}
	for node in _agents("agent_same"):
		var names: Variant = node.agent_same()
		for name: Variant in names:
			result[str(name)] = names[name] if names is Dictionary else 0
	return result


func _is_done() -> bool:
	return _agents("agent_done").any(func(node: Node) -> bool: return bool(node.agent_done()))


func _observe(command: Dictionary) -> Dictionary:
	var result := {"event": "observation", "frame": frame, "seconds": frame / 60.0}
	result["state"] = _state()
	var rewarders := _agents("agent_reward")
	if not rewarders.is_empty():
		var reward := 0.0
		for node in rewarders:
			reward += float(node.agent_reward())
		result["reward"] = reward
	result["done"] = _is_done()
	if paused:
		result["paused"] = true
	if not sounds.is_empty():
		result["sounds"] = sounds
	if net:
		result["net"] = net.told()
	if command.get("nodes", true):
		var nodes := []
		var texts := []
		if current_scene:
			_describe(current_scene, nodes, texts, int(command.get("limit", 40)))
		result["nodes"] = nodes
		result["texts"] = texts
	return result


# What a name in "until" or "expect" stands for: something from agent_state(), "done", or a property of a node, such as
# "Main/Player:position:y". Returns [is it there, its value].
func _look_up(name: String, state: Dictionary) -> Array:
	var parts := name.split(":")
	var value: Variant
	var next := 1
	if parts[0] in state:
		value = state[parts[0]]
	elif name == "done":
		return [true, _is_done()]
	elif name == "sounds":
		return [true, sounds.map(func(sound: Dictionary) -> String: return sound.file)]
	elif net and parts[0] == "net":
		value = net.told()
	else:
		var node := root.get_node_or_null(parts[0])
		if parts.size() == 1:
			return [node != null or name.contains("/"), node != null]
		if node == null:
			return [false, null]
		if parts[1] == "on_floor" and node.has_method("is_on_floor"):
			value = node.is_on_floor()
		elif parts[1] in node:
			value = node.get(parts[1])
		else:
			return [false, null]
		next = 2
	value = _plain(value)
	for part in parts.slice(next):
		if value is Dictionary and value.has(part):
			value = value[part]
			continue
		var index := int(part) if part.is_valid_int() else ["x", "y", "z", "w"].find(part)
		if not value is Array or index < 0 or index >= value.size():
			return [false, null]
		value = value[index]
	return [true, value]


func _written(value: Variant) -> String:
	return str(int(value)) if value is float and value == floorf(value) and absf(value) < 1e15 else JSON.stringify(value)


func _is_number(value: Variant) -> bool:
	return value is int or value is float


func _same(actual: Variant, expected: Variant) -> bool:
	if _is_number(actual) and _is_number(expected):
		return absf(actual - expected) <= 0.0001
	if typeof(actual) != typeof(expected):
		return false
	if actual is Array:
		return actual.size() == expected.size() and range(actual.size()).all(func(i: int) -> bool: return _same(actual[i], expected[i]))
	return actual == expected


func _holds(actual: Variant, sign: String, expected: Variant) -> bool:
	match sign:
		"=":
			return _same(actual, expected)
		"!=":
			return not _same(actual, expected)
		"has":
			var text: String = _written(expected) if _is_number(expected) else str(expected) # A number from JSON is 4.0.
			return actual is String and actual.contains(text) or actual is Array and actual.any(func(item: Variant) -> bool: return _same(item, expected) if _is_number(expected) else str(item).contains(text))
	if not _is_number(actual):
		return false
	match sign:
		">":
			return actual > expected
		">=":
			return actual >= expected
		"<":
			return actual < expected
		"<=":
			return actual <= expected
	return false


# What doesn't hold, in words. Empty when everything does.
func unmet(conditions: Dictionary) -> PackedStringArray:
	var state := _state()
	var result := PackedStringArray()
	for name: String in conditions:
		var found := _look_up(name, state)
		if not found[0]:
			result.append("there is no '%s' (agent_state() has: %s)" % [name, ", ".join(state.keys()) if state else "nothing"])
			continue
		var wanted: Variant = conditions[name]
		var signs: Dictionary = wanted if wanted is Dictionary else {"=": wanted}
		for sign: String in signs:
			if not _holds(found[1], sign, signs[sign]):
				result.append("%s is %s, expected %s%s" % [name, _written(found[1]), "" if sign == "=" else sign + " ", _written(signs[sign])])
	return result


func _step_done(step: Dictionary) -> void:
	_tell_unmet(step)
	_answer(step)


func _tell_unmet(step: Dictionary) -> void:
	var missing := unmet(step.until) if step.has("until") else PackedStringArray()
	if missing:
		_send({"event": "problem", "code": "not_reached", "message": "Not reached in %d frames: %s." % [frames_of(step), "; ".join(missing)], "hint": "Hold other input, or allow more frames."})
	if step.has("expect"):
		for text in unmet(step.expect):
			_send({"event": "problem", "code": "not_as_expected", "message": text[0].to_upper() + text.substr(1) + "." if text.begins_with("there") else text + "."})


func _play_frame() -> void:
	if frames_left > 0:
		frames_left -= 1
		var step: Dictionary = job.get("current", {})
		var reached := frames_left > 0 and step.has("until") and unmet(step.until).is_empty()
		if net:
			reached = net.exchange(reached) # All games stop together.
		if reached:
			frames_left = 0
		_look(step)
		_measure(step)
		if frames_left > 0:
			go_on(step)
			return
		_step_done(step)
	elif frame == 1:
		if net:
			net.exchange(false)
			multiplayer_poll = true
		_answer({"actions_list": true})
	# The game stands still while it waits for the next command.
	while frames_left == 0 and ready_to_go:
		var line := OS.read_string_from_stdin(65536)
		if line.is_empty():
			_finish({"reason": "the input ended"})
			return
		if line.strip_edges().is_empty():
			continue
		var command: Variant = JSON.parse_string(line)
		if not command is Dictionary:
			_send({"event": "error", "message": "Expected one JSON object per line."})
			continue
		_command(command)


func _measure(step: Dictionary) -> void:
	if not step.has("measure"):
		return
	var state := _state()
	for name: String in step.measure:
		var found := _look_up(name, state)
		var value: Variant = _plain(found[1]) if found[0] else null
		if value is float or value is int:
			if name in measured:
				measured[name] = {"least": minf(measured[name].least, value), "most": maxf(measured[name].most, value)}
			else:
				measured[name] = {"least": value, "most": value}
		elif not name in measured and frames_left == 0:
			_send({"event": "problem", "code": "not_measured", "message": "'%s' was never a number in this step." % name if found[0] else "There is no '%s' to measure (agent_state() has: %s)." % [name, ", ".join(state.keys())], "hint": "Name a number: score, player:y, or a property of a node such as Main/Player:velocity:y."})


# Keeps the pictures of a strip, spread evenly over the step. The last one is of its end.
func _look(step: Dictionary) -> void:
	var count := int(step.get("strip", 0))
	if count > 0 and DisplayServer.get_name() != "headless" and strip.size() < count:
		var gone: int = step.frames - frames_left
		if frames_left == 0 or gone >= roundi((strip.size() + 1) * step.frames / float(count)):
			_draw_now()
			strip.append(root.get_texture().get_image())
			strip_frames.append(frame)


func _command(command: Dictionary) -> void:
	match str(command.get("cmd", "step")):
		"step":
			command["frames"] = clampi(frames_of(command), 1, 36000)
			job["current"] = command
			script_errors.told.clear()
			begin_step(command)
			if net:
				net.count_again()
			frames_left = command.frames
			strip.clear()
			strip_frames.clear()
			measured = {}
		"state":
			_answer(command)
		"reset":
			job["seed"] = int(command.get("seed", job.get("seed", 1)))
			job["current"] = command
			rules_broken.clear()
			script_errors.told.clear()
			seed(int(job.seed))
			begin_step({})
			hands = null
			paused = false # Else a pause of the game before goes on in this one.
			Engine.time_scale = first_speed
			if command.get("reload", _agents("agent_reset").is_empty()):
				_open_scene()
				frame = 0
				frames_left = 2
			else:
				frame = 0
				_reset_agents()
				_answer(command)
		"together": # The pictures of several games in one.
			var images: Array[Image] = []
			for path: String in command.pictures:
				images.append(Image.load_from_file(path))
			_send({"event": "together", "image": _save(_together(images), str(command.output))})
		"quit":
			_finish({"reason": "asked to"})
		_:
			_send({"event": "error", "message": "Unknown cmd.", "known": ["step", "state", "reset", "quit"]})


func _answer(command: Dictionary) -> void:
	var observation := _observe(command)
	if command.get("actions_list", false):
		first_speed = Engine.time_scale
		observation["actions"] = _project_actions()
		observation["bot"] = not _agents("agent_play").is_empty()
		observation["ends"] = not _agents("agent_done").is_empty()
		if net:
			observation["same"] = _same_everywhere()
		observation["size"] = root.get_visible_rect().size.round()
		if DisplayServer.get_name() != "headless":
			observation["graphics_card"] = _has_graphics_card()
	if command.has("measure"):
		observation["measured"] = measured
	if command.get("record", false):
		observation["recorded"] = hands.recorded if hands else []
	if command.get("layout", false):
		if DisplayServer.get_name() == "headless":
			_send_layout()
		else:
			_draw_now()
			_send_layout(root.get_texture().get_image())
	if command.get("describe", false) and DisplayServer.get_name() != "headless":
		_draw_now()
		observation.merge(_eyes().describe(root.get_texture().get_image()))
	if command.get("image", false) or command.get("describe", false) or command.has("strip"):
		if DisplayServer.get_name() == "headless":
			_send({"event": "problem", "code": "no_picture", "message": "There are no pictures without a window.", "hint": "Start play with --window."})
		elif command.has("strip"):
			observation["image"] = _save(_together(strip), str(job.output).replace("%d", str(frame)))
			observation.image["frames"] = strip_frames
		elif command.get("image", false):
			_draw_now()
			observation["image"] = _picture(str(job.output).replace("%d", str(frame)))
	_send(observation)

#endregion
