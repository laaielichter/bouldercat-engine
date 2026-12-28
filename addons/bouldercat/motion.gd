class_name BcMotion
extends Node
## Lets a character move with recorded movements: ten times per second it looks for the moment in all clips that fits best to
## how the body stands now and to where it has to go. No state machine and no blend trees. What Unreal calls Motion
## Matching. See docs/gameplay.md.
##
## The game sets wish and look, and moves the character with velocity and turn.

const FEATURES := 27
const BLOCK := 16
const RATE := 30.0 # Moments per second that are looked at.
const SOON: Array[float] = [0.33, 0.66, 1.0] # The way ahead is compared at these times.
# Which numbers of a moment belong together: they get the same scale. Beginning, count and weight.
const PARTS: Array[Vector3] = [Vector3(0, 6, 1.0), Vector3(6, 6, 1.5), Vector3(12, 6, 0.75), Vector3(18, 6, 1.0), Vector3(24, 3, 1.0)]

@export var skeleton: Skeleton3D
## The clips: standing, walking, running, starting, stopping and turning. More of them is better.
@export var library: AnimationLibrary
## The bone that carries the body, usually the hips. Its movement over the ground is what moves the character.
@export var root_bone: StringName = &"Hips"
@export var left_foot: StringName = &"LeftFoot"
@export var right_foot: StringName = &"RightFoot"
## Where the skeleton looks to when it is at rest. Most models look to +z.
@export var forward := Vector3.BACK
## For clips that walk on the spot: how fast they would go in m/s, seen from the skeleton, such as {"walk": Vector3(0, 0, 1.4)}.
@export var on_the_spot: Dictionary[StringName, Vector3] = {}
## Clips that are never chosen by themselves, only by act().
@export var actions: Array[StringName] = []
## How quickly it wants to reach another speed or direction. Higher is quicker and less natural.
@export_range(0.5, 20.0) var quickness := 4.0
## Helps the clips to turn, in radians per second for each radian. 0: only what the clips do.
@export_range(0.0, 20.0) var turn_help := 3.0
## Seconds in which the difference disappears when it goes on in another place.
@export_range(0.01, 1.0) var blend := 0.2

## Where the character should go, in the world, in m/s. Set by the game.
var wish := Vector3.ZERO
## Where it should look, in the world. Zero: where it goes.
var look := Vector3.ZERO
## How the clip moves the character now, in the world, in m/s. Without up and down: that is for gravity.
var velocity := Vector3.ZERO
## How fast it turns around y, in radians per second.
var turn := 0.0

var _clips: Array[Clip] = []
var _data: Data
var _clip := 0
var _time := 0.0
var _next_look := 0.0
var _acting := false
var _off_turns: Array[Quaternion] = [] # What is left of the difference, for each bone.
var _off_places := PackedVector3Array()
var _cost := 0.0

static var _shared: Dictionary = {} # Characters with the same clips share what was computed.


class Clip:
	extends RefCounted
	var name: StringName
	var animation: Animation
	var places := PackedInt32Array() # The track of each bone, or -1.
	var turns := PackedInt32Array()
	var speed := Vector3.ZERO
	var cycle := Transform3D.IDENTITY # How far one round of a loop moves the character.
	var loop := false


## All moments of all clips.
class Data:
	extends RefCounted
	var numbers := PackedFloat32Array()
	var scales := PackedFloat32Array()
	var clips := PackedInt32Array()
	var times := PackedFloat32Array()
	# The least and the most of each number in every BLOCK moments. Most blocks can be passed over by looking at these.
	var least := PackedFloat32Array()
	var greatest := PackedFloat32Array()


func _ready() -> void:
	process_physics_priority = -50 # Before the character moves.
	var why := _prepare()
	if why != "":
		push_error("BcMotion '%s': %s" % [name, why])
		set_physics_process(false)


## Plays one clip to its end, such as a strike or a jump, and then goes on by itself. False when there is no such clip.
func act(which: StringName) -> bool:
	for i in _clips.size():
		if _clips[i].name == which:
			_jump(i, 0.0)
			_acting = true
			return true
	return false


## For agent_state(), a line on screen or a log. cost tells how badly the best moment fits: a high number asks for more clips.
func describe() -> Dictionary:
	return {"clip": _clips[_clip].name if not _clips.is_empty() else &"", "time": _time, "acting": _acting, "cost": _cost, "moments": _data.clips.size() if _data else 0}


func _prepare() -> String:
	if not skeleton or not library:
		return "it needs a skeleton and a library with clips."
	for bone in [root_bone, left_foot, right_foot]:
		if skeleton.find_bone(bone) < 0:
			return "the skeleton has no bone '%s'." % bone
	forward = Vector3(forward.x, 0.0, forward.z).normalized()
	for which in library.get_animation_list():
		var clip := Clip.new()
		clip.name = which
		clip.animation = library.get_animation(which)
		clip.loop = clip.animation.loop_mode != Animation.LOOP_NONE
		clip.speed = on_the_spot.get(which, Vector3.ZERO)
		clip.places.resize(skeleton.get_bone_count())
		clip.places.fill(-1)
		clip.turns = clip.places.duplicate()
		for track in clip.animation.get_track_count():
			var path := clip.animation.track_get_path(track)
			var bone := skeleton.find_bone(path.get_concatenated_subnames())
			if bone < 0:
				continue
			if clip.animation.track_get_type(track) == Animation.TYPE_POSITION_3D:
				clip.places[bone] = track
			elif clip.animation.track_get_type(track) == Animation.TYPE_ROTATION_3D:
				clip.turns[bone] = track
		_clips.append(clip)
		if clip.loop:
			clip.cycle = _ground(clip, clip.animation.length, false) * _ground(clip, 0.0, false).affine_inverse()
	_off_turns.resize(skeleton.get_bone_count())
	_off_turns.fill(Quaternion.IDENTITY)
	_off_places.resize(skeleton.get_bone_count())
	var key := hash([library.get_instance_id(), root_bone, left_foot, right_foot, forward, on_the_spot, actions, skeleton.get_concatenated_bone_names()])
	var known: Data = _shared[key].get_ref() if _shared.has(key) else null
	_data = known if known else _measure()
	_shared[key] = weakref(_data)
	if _data.clips.is_empty():
		return "no clip is long enough: one that doesn't loop needs more than %s seconds." % SOON[-1]
	_clip = _data.clips[0]
	return ""


# The place and direction of the body on the ground is called "ground" here: a transform that only turns around y and moves
# over x and z. What is left of the hips after taking that away is the pose.

func _hips(clip: Clip, time: float) -> Transform3D:
	var bone := skeleton.find_bone(root_bone)
	return _above(bone) * _bone(clip, bone, time)


## Where the parent of a bone is at rest.
func _above(bone: int) -> Transform3D:
	var parent := skeleton.get_bone_parent(bone)
	return skeleton.get_bone_global_rest(parent) if parent >= 0 else Transform3D.IDENTITY


func _bone(clip: Clip, bone: int, time: float) -> Transform3D:
	var rest := skeleton.get_bone_rest(bone)
	if clip.turns[bone] >= 0:
		rest.basis = Basis(clip.animation.rotation_track_interpolate(clip.turns[bone], time))
	if clip.places[bone] >= 0:
		rest.origin = clip.animation.position_track_interpolate(clip.places[bone], time) * skeleton.motion_scale
	return rest


func _ground(clip: Clip, time: float, rounds := true) -> Transform3D:
	var length := clip.animation.length
	var done := Transform3D.IDENTITY
	if rounds and clip.loop:
		for i in floori(time / length):
			done = clip.cycle * done
	elif rounds:
		time = clampf(time, 0.0, length)
	var inside := fposmod(time, length) if rounds and clip.loop else time
	var hips := _hips(clip, inside)
	var ahead := hips.basis.orthonormalized() * skeleton.get_bone_global_rest(skeleton.find_bone(root_bone)).basis.orthonormalized().inverse() * forward
	var angle := atan2(ahead.x, ahead.z) - atan2(forward.x, forward.z)
	var place := Vector3(hips.origin.x, 0.0, hips.origin.z) + clip.speed * inside
	return done * Transform3D(Basis(Vector3.UP, angle), place)


## Where a bone is, seen from the ground under the body.
func _seen(clip: Clip, bone: int, time: float) -> Vector3:
	var inside := fposmod(time, clip.animation.length) if clip.loop else clampf(time, 0.0, clip.animation.length)
	var root := skeleton.find_bone(root_bone)
	var place := Transform3D.IDENTITY
	while bone >= 0 and bone != root:
		place = _bone(clip, bone, inside) * place
		bone = skeleton.get_bone_parent(bone)
	var on := _ground(clip, inside)
	on.origin -= clip.speed * inside
	return on.affine_inverse() * (_hips(clip, inside) * place.origin)


## One moment as numbers: the way ahead, where it looks then, the feet, their speed, and the speed of the body.
func _describe(clip: Clip, time: float) -> PackedFloat32Array:
	var found := PackedFloat32Array()
	var back := _ground(clip, time).affine_inverse()
	var looks := PackedFloat32Array()
	for soon in SOON:
		var there := back * _ground(clip, time + soon)
		found.append_array([there.origin.x, there.origin.z])
		var ahead := there.basis * forward
		looks.append_array([ahead.x, ahead.z])
	found.append_array(looks)
	const STEP := 1.0 / 60.0
	var before := maxf(time - STEP, 0.0) if not clip.loop else time - STEP + clip.animation.length
	var now := time if not clip.loop else time + clip.animation.length
	var moved := _ground(clip, before).affine_inverse() * _ground(clip, now)
	var speeds := PackedFloat32Array()
	for foot in [left_foot, right_foot]:
		var bone := skeleton.find_bone(foot)
		var here := _seen(clip, bone, time)
		found.append_array([here.x, here.y, here.z])
		# Over the ground: a foot that stands has no speed.
		var speed := (moved * here - _seen(clip, bone, before)) / maxf(now - before, STEP)
		speeds.append_array([speed.x, speed.y, speed.z])
	found.append_array(speeds)
	found.append_array([moved.origin.x / maxf(now - before, STEP), moved.origin.y, moved.origin.z / maxf(now - before, STEP)])
	return found


func _measure() -> Data:
	var data := Data.new()
	for i in _clips.size():
		var clip := _clips[i]
		if actions.has(clip.name):
			continue
		var last := clip.animation.length if clip.loop else clip.animation.length - SOON[-1]
		for k in ceili(last * RATE):
			data.clips.append(i)
			data.times.append(k / RATE)
			data.numbers.append_array(_describe(clip, k / RATE))
	var count := data.clips.size()
	data.scales.resize(FEATURES)
	if count == 0:
		return data
	for part in PARTS:
		var spread := 0.0
		for f in range(int(part.x), int(part.x + part.y)):
			var mean := 0.0
			for m in count:
				mean += data.numbers[m * FEATURES + f] / count
			for m in count:
				spread += (data.numbers[m * FEATURES + f] - mean) ** 2 / (count * part.y)
		for f in range(int(part.x), int(part.x + part.y)):
			data.scales[f] = part.z / maxf(sqrt(spread), 0.01)
	for i in data.numbers.size():
		data.numbers[i] *= data.scales[i % FEATURES]
	for first in range(0, count, BLOCK):
		for f in FEATURES:
			var low := INF
			var high := -INF
			for m in range(first, mini(first + BLOCK, count)):
				low = minf(low, data.numbers[m * FEATURES + f])
				high = maxf(high, data.numbers[m * FEATURES + f])
			data.least.append(low)
			data.greatest.append(high)
	return data


## What the best moment would look like: the way that is wanted, and the body as it is.
func _wanted() -> PackedFloat32Array:
	var found := _describe(_clips[_clip], _time)
	var into := skeleton.global_basis.inverse()
	var goal := into * Vector3(wish.x, 0.0, wish.z)
	var now := into * velocity
	var ahead := into * Vector3(look.x, 0.0, look.z) if look != Vector3.ZERO else goal
	var angle := forward.signed_angle_to(ahead, Vector3.UP) if ahead.length_squared() > 0.0001 else 0.0
	for i in SOON.size():
		var rest := exp(-quickness * SOON[i])
		var place := goal * SOON[i] + (now - goal) * (1.0 - rest) / quickness
		var there := forward.rotated(Vector3.UP, angle * (1.0 - rest))
		found[i * 2] = place.x
		found[i * 2 + 1] = place.z
		found[6 + i * 2] = there.x
		found[7 + i * 2] = there.z
	for f in FEATURES:
		found[f] *= _data.scales[f]
	return found


func _choose() -> void:
	var goal := _wanted()
	var numbers := _data.numbers
	# To go on is better than to jump, unless something else fits clearly better.
	var clip := _clips[_clip]
	var best := INF
	var chosen := -1
	if not actions.has(clip.name) and (clip.loop or _time < clip.animation.length - SOON[-1]):
		var own := _describe(clip, _time)
		best = 0.0
		for f in FEATURES:
			best += (own[f] * _data.scales[f] - goal[f]) ** 2
		_cost = best
		best = best * 0.9 - 0.01
	var least := _data.least
	var greatest := _data.greatest
	for first in range(0, _data.clips.size(), BLOCK):
		@warning_ignore("integer_division")
		var box := first / BLOCK * FEATURES
		var at_least := 0.0
		var f := 0
		while f < FEATURES and at_least < best:
			var off := maxf(maxf(least[box + f] - goal[f], goal[f] - greatest[box + f]), 0.0)
			at_least += off * off
			f += 1
		if at_least >= best:
			continue
		for m in range(first, mini(first + BLOCK, _data.clips.size())):
			var at := m * FEATURES
			var cost := 0.0
			f = 0
			while f < FEATURES and cost < best:
				var a := numbers[at + f] - goal[f]
				var b := numbers[at + f + 1] - goal[f + 1]
				var c := numbers[at + f + 2] - goal[f + 2]
				cost += a * a + b * b + c * c
				f += 3
			if cost < best:
				best = cost
				chosen = m
	if chosen >= 0:
		_cost = best
		if _data.clips[chosen] != _clip or absf(_data.times[chosen] - _time) > 0.15:
			_jump(_data.clips[chosen], _data.times[chosen])


## Goes on in another place, and remembers how the body differs from there, so that nothing is seen of it.
func _jump(clip: int, time: float) -> void:
	for bone in skeleton.get_bone_count():
		var then := _pose(_clips[clip], bone, time)
		_off_turns[bone] = (skeleton.get_bone_pose_rotation(bone) * then.basis.get_rotation_quaternion().inverse()).normalized()
		_off_places[bone] = skeleton.get_bone_pose_position(bone) - then.origin
	_clip = clip
	_time = time


func _pose(clip: Clip, bone: int, time: float) -> Transform3D:
	var inside := fposmod(time, clip.animation.length) if clip.loop else clampf(time, 0.0, clip.animation.length)
	if bone != skeleton.find_bone(root_bone):
		return _bone(clip, bone, inside)
	var on := _ground(clip, inside)
	on.origin -= clip.speed * inside
	return _above(bone).affine_inverse() * on.affine_inverse() * _hips(clip, inside)


func _physics_process(delta: float) -> void:
	var clip := _clips[_clip]
	if _acting and _time >= clip.animation.length - blend:
		_acting = false
		_next_look = 0.0
	_next_look -= delta
	if _next_look <= 0.0 and not _acting:
		_next_look = 0.1
		_choose()
		clip = _clips[_clip]
	var moved := _ground(clip, _time).affine_inverse() * _ground(clip, _time + delta)
	velocity = skeleton.global_basis * moved.origin / delta
	turn = moved.basis.get_euler().y / delta
	var ahead := look if look != Vector3.ZERO else wish
	ahead.y = 0.0
	if ahead.length_squared() > 0.01 and not _acting:
		turn += (skeleton.global_basis * forward).signed_angle_to(ahead, Vector3.UP) * turn_help
	_time += delta
	if clip.loop:
		_time = fposmod(_time, clip.animation.length)
	var left := exp(-delta * 4.0 / blend)
	for bone in skeleton.get_bone_count():
		_off_turns[bone] = Quaternion.IDENTITY.slerp(_off_turns[bone], left)
		_off_places[bone] *= left
		var pose := _pose(clip, bone, _time)
		skeleton.set_bone_pose_rotation(bone, _off_turns[bone] * pose.basis.get_rotation_quaternion())
		skeleton.set_bone_pose_position(bone, pose.origin + _off_places[bone])
