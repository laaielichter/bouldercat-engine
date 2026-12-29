class_name BcBvh
extends RefCounted
## Reads recorded movements from a .bvh file, the format in which most free recordings are shared. Gives a skeleton and clips,
## for BcMotion or an AnimationPlayer. See docs/gameplay.md.

const AXES := {"X": Vector3.RIGHT, "Y": Vector3.UP, "Z": Vector3.BACK}

var bones: PackedStringArray = []
var parents: PackedInt32Array = [] # The number of the bone above, or -1.
var offsets: PackedVector3Array = [] # In meters.
var frames := 0
## Seconds between two frames.
var step := 0.0

var _scale := 0.01
var _channels: Array[PackedStringArray] = [] # For each bone, such as ["Xposition", "Zrotation"].
var _lines: PackedStringArray = []
var _first := 0 # The line of the first frame.


## scale makes meters of the numbers in the file. Most files are in centimeters: 0.01. Gives null when it can't be read.
static func open(path: String, scale := 0.01) -> BcBvh:
	var text := FileAccess.get_file_as_string(path)
	if text == "":
		push_error("BcBvh: can't read '%s': %s" % [path, error_string(FileAccess.get_open_error())])
		return null
	return parse(text, scale, path)


static func parse(text: String, scale := 0.01, path := "text") -> BcBvh:
	var made := BcBvh.new()
	made._scale = scale
	var why := made._read(text)
	if why != "":
		push_error("BcBvh: '%s': %s" % [path, why])
		return null
	return made


## The skeleton of the file. At rest it stands on the ground.
func skeleton() -> Skeleton3D:
	var made := Skeleton3D.new()
	made.name = "Skeleton3D"
	var places := PackedVector3Array()
	var low := 0.0
	for i in bones.size():
		made.add_bone(bones[i])
		made.set_bone_parent(i, parents[i])
		places.append(offsets[i] + (places[parents[i]] if parents[i] >= 0 else Vector3.ZERO))
		low = minf(low, places[i].y - places[0].y)
	for i in bones.size():
		made.set_bone_rest(i, Transform3D(Basis.IDENTITY, offsets[i] if parents[i] >= 0 else Vector3(0, -low, 0)))
	made.reset_bone_poses()
	return made


## Makes a clip of the frames first to last; without last, to the end. Fewer keys per second make it smaller.
## path is where the skeleton is, seen from the root node of the AnimationPlayer.
func clip(first := 0, last := -1, keys_per_second := 30.0, path := "Skeleton3D") -> Animation:
	var made := Animation.new()
	last = frames - 1 if last < 0 else mini(last, frames - 1)
	first = clampi(first, 0, last)
	made.length = maxf((last - first) * step, 0.001)
	var turns := PackedInt32Array()
	var places := PackedInt32Array()
	for i in bones.size():
		var kinds := "".join(_channels[i])
		for kind in ["rotation", "position"]:
			var track := -1
			if kind in kinds:
				track = made.add_track(Animation.TYPE_ROTATION_3D if kind == "rotation" else Animation.TYPE_POSITION_3D)
				made.track_set_path(track, "%s:%s" % [path, bones[i]])
			(turns if kind == "rotation" else places).append(track)
	var every := maxi(roundi(1.0 / (keys_per_second * step)), 1)
	var frame := first
	while true:
		var numbers := _lines[_first + frame].split_floats(" ", false)
		var time := (frame - first) * step
		var at := 0
		for i in bones.size():
			var turned := Quaternion.IDENTITY
			var place := Vector3.ZERO
			for channel in _channels[i]:
				var axis: Vector3 = AXES[channel[0]]
				if channel.ends_with("rotation"):
					turned *= Quaternion(axis, deg_to_rad(numbers[at]))
				else:
					place += axis * numbers[at] * _scale
				at += 1
			if turns[i] >= 0:
				made.rotation_track_insert_key(turns[i], time, turned.normalized())
			if places[i] >= 0:
				made.position_track_insert_key(places[i], time, place)
		if frame == last:
			return made
		frame = mini(frame + every, last)
	return made


func _read(text: String) -> String:
	_lines = text.replace("\r", "").replace("\t", " ").split("\n", false)
	var above := PackedInt32Array() # The bones that are open; -1 for an end, which is no bone.
	var now := -1
	var i := 0
	while i < _lines.size():
		var words := _lines[i].strip_edges().split(" ", false)
		i += 1
		if words.is_empty():
			continue
		match words[0]:
			"ROOT", "JOINT":
				if words.size() < 2:
					return "line %d: a bone without a name." % i
				bones.append(" ".join(words.slice(1)).replace(":", "_"))
				parents.append(above[-1] if not above.is_empty() else -1)
				offsets.append(Vector3.ZERO)
				_channels.append(PackedStringArray())
				now = bones.size() - 1
			"End":
				now = -1
			"{":
				above.append(now)
			"}":
				if above.is_empty():
					return "line %d: a } too many." % i
				above.remove_at(above.size() - 1)
			"OFFSET":
				if now >= 0 and words.size() >= 4:
					offsets[now] = Vector3(words[1].to_float(), words[2].to_float(), words[3].to_float()) * _scale
			"CHANNELS":
				for channel in words.slice(2):
					if not AXES.has(channel[0]) or channel.substr(1) not in ["rotation", "position"]:
						return "line %d: unknown channel '%s'." % [i, channel]
					_channels[now].append(channel)
			"Frames:":
				frames = words[1].to_int() if words.size() > 1 else 0
			"Frame":
				step = words[-1].to_float()
				_first = i
				break
	if bones.is_empty() or not above.is_empty():
		return "this is no BVH file, or its HIERARCHY is not complete."
	if step <= 0.0 or frames <= 0:
		return "it has no frames."
	if _lines.size() < _first + frames:
		return "it ends after %d of the %d frames." % [_lines.size() - _first, frames]
	var count := 0
	for channels in _channels:
		count += channels.size()
	for k in frames:
		if _lines[_first + k].count(" ") < count - 1:
			return "line %d: fewer than %d numbers." % [_first + k + 1, count]
	return ""
