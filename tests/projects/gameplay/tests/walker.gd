extends RefCounted
## A made up body with clips for the tests of BcMotion: the feet are put on the ground, and the legs follow.

const LEG := 0.48


static func skeleton() -> Skeleton3D:
	var made := Skeleton3D.new()
	for bone: Array in [["Hips", -1, Vector3(0, 0.92, 0)], ["LeftUpLeg", 0, Vector3(0.1, 0, 0)], ["LeftLeg", 1, Vector3(0, -LEG, 0)], ["LeftFoot", 2, Vector3(0, -LEG, 0)], ["RightUpLeg", 0, Vector3(-0.1, 0, 0)], ["RightLeg", 4, Vector3(0, -LEG, 0)], ["RightFoot", 5, Vector3(0, -LEG, 0)], ["Chest", 0, Vector3(0, 0.35, 0)]]:
		var i := made.add_bone(bone[0])
		made.set_bone_parent(i, bone[1])
		made.set_bone_rest(i, Transform3D(Basis.IDENTITY, bone[2]))
	made.reset_bone_poses()
	return made


## speed(time) in m/s and bend, how much it turns in radians per second. The body looks to +z.
static func clip(length: float, speed: Callable, bend: float, loop: bool) -> Animation:
	const STEPS := 60.0
	var made := Animation.new()
	made.length = length
	made.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	var tracks := {}
	for bone in ["Hips", "LeftUpLeg", "LeftLeg", "RightUpLeg", "RightLeg"]:
		tracks[bone] = made.add_track(Animation.TYPE_ROTATION_3D)
		made.track_set_path(tracks[bone], "Skeleton:" + bone)
	var hips := made.add_track(Animation.TYPE_POSITION_3D)
	made.track_set_path(hips, "Skeleton:Hips")
	# The way of the body, longer than the clip on both sides, because feet stand where the body was or will be.
	var way: Array[Transform3D] = []
	var here := Transform3D.IDENTITY
	var margin := 60
	for i in margin:
		here = here * Transform3D(Basis(Vector3.UP, -bend / STEPS), Vector3.ZERO)
		here.origin -= here.basis.z * float(speed.call(0.0)) / STEPS
	for i in int(length * STEPS) + margin * 2 + 1:
		way.append(here)
		here.origin += here.basis.z * float(speed.call(clampf((i - margin) / STEPS, 0.0, length))) / STEPS
		here = here * Transform3D(Basis(Vector3.UP, bend / STEPS), Vector3.ZERO)
	for i in int(length * STEPS) + 1:
		var body := way[i + margin]
		var time := i / STEPS
		made.position_track_insert_key(hips, time, body.origin + Vector3(0, 0.92, 0))
		made.rotation_track_insert_key(tracks.Hips, time, body.basis.get_rotation_quaternion())
		for side: String in ["Left", "Right"]:
			# One step in half a second: half of a round it stands, half of it moves. A round takes a second.
			var out := Vector3(0.1 if side == "Left" else -0.1, 0, 0)
			var step := (i + (0 if side == "Left" else 30)) % 60
			var phase := step / STEPS
			var begin := i + margin - step
			var stand := way[clampi(begin + 15, 0, way.size() - 1)] * out # It stands where the body is halfway.
			var foot := stand
			if phase > 0.5:
				var next := way[clampi(begin + 75, 0, way.size() - 1)] * out
				var part := smoothstep(0.5, 1.0, phase)
				foot = stand.lerp(next, part) + Vector3(0, sin((phase - 0.5) * TAU) * minf(0.12, stand.distance_to(next)), 0)
			var from := body.origin + Vector3(0, 0.92, 0) + body.basis * out
			var to := body.basis.inverse() * (foot - from)
			var far := minf(to.length(), LEG * 1.999)
			var knee := to.normalized() * far * 0.5 + (Vector3(0, 0, 1) - to.normalized() * to.normalized().z).normalized() * sqrt(LEG * LEG - far * far * 0.25)
			var upper := Quaternion(Vector3.DOWN, knee.normalized())
			made.rotation_track_insert_key(tracks[side + "UpLeg"], time, upper)
			made.rotation_track_insert_key(tracks[side + "Leg"], time, upper.inverse() * Quaternion(Vector3.DOWN, (to.normalized() * far - knee).normalized()))
	return made


static func clips() -> AnimationLibrary:
	var made := AnimationLibrary.new()
	made.add_animation("stand", clip(2.0, func(_t: float) -> float: return 0.0, 0.0, true))
	made.add_animation("walk", clip(2.0, func(_t: float) -> float: return 1.0, 0.0, true))
	made.add_animation("run", clip(2.0, func(_t: float) -> float: return 1.8, 0.0, true))
	made.add_animation("start", clip(3.0, func(t: float) -> float: return smoothstep(0.3, 1.0, t), 0.0, false))
	made.add_animation("stop", clip(3.0, func(t: float) -> float: return 1.0 - smoothstep(0.6, 1.3, t), 0.0, false))
	made.add_animation("faster", clip(3.0, func(t: float) -> float: return 1.0 + 0.8 * smoothstep(0.5, 1.2, t), 0.0, false))
	made.add_animation("slower", clip(3.0, func(t: float) -> float: return 1.8 - 0.8 * smoothstep(0.5, 1.2, t), 0.0, false))
	made.add_animation("left", clip(3.0, func(_t: float) -> float: return 1.0, 1.2, false))
	made.add_animation("right", clip(3.0, func(_t: float) -> float: return 1.0, -1.2, false))
	made.add_animation("wave", clip(0.8, func(_t: float) -> float: return 0.0, 0.0, false))
	return made
