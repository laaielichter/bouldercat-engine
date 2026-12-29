extends RefCounted

const FILE := """HIERARCHY
ROOT Hips
{
	OFFSET 0 0 0
	CHANNELS 6 Xposition Yposition Zposition Yrotation Xrotation Zrotation
	JOINT Leg
	{
		OFFSET 10 0 0
		CHANNELS 3 Zrotation Xrotation Yrotation
		JOINT mixamo:Foot
		{
			OFFSET 0 -90 0
			CHANNELS 3 Zrotation Xrotation Yrotation
			End Site
			{
				OFFSET 0 -5 10
			}
		}
	}
}
MOTION
Frames: 3
Frame Time: 0.5
0 90 0 0 0 0 0 0 0 0 0 0
0 90 50 90 0 0 0 90 0 0 0 0
0 90 100 90 0 0 90 90 0 0 0 0
"""


func test_reading_a_file(t) -> void:
	var file := BcBvh.parse(FILE)
	t.eq([file.bones, file.parents, file.frames, file.step], [PackedStringArray(["Hips", "Leg", "mixamo_Foot"]), PackedInt32Array([-1, 0, 1]), 3, 0.5])
	var main: Node3D = await t.scene("res://main.tscn")
	var skeleton := file.skeleton()
	main.add_child(skeleton)
	t.near(skeleton.get_bone_global_rest(2).origin.y, 0.0, 0.001, "at rest it stands on the ground")
	var clip := file.clip()
	t.near(clip.length, 1.0, 0.001)
	# The same turns made by hand, in the order of the file.
	for time: float in [0.0, 0.5, 1.0]:
		for track in clip.get_track_count():
			var bone := skeleton.find_bone(clip.track_get_path(track).get_concatenated_subnames())
			if clip.track_get_type(track) == Animation.TYPE_POSITION_3D:
				skeleton.set_bone_pose_position(bone, clip.position_track_interpolate(track, time))
			else:
				skeleton.set_bone_pose_rotation(bone, clip.rotation_track_interpolate(track, time))
		var hips := Transform3D(Basis(Vector3.UP, PI / 2 if time > 0.0 else 0.0), Vector3(0, 0.9, time))
		var leg := Basis(Vector3.BACK, PI / 2 if time == 1.0 else 0.0) * Basis(Vector3.RIGHT, PI / 2 if time > 0.0 else 0.0)
		var foot := hips * (Vector3(0.1, 0, 0) + leg * Vector3(0, -0.9, 0))
		t.near(skeleton.get_bone_global_pose(2).origin.distance_to(foot), 0.0, 0.001, "at %s s" % time)
	t.near(file.clip(1, 2).length, 0.5, 0.001, "a part")


func test_what_is_wrong_with_a_file(t) -> void:
	for wrong: Array in [["nothing", "no BVH"], [FILE.replace("Frames: 3", "Frames: 4"), "3 of the 4 frames"], [FILE.replace("0 90 50 90", "90"), "line 25"], [FILE.replace("Zposition", "Wposition"), "unknown channel"], [FILE.replace("Frame Time: 0.5", "Frame Time: 0"), "no frames"]]:
		var why := BcBvh.new()._read(wrong[0])
		t.ok(wrong[1] in why, why)
