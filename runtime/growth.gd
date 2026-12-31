extends RefCounted
## Finds what a game makes and never frees: nodes and other objects of which there are more and more. For "run" of
## runtime/harness.gd, in a run of ten seconds or longer.
##
## The first quarter is for the game to fill its level. The rest is cut into four parts, and only when the lowest number in
## each part is higher than in the one before, and it isn't slowing down, is it said. Waves that come and go stay out of it.

const SHORTEST := 600 # Frames.
const FEWEST := 6 # So many more there must be.
const OBJECTS := "objects"

var step := 30 # Frames between two counts.
var seen: Array[Dictionary] = [] # For every count: how many there were of each kind.
var about := {} # Of each kind: {"below", "file", "in" (the kind it was in), "outside"}.


func _init(frames: int) -> void:
	step = maxi(30, frames / 80)


func count(tree: SceneTree, frame: int) -> void:
	if frame % step != 0:
		return
	var numbers := {}
	_count(tree.root, "", numbers, false)
	for id in Node.get_orphan_node_ids():
		var node := instance_from_id(id) as Node
		if node and node.get_parent() == null:
			_count(node, "", numbers, true)
	numbers[OBJECTS] = int(Performance.get_monitor(Performance.OBJECT_COUNT) - Performance.get_monitor(Performance.OBJECT_NODE_COUNT) - Performance.get_monitor(Performance.OBJECT_ORPHAN_NODE_COUNT))
	seen.append(numbers)


func _count(node: Node, above: String, numbers: Dictionary, outside: bool) -> void:
	var script := node.get_script() as Script
	var what := node.scene_file_path if node.scene_file_path else script.resource_path if script and script.resource_path else node.get_class()
	# What belongs to a scene comes and goes with it.
	if node.owner == null or node.scene_file_path:
		var kind := what + (" outside" if outside else "")
		numbers[kind] = int(numbers.get(kind, 0)) + 1
		if kind not in about or kind != above:
			var parent := node.get_parent()
			var file := what
			while not file.begins_with("res://") and parent:
				var its := parent.get_script() as Script
				file = its.resource_path if its else ""
				parent = parent.get_parent()
			about[kind] = {"what": what, "below": str(node.get_parent().get_path()).trim_prefix("/root/") if node.get_parent() and node.is_inside_tree() else "", "file": file if file.begins_with("res://") else "", "in": above, "outside": outside}
		above = kind
	for child in node.get_children(true):
		_count(child, above, numbers, outside)


## The lowest numbers of the four parts, when they keep growing.
func _growing(kind: String) -> Array[int]:
	var from := seen.size() / 4
	var length := (seen.size() - from) / 4
	var low: Array[int] = []
	var high: Array[int] = []
	for part in 4:
		var numbers := range(from + part * length, from + (part + 1) * length).map(func(i: int) -> int: return seen[i].get(kind, 0))
		low.append(numbers.min())
		high.append(numbers.max())
	for part in 3:
		if low[part + 1] <= low[part] or high[part + 1] <= high[part]:
			return []
	return low if low[3] - low[0] >= FEWEST and (low[3] - low[2]) * 2 >= low[1] - low[0] else []


func problems(frames: int) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	if frames < SHORTEST or seen.size() < 16:
		return found
	var growing := {}
	for kind: String in seen[-1]:
		var low := _growing(kind)
		if low:
			growing[kind] = low
	for kind: String in growing:
		if kind == OBJECTS:
			continue
		var its: Dictionary = about[kind]
		if its.in != kind and its.in in growing:
			continue # They come along with something else that is told.
		var numbers := "%d, %d, %d, %d" % (growing[kind] as Array)
		var problem := {"event": "problem", "severity": "warning", "code": "never_freed", "file": its.file}
		if its.outside:
			problem.message = "More and more nodes are kept outside the tree: %s (%s)." % [its.what, numbers]
			problem.hint = "remove_child() only takes a node out. Free it with queue_free(), or use it again."
		else:
			problem.message = "There are more and more of %s: %s, below %s." % [its.what, numbers, its.below]
			problem.hint = "Free what is no longer needed with queue_free(): a bullet when it leaves the screen, an effect when it is done. If a player would clear them away, this is fine."
		found.append(problem)
	if found.is_empty() and OBJECTS in growing:
		found.append({
			"event": "problem", "severity": "warning", "code": "never_freed", "message": "There are more and more objects that aren't nodes: %d, %d, %d, %d." % (growing[OBJECTS] as Array),
			"hint": "Something made with .new() needs free() when its class extends Object. And two RefCounted objects that hold each other never go away: use weakref() for one of them.", "file": "",
		})
	return found
