extends RefCounted

const Walker := preload("res://tests/walker.gd")

var body: Node3D
var motion: BcMotion


func character(t, library: AnimationLibrary, change := Callable()) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	body = Node3D.new()
	var skeleton: Skeleton3D = Walker.skeleton()
	body.add_child(skeleton)
	motion = BcMotion.new()
	motion.skeleton = skeleton
	motion.library = library
	motion.actions = ["wave"]
	if change.is_valid():
		change.call(motion)
	body.add_child(motion)
	main.add_child(body)


## Walks for some frames. Gives how far the lowest foot slid over the ground, and the largest turn of a bone in one frame.
func go(t, frames: int) -> Vector2:
	var skeleton := motion.skeleton
	var slid := 0.0
	var most := 0.0
	for i in frames:
		var feet: Array[Vector3] = []
		for foot in [3, 6]:
			feet.append(skeleton.global_transform * skeleton.get_bone_global_pose(foot).origin)
		var before: Array[Quaternion] = []
		for bone in 7:
			before.append(skeleton.get_bone_pose_rotation(bone))
		await t.frames(1)
		body.position += motion.velocity / 60.0
		body.rotation.y += motion.turn / 60.0
		var low := 0 if feet[0].y < feet[1].y else 1
		var now := skeleton.global_transform * skeleton.get_bone_global_pose([3, 6][low]).origin
		slid += Vector2(now.x - feet[low].x, now.z - feet[low].z).length()
		for bone in 7:
			most = maxf(most, before[bone].angle_to(skeleton.get_bone_pose_rotation(bone)))
	return Vector2(slid, most)


func test_it_does_what_is_wished(t) -> void:
	await character(t, Walker.clips())
	await go(t, 60)
	t.eq(motion.describe().clip, &"stand")
	t.near(motion.velocity.length(), 0.0, 0.01)
	motion.wish = Vector3(0, 0, 1)
	var walked := await go(t, 240)
	t.near(motion.velocity.z, 1.0, 0.1, "it walks")
	t.ok(body.position.z > 2.5, "%.2f m" % body.position.z)
	t.ok(walked.x < body.position.z * 0.2, "the feet slid %.2f m of %.2f" % [walked.x, body.position.z])
	t.ok(walked.y < 0.3, "no bone jumps: %.2f" % walked.y)
	motion.wish = Vector3(0, 0, 1.8)
	await go(t, 180)
	t.near(motion.velocity.z, 1.8, 0.15, "it runs")
	motion.wish = Vector3(1, 0, 0)
	await go(t, 300)
	t.ok(motion.velocity.normalized().dot(Vector3.RIGHT) > 0.95, "it turned: %s" % motion.velocity)
	motion.wish = Vector3.ZERO
	await go(t, 200)
	t.near(motion.velocity.length(), 0.0, 0.05, "it stopped")
	t.ok(motion.act("wave") and not motion.act("nothing"), "an action")
	await go(t, 10)
	t.eq([motion.describe().clip, motion.describe().acting], [&"wave", true])
	await go(t, 60)
	t.ok(motion.describe().clip != &"wave" and not motion.describe().acting, "and on by itself")


func test_feet_stay_where_they_stand(t) -> void:
	# Turning by turn_help and playing faster both make feet slide, unless they are planted.
	var slid: Array[float] = []
	for plant in [false, true]:
		await character(t, Walker.clips(), func(one: BcMotion) -> void: one.plant_feet = plant)
		motion.wish = Vector3(0, 0, 2.1)
		await go(t, 180)
		t.near(motion.velocity.z, 2.1, 0.1, "faster than the fastest clip")
		motion.wish = Vector3(0.7, 0, 0.7)
		var walked := await go(t, 180)
		t.ok(walked.y < 0.4, "no bone jumps: %.2f" % walked.y)
		slid.append(walked.x)
	t.ok(slid[1] < slid[0] * 0.6, "the feet slid %.2f m, and %.2f planted" % [slid[0], slid[1]])


func test_clips_on_the_spot(t) -> void:
	# The same walk, but the hips stay above the origin.
	var walk: Animation = Walker.clip(2.0, func(_t: float) -> float: return 1.0, 0.0, true)
	var track := walk.find_track("Skeleton:Hips", Animation.TYPE_POSITION_3D)
	for key in walk.track_get_key_count(track):
		walk.track_set_key_value(track, key, Vector3(0, 0.92, 0))
	var library := AnimationLibrary.new()
	library.add_animation("walk", walk)
	await character(t, library, func(one: BcMotion) -> void: one.on_the_spot = {"walk": Vector3(0, 0, 1)})
	motion.wish = Vector3(0, 0, 1)
	var walked := await go(t, 170)
	t.near(motion.velocity.z, 1.0, 0.01)
	t.ok(walked.x < 0.4, "the feet slid %.2f m of %.2f" % [walked.x, body.position.z])
	t.near(motion.skeleton.get_bone_global_pose(0).origin.z, 0.0, 0.01, "the hips stay above the character")


func test_it_finds_the_best_moment(t) -> void:
	await character(t, Walker.clips())
	motion.set_physics_process(false)
	var data := motion._data
	for i in 50:
		motion._clip = data.clips[i * 7]
		motion._time = data.times[i * 7]
		motion.wish = Vector3(sin(i * 0.7), 0, cos(i * 1.1)) * 1.8
		motion.velocity = Vector3(cos(i * 0.3), 0, 1)
		var goal := motion._wanted()
		var best := INF
		for m in data.clips.size():
			var cost := 0.0
			for f in BcMotion.FEATURES:
				cost += (data.numbers[m * BcMotion.FEATURES + f] - goal[f]) ** 2
			best = minf(best, cost)
		motion._choose()
		var found: float = motion.describe().cost
		t.ok(found >= best - 0.001 and (found <= best + 0.001 or found * 0.9 - 0.01 <= best + 0.001), "the best, or going on: %f and %f" % [found, best])
