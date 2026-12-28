extends RefCounted

const Walker := preload("res://tests/walker.gd")


## The made up body of walker.gd with a box around every bone, half of them in another color, and a hat on a bone.
func model() -> PackedScene:
	var root := Node3D.new()
	var skeleton := Walker.skeleton()
	skeleton.name = "Skeleton"
	root.add_child(skeleton)
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var bones := PackedInt32Array()
	var weights := PackedFloat32Array()
	var indices := PackedInt32Array()
	for bone in skeleton.get_bone_count():
		var sphere := SphereMesh.new()
		sphere.radius = 0.1
		sphere.height = 0.45
		sphere.radial_segments = 24
		sphere.rings = 12
		var own := sphere.get_mesh_arrays()
		var place := skeleton.get_bone_global_rest(bone)
		var next := maxi(0, skeleton.get_bone_parent(bone))
		for index: int in own[Mesh.ARRAY_INDEX]:
			indices.append(index + points.size())
		for point: Vector3 in own[Mesh.ARRAY_VERTEX]:
			points.append(place * (point - Vector3(0, 0.2, 0)))
			bones.append_array([bone, next, 0, 0])
			var part := clampf(0.5 + point.y * 2.0, 0.0, 1.0) * 0.5 # The upper end follows its parent too.
			weights.append_array([1.0 - part, part, 0.0, 0.0])
		normals.append_array(own[Mesh.ARRAY_NORMAL])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_BONES] = bones
	arrays[Mesh.ARRAY_WEIGHTS] = weights
	arrays[Mesh.ARRAY_INDEX] = indices
	var body := MeshInstance3D.new()
	body.name = "Body"
	body.mesh = ArrayMesh.new()
	(body.mesh as ArrayMesh).add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var look := StandardMaterial3D.new()
	look.albedo_color = Color(0.8, 0.3, 0.2)
	body.mesh.surface_set_material(0, look)
	skeleton.add_child(body)
	body.skeleton = NodePath("..")
	var held := BoneAttachment3D.new()
	held.name = "Head"
	skeleton.add_child(held)
	held.bone_name = "Chest"
	var hat := MeshInstance3D.new()
	hat.name = "Hat"
	hat.mesh = BoxMesh.new()
	hat.mesh.size = Vector3(0.25, 0.1, 0.4)
	hat.position = Vector3(0, 0.3, 0.05)
	held.add_child(hat)
	var player := AnimationPlayer.new()
	player.name = "Player"
	player.add_animation_library("", Walker.clips())
	root.add_child(player)
	for node: Node in root.find_children("*", "", true, false):
		node.owner = root
	var scene := PackedScene.new()
	scene.pack(root)
	root.free()
	return scene


## Where a vertex is, worked out as the shader does it.
func shown(body: BcCrowdBody, arrays: Array, poses: Image, row: int, i: int) -> Vector3:
	var sum := Vector3.ZERO
	var point: Vector3 = arrays[Mesh.ARRAY_VERTEX][i]
	for k in 4:
		var weight: float = arrays[Mesh.ARRAY_CUSTOM1][i * 4 + k]
		var bone := int(arrays[Mesh.ARRAY_CUSTOM0][i * 4 + k])
		for line in 3:
			var one := poses.get_pixel(bone * 3 + line, row)
			sum[line] += (one.r * point.x + one.g * point.y + one.b * point.z + one.a) * weight
	return sum


func test_the_picture_has_the_movements_of_the_bones(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var worn: Node3D = model().instantiate()
	main.add_child(worn)
	var body := BcCrowdBody.make(worn, {"run": 1.8, "stand": 0.0, "walk": 1.0})
	t.ok(body != null)
	t.eq(Array(body.speeds).map(func(speed: float) -> float: return snappedf(speed, 0.01)), [0.0, 1.0, 1.8])
	t.near(body.stride_at(1.0), 2.0, 0.001)
	t.near(body.stride_at(1.4), 2.8, 0.001)
	var arrays := body.mesh.surface_get_arrays(0)
	var poses: Image = (body.material.get_shader_parameter(&"poses") as Texture2D).get_image()
	var skeleton: Skeleton3D = worn.get_node("Skeleton")
	var player: AnimationPlayer = worn.get_node("Player")
	var first: Vector4 = body.material.get_shader_parameter(&"clip_first")
	player.play("walk")
	var worst := 0.0
	var own := (worn.get_node("Skeleton/Body") as MeshInstance3D).mesh.surface_get_arrays(0)
	var count: int = own[Mesh.ARRAY_VERTEX].size()
	for step in [0, 7, 31, 45]:
		player.seek(step / 30.0, true)
		for i in range(0, count, 37):
			var real := Vector3.ZERO
			for k in 4:
				var bone: int = own[Mesh.ARRAY_BONES][i * 4 + k]
				real += skeleton.get_bone_global_pose(bone) * skeleton.get_bone_global_rest(bone).affine_inverse() * own[Mesh.ARRAY_VERTEX][i] * own[Mesh.ARRAY_WEIGHTS][i * 4 + k]
			# The figures look to -z, and stay on the spot: the clip goes 1 m each second.
			real = Vector3(-real.x, real.y, -(real.z - step / 30.0))
			worst = maxf(worst, shown(body, arrays, poses, int(first.y) + step, i).distance_to(real))
	t.ok(worst < 0.01, "up to %.4f m beside the skeleton" % worst)
	var hat := shown(body, arrays, poses, int(first.x), arrays[Mesh.ARRAY_VERTEX].size() - 1)
	t.near(hat.y, 0.92 + 0.35 + 0.3, 0.06, "the hat is on the head")
	t.ok(body.box.size.y > 1.4 and body.box.size.y < 2.2 and body.box.position.y > -0.5, "%s" % body.box)
	if body.far_mesh:
		t.ok(body.far_mesh.surface_get_arrays(0)[Mesh.ARRAY_INDEX].size() < arrays[Mesh.ARRAY_INDEX].size() / 2, "far away it has fewer triangles")
	worn.free()


func test_feet_stand_still_in_a_crowd(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var camera := Camera3D.new()
	main.add_child(camera)
	var made := BcCrowd.new()
	made.count = 300
	made.area = Rect2(-60, -60, 120, 120)
	made.goals = [Vector3(-50, 0, 0), Vector3(50, 0, 0)]
	made.speed = 1.0
	made.far_from = 30.0
	made.dress(model(), {"stand": 0.0, "walk": 1.0, "run": 1.8})
	main.add_child(made)
	await t.frames(120)
	t.eq(made.alive(), 300)
	var body := made._body
	var poses: Image = (body.material.get_shader_parameter(&"poses") as Texture2D).get_image()
	var first: Vector4 = body.material.get_shader_parameter(&"clip_first")
	# The ankle of the left foot, bone 3, as a mesh with one vertex.
	var ankle := []
	ankle.resize(Mesh.ARRAY_MAX)
	ankle[Mesh.ARRAY_VERTEX] = [Vector3(0.1, -0.04, 0)]
	ankle[Mesh.ARRAY_CUSTOM0] = [3, 0, 0, 0]
	ankle[Mesh.ARRAY_CUSTOM1] = [1.0, 0.0, 0.0, 0.0]
	var before := shown(body, ankle, poses, int(first.y) + 3, 0)
	var after := shown(body, ankle, poses, int(first.y) + 12, 0)
	t.near(after.z - before.z, 0.3, 0.02, "a foot that stands goes back as fast as the figure goes forward")
	for group in made._groups:
		t.eq(group.drawn + group.far_drawn, group.places.size())
		if group.far_node:
			for i in group.drawn:
				t.ok(Vector2(group.buffer[i * 20 + 3], group.buffer[i * 20 + 11]).length() < 32.0)
	made.take(5)
	t.eq(made.alive(), 299)


