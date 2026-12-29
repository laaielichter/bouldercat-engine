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
## How much faster or slower a clip may play to reach the speed that is wished. 1: never. More than 1.3 looks hurried.
@export_range(1.0, 2.0) var hurry := 1.2
## Keeps feet that stand in their place, by bending the legs. The two bones above each foot must be the leg.
@export var plant_feet := true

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
var _rate := 1.0 # How fast the clip plays now, and how fast it should.
var _rate_goal := 1.0
var _off_turns := PackedVector3Array() # What is left of the difference, for each bone, as axis * angle, and how fast it changes.
var _off_places := PackedVector3Array()
var _off_turn_speeds := PackedVector3Array()
var _off_place_speeds := PackedVector3Array()
var _turns: Array[Quaternion] = [] # The pose, before the feet are planted.
var _places := PackedVector3Array()
var _last_turns: Array[Quaternion] = [] # The pose of one frame ago, and how long that frame was.
var _last_places := PackedVector3Array()
var _foot_off := PackedVector3Array([Vector3.ZERO, Vector3.ZERO]) # How far each foot is put from where the pose has it.
var _foot_was := PackedVector3Array([Vector3.ZERO, Vector3.ZERO, Vector3.ZERO, Vector3.ZERO]) # Each foot, and then its toes.
var _stepped := false
var _last_delta := 1.0 / 60.0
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


## All moments of all clips, in a tree: moments that look like each other stand together, so most can be passed over.
class Data:
	extends RefCounted
	var numbers := PackedFloat32Array()
	var scales := PackedFloat32Array()
	var clips := PackedInt32Array()
	var times := PackedFloat32Array()
	# The branches: which moments are in them, the first of the two branches in it or -1, and the least and the most of each number.
	var firsts := PackedInt32Array()
	var ends := PackedInt32Array()
	var calm := 0 # The moment that stands still the most, to begin with.
	var inside := PackedInt32Array()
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
	for list in [_off_turns, _off_places, _off_turn_speeds, _off_place_speeds]:
		list.resize(skeleton.get_bone_count())
	for bone in skeleton.get_bone_count():
		_turns.append(skeleton.get_bone_pose_rotation(bone))
		_places.append(skeleton.get_bone_pose_position(bone))
	_last_turns = _turns.duplicate()
	_last_places = _places.duplicate()
	_next_look = randf() * 0.1 # Not all characters in the same frame.
	var key := hash([library.get_instance_id(), root_bone, left_foot, right_foot, forward, on_the_spot, actions, skeleton.get_concatenated_bone_names()])
	var known: Data = _shared[key].get_ref() if _shared.has(key) else null
	_data = known if known else _measure()
	_shared[key] = weakref(_data)
	if _data.clips.is_empty():
		return "no clip is long enough: one that doesn't loop needs more than %s seconds." % SOON[-1]
	_clip = _data.clips[_data.calm]
	_time = _data.times[_data.calm]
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
	_plant(data)
	return data


## Puts the moments in a tree: every branch is split in two halves by the number that differs most in it.
func _plant(data: Data) -> void:
	var count := data.clips.size()
	var order := PackedInt32Array(range(count))
	data.firsts = [0]
	data.ends = [count]
	data.inside = [-1]
	var branch := 0
	while branch < data.firsts.size():
		var first := data.firsts[branch]
		var end := data.ends[branch]
		if end - first > BLOCK:
			# A sample is enough to see which number differs most.
			var widest := 0
			var most := -1.0
			@warning_ignore("integer_division")
			var stride := maxi((end - first) / 32, 1)
			for f in FEATURES:
				var low := INF
				var high := -INF
				for k in range(first, end, stride):
					var number := data.numbers[order[k] * FEATURES + f]
					low = minf(low, number)
					high = maxf(high, number)
				if high - low > most:
					most = high - low
					widest = f
			var sorted := PackedVector2Array()
			for k in range(first, end):
				sorted.append(Vector2(data.numbers[order[k] * FEATURES + widest], order[k]))
			sorted.sort()
			for k in sorted.size():
				order[first + k] = int(sorted[k].y)
			@warning_ignore("integer_division")
			var middle := (first + end) / 2
			data.inside[branch] = data.firsts.size()
			data.firsts.append_array([first, middle])
			data.ends.append_array([middle, end])
			data.inside.append_array([-1, -1])
		branch += 1
	var numbers := PackedFloat32Array()
	var clips := PackedInt32Array()
	var times := PackedFloat32Array()
	for m in order:
		numbers.append_array(data.numbers.slice(m * FEATURES, (m + 1) * FEATURES))
		clips.append(data.clips[m])
		times.append(data.times[m])
	data.numbers = numbers
	data.clips = clips
	data.times = times
	var calmest := INF
	for m in count:
		var moves := 0.0
		for f in [0, 1, 2, 3, 4, 5, 18, 19, 20, 21, 22, 23]:
			moves += absf(numbers[m * FEATURES + f])
		if moves < calmest:
			calmest = moves
			data.calm = m
	data.least.resize(data.firsts.size() * FEATURES)
	data.greatest.resize(data.firsts.size() * FEATURES)
	for at in range(data.firsts.size() - 1, -1, -1): # The smallest branches come last.
		var box := at * FEATURES
		var half := data.inside[at] * FEATURES
		for f in FEATURES:
			var low := INF
			var high := -INF
			if half >= 0:
				low = minf(data.least[half + f], data.least[half + FEATURES + f])
				high = maxf(data.greatest[half + f], data.greatest[half + FEATURES + f])
			else:
				for m in range(data.firsts[at], data.ends[at]):
					low = minf(low, numbers[m * FEATURES + f])
					high = maxf(high, numbers[m * FEATURES + f])
			data.least[box + f] = low
			data.greatest[box + f] = high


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
	# The most promising branch first; what lies further away than the best so far is passed over.
	var open: Array[Vector2] = [Vector2.ZERO] # The least a branch can cost, and its number.
	while not open.is_empty():
		var next: Vector2 = open.pop_back()
		if next.x >= best:
			continue
		var branch := int(next.y)
		var half := _data.inside[branch]
		if half >= 0:
			var a := Vector2(_at_least(half, goal, best), half)
			var b := Vector2(_at_least(half + 1, goal, best), half + 1)
			open.append(a if a.x > b.x else b)
			open.append(b if a.x > b.x else a)
			continue
		for m in range(_data.firsts[branch], _data.ends[branch]):
			var at := m * FEATURES
			var cost := 0.0
			var f := 0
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


## The least that a moment in this branch can cost. Stops counting at limit.
func _at_least(branch: int, goal: PackedFloat32Array, limit: float) -> float:
	var least := _data.least
	var greatest := _data.greatest
	var box := branch * FEATURES
	var sum := 0.0
	for f in FEATURES:
		var number := goal[f]
		var off := least[box + f] - number
		if off <= 0.0:
			off = number - greatest[box + f]
			if off <= 0.0:
				continue
		sum += off * off
		if sum >= limit:
			break
	return sum


## Goes on in another place, and remembers how the body differs from there, so that nothing is seen of it.
func _jump(clip: int, time: float) -> void:
	for bone in skeleton.get_bone_count():
		var then := _pose(_clips[clip], bone, time)
		var before := _pose(_clips[clip], bone, time - _last_delta)
		_off_turns[bone] = _axis(_turns[bone] * then.basis.get_rotation_quaternion().inverse())
		_off_places[bone] = _places[bone] - then.origin
		# Also how fast the bones move, or a leg that swings would stand still at once.
		var was := _axis(_last_turns[bone] * before.basis.get_rotation_quaternion().inverse())
		_off_turn_speeds[bone] = ((_off_turns[bone] - was) / _last_delta).limit_length(20.0)
		_off_place_speeds[bone] = (_off_places[bone] - (_last_places[bone] - before.origin)) / _last_delta
	_clip = clip
	_time = time


## A turn as axis * angle, by the short way.
func _axis(of: Quaternion) -> Vector3:
	of = of.normalized()
	if of.w < 0.0:
		of = -of
	return of.get_axis() * of.get_angle() if of.w < 0.9999999 else Vector3.ZERO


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
		_rate_goal = _hurry()
	if _acting:
		_rate_goal = 1.0
	_rate = move_toward(_rate, _rate_goal, delta)
	var ran := delta * _rate
	var moved := _ground(clip, _time).affine_inverse() * _ground(clip, _time + ran)
	velocity = skeleton.global_basis * moved.origin / delta
	turn = moved.basis.get_euler().y / delta
	var ahead := look if look != Vector3.ZERO else wish
	ahead.y = 0.0
	if ahead.length_squared() > 0.01 and not _acting:
		turn += (skeleton.global_basis * forward).signed_angle_to(ahead, Vector3.UP) * turn_help
	_time += ran
	if clip.loop:
		_time = fposmod(_time, clip.animation.length)
	# The difference goes away like a door with a good spring: without a jolt at the beginning or the end.
	var stiff := 5.0 / blend
	var left := exp(-stiff * delta)
	for bone in skeleton.get_bone_count():
		_last_turns[bone] = _turns[bone]
		_last_places[bone] = _places[bone]
		var turn_push := _off_turn_speeds[bone] + _off_turns[bone] * stiff
		_off_turns[bone] = (_off_turns[bone] + turn_push * delta) * left
		_off_turn_speeds[bone] = (_off_turn_speeds[bone] - turn_push * stiff * delta) * left
		var place_push := _off_place_speeds[bone] + _off_places[bone] * stiff
		_off_places[bone] = (_off_places[bone] + place_push * delta) * left
		_off_place_speeds[bone] = (_off_place_speeds[bone] - place_push * stiff * delta) * left
		var pose := _pose(clip, bone, _time)
		var off := _off_turns[bone]
		var angle := off.length()
		var turned := pose.basis.get_rotation_quaternion()
		_turns[bone] = Quaternion(off / angle, angle) * turned if angle > 0.00001 else turned
		_places[bone] = pose.origin + _off_places[bone]
		skeleton.set_bone_pose_rotation(bone, _turns[bone])
		skeleton.set_bone_pose_position(bone, _places[bone])
	if plant_feet:
		_plant_feet(clip, moved, ran, delta)
	_last_delta = delta


## A foot has to go over the ground as it does in the clip. Blending, turn_help and hurry make it go otherwise. That difference
## is collected here, and given back while the foot is in the air, where nobody sees it.
func _plant_feet(clip: Clip, moved: Transform3D, ran: float, delta: float) -> void:
	var into := skeleton.global_basis.inverse()
	var back := Transform3D(Basis(Vector3.UP, turn * delta), into * velocity * delta).affine_inverse()
	for side in 2:
		var foot := skeleton.find_bone(left_foot if side == 0 else right_foot)
		var toes := skeleton.get_bone_children(foot)
		# What stands is the heel or the toes: the one that moves least in the clip.
		var least := INF
		var should := Vector3.ZERO
		var goes := Vector3.ZERO
		for part in 1 if toes.is_empty() else 2:
			var bone := foot if part == 0 else toes[0]
			var here := skeleton.get_bone_global_pose(bone).origin
			var step := _seen(clip, bone, _time) - moved.affine_inverse() * _seen(clip, bone, _time - ran)
			step.y = 0.0
			if step.length() < least:
				least = step.length()
				should = step
				goes = here - back * _foot_was[side + part * 2]
			_foot_was[side + part * 2] = here
		if not _stepped:
			continue
		var off := back.basis * _foot_off[side] * exp(-8.0 * least) + should - goes
		off.y = 0.0
		_foot_off[side] = off.limit_length(0.25)
		_reach(foot, skeleton.get_bone_global_pose(foot).origin + _foot_off[side])
	_stepped = true


## Bends the leg so that the foot comes at a place, and keeps the foot flat as it was.
func _reach(foot: int, to: Vector3) -> void:
	var shin := skeleton.get_bone_parent(foot)
	var thigh := skeleton.get_bone_parent(shin) if shin >= 0 else -1
	if thigh < 0:
		return
	var a := skeleton.get_bone_global_pose(thigh)
	var b := skeleton.get_bone_global_pose(shin)
	var c := skeleton.get_bone_global_pose(foot)
	var upper := a.origin.distance_to(b.origin)
	var lower := b.origin.distance_to(c.origin)
	var far := clampf(a.origin.distance_to(to), absf(upper - lower) + 0.001, maxf((upper + lower) * 0.999, a.origin.distance_to(c.origin)))
	var axis := (b.origin - a.origin).cross(c.origin - b.origin)
	axis = axis.normalized() if axis.length() > upper * lower * 0.01 else Vector3.UP.cross(forward)
	var knee := (a.origin - b.origin).angle_to(c.origin - b.origin)
	var wanted := acos(clampf((upper * upper + lower * lower - far * far) / (2.0 * upper * lower), -1.0, 1.0))
	var bend := Quaternion(axis, knee - wanted)
	var end := b.origin + bend * (c.origin - b.origin)
	var aim := Quaternion((end - a.origin).normalized(), (to - a.origin).normalized())
	var parent := skeleton.get_bone_parent(thigh)
	var above := skeleton.get_bone_global_pose(parent).basis.get_rotation_quaternion() if parent >= 0 else Quaternion.IDENTITY
	var thigh_turn := aim * a.basis.get_rotation_quaternion()
	var shin_turn := aim * bend * b.basis.get_rotation_quaternion()
	skeleton.set_bone_pose_rotation(thigh, above.inverse() * thigh_turn)
	skeleton.set_bone_pose_rotation(shin, thigh_turn.inverse() * shin_turn)
	skeleton.set_bone_pose_rotation(foot, shin_turn.inverse() * c.basis.get_rotation_quaternion())


## How fast the clip should play to come nearer to the speed that is wished.
func _hurry() -> float:
	var wished := Vector2(wish.x, wish.z).length()
	var clip := _clips[_clip]
	var way := (_ground(clip, _time).affine_inverse() * _ground(clip, _time + SOON[-1])).origin.length() / SOON[-1]
	return clampf(wished / way, 1.0 / hurry, hurry) if wished > 0.1 and way > 0.1 else 1.0
