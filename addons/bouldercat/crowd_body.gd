class_name BcCrowdBody
extends RefCounted
## Makes one mesh and one picture with the movements of all bones out of a model with a skeleton, so that a BcCrowd can draw
## thousands of it at once. BcCrowd.dress() uses this.

const RATE := 30.0 # Moments per second.
const MOST_CLIPS := 4
const LARGEST_TEXTURE := 1024

var mesh: ArrayMesh
## The same with fewer triangles. Empty when it can't be made simpler.
var far_mesh: ArrayMesh
var material: ShaderMaterial
## How much space the model takes in all its movements.
var box := AABB()
## From slow to fast.
var speeds := PackedFloat32Array()
## Meters that a figure goes in each clip, and seconds that it takes.
var strides := PackedFloat32Array()
var lengths := PackedFloat32Array()

var _model: Node3D
var _to_crowd := Transform3D.IDENTITY # From the model to a figure that looks to -z.
var _binds: Array[Bind] = []
var _bind_of := {}
var _arrays := []
var _layers: Array[Image] = []
var _layer_of := {}


## What a vertex can follow: a bone, or a part of the model that doesn't move.
class Bind:
	extends RefCounted
	var skeleton: Skeleton3D
	var bone := -1
	var pose := Transform3D.IDENTITY # From the mesh to the bone.
	var box := AABB()
	var is_used := false


## The model has to be in the game, because its clips are played here. clips: names and speeds in m/s.
static func make(model: Node3D, clips: Dictionary, forward := Vector3.BACK) -> BcCrowdBody:
	var made := BcCrowdBody.new()
	made._model = model
	made._to_crowd = Transform3D(Basis(Vector3.UP, forward.signed_angle_to(Vector3.FORWARD, Vector3.UP)), Vector3.ZERO)
	made._arrays.resize(Mesh.ARRAY_MAX)
	for entry: Array in [[Mesh.ARRAY_VERTEX, PackedVector3Array()], [Mesh.ARRAY_NORMAL, PackedVector3Array()], [Mesh.ARRAY_COLOR, PackedColorArray()], [Mesh.ARRAY_TEX_UV, PackedVector2Array()], [Mesh.ARRAY_TEX_UV2, PackedVector2Array()], [Mesh.ARRAY_CUSTOM0, PackedFloat32Array()], [Mesh.ARRAY_CUSTOM1, PackedFloat32Array()], [Mesh.ARRAY_INDEX, PackedInt32Array()]]:
		made._arrays[entry[0]] = entry[1]
	var parts: Array[Node] = model.find_children("*", "MeshInstance3D", true, false)
	if model is MeshInstance3D:
		parts.push_front(model)
	for part: MeshInstance3D in parts:
		if part.mesh and part.visible:
			made._add_mesh(part)
	if made._arrays[Mesh.ARRAY_INDEX].is_empty():
		push_error("BcCrowd: %s has no mesh with triangles." % model.name)
		return null
	if not made._add_clips(clips):
		return null
	made._finish()
	made._model = null
	made._binds.clear()
	made._bind_of.clear()
	return made


## How many meters a figure goes in one round of its movement at this speed. The shader works it out in the same way.
func stride_at(speed: float) -> float:
	for i in range(1, speeds.size()):
		if speed <= speeds[i]:
			return lerpf(strides[i - 1], strides[i], clampf((speed - speeds[i - 1]) / (speeds[i] - speeds[i - 1]), 0.0, 1.0))
	return strides[-1]


## From a node in the model to the model.
func _place_in_model(node: Node) -> Transform3D:
	var place := Transform3D.IDENTITY
	while node and node != _model:
		if node is Node3D:
			place = (node as Node3D).transform * place
		node = node.get_parent()
	return place


func _bind(skeleton: Skeleton3D, bone: int, pose: Transform3D) -> int:
	var key := [skeleton, bone, pose]
	if not _bind_of.has(key):
		var bind := Bind.new()
		bind.skeleton = skeleton
		bind.bone = bone
		bind.pose = pose
		_bind_of[key] = _binds.size()
		_binds.append(bind)
	return _bind_of[key]


func _add_mesh(part: MeshInstance3D) -> void:
	var skeleton := part.get_node_or_null(part.skeleton) as Skeleton3D
	var skin := part.skin
	var binds := PackedInt32Array()
	if skeleton and _has_bones(part.mesh):
		if not skin:
			skin = skeleton.create_skin_from_rest_transforms()
		for i in skin.get_bind_count():
			var bone := skeleton.find_bone(skin.get_bind_name(i)) if skin.get_bind_name(i) else skin.get_bind_bone(i)
			binds.append(_bind(skeleton, maxi(bone, 0), skin.get_bind_pose(i)))
	else:
		# Something without bones of its own: a hat on a bone, or a part that doesn't move.
		var held := part.get_parent()
		var pose := part.transform
		while held and held != _model and not held is BoneAttachment3D:
			if held is Node3D:
				pose = (held as Node3D).transform * pose
			held = held.get_parent()
		if held is BoneAttachment3D and held.get_parent() is Skeleton3D:
			var on := held.get_parent() as Skeleton3D
			binds.append(_bind(on, on.find_bone((held as BoneAttachment3D).bone_name), pose))
		else:
			binds.append(_bind(null, -1, _place_in_model(part)))
	for surface in part.mesh.get_surface_count():
		if part.mesh is ArrayMesh and (part.mesh as ArrayMesh).surface_get_primitive_type(surface) != Mesh.PRIMITIVE_TRIANGLES:
			continue
		_add_surface(part.mesh.surface_get_arrays(surface), part.get_active_material(surface), binds)


func _has_bones(of: Mesh) -> bool:
	return of is ArrayMesh and of.get_surface_count() > 0 and (of as ArrayMesh).surface_get_format(0) & Mesh.ARRAY_FORMAT_BONES != 0


func _add_surface(from: Array, look: Material, binds: PackedInt32Array) -> void:
	var points: PackedVector3Array = from[Mesh.ARRAY_VERTEX]
	var first: int = _arrays[Mesh.ARRAY_VERTEX].size()
	var plain := look as BaseMaterial3D
	var color := plain.albedo_color.srgb_to_linear() if plain else Color.WHITE
	var layer := Vector2(_layer(plain.albedo_texture if plain else null), 0.0)
	var own: Variant = from[Mesh.ARRAY_COLOR] if plain and plain.vertex_color_use_as_albedo else null
	var uv: Variant = from[Mesh.ARRAY_TEX_UV]
	var bones: Variant = from[Mesh.ARRAY_BONES]
	var weights: Variant = from[Mesh.ARRAY_WEIGHTS]
	@warning_ignore("integer_division")
	var each: int = bones.size() / points.size() if bones else 0 # 4 or 8. The first four count.
	for i in points.size():
		var tint := color
		if own:
			var painted: Color = own[i]
			tint *= painted.srgb_to_linear() if plain.vertex_color_is_srgb else painted
		_arrays[Mesh.ARRAY_COLOR].append(Color(tint, 1.0)) # BcCrowd keeps something else in the alpha.
		_arrays[Mesh.ARRAY_TEX_UV].append(uv[i] * Vector2(plain.uv1_scale.x, plain.uv1_scale.y) + Vector2(plain.uv1_offset.x, plain.uv1_offset.y) if uv and plain else Vector2.ZERO)
		_arrays[Mesh.ARRAY_TEX_UV2].append(layer)
		var sum := 0.0
		for k in mini(each, 4):
			sum += weights[i * each + k]
		for k in 4:
			var weight: float = (1.0 if k == 0 else 0.0) if sum <= 0.0 else weights[i * each + k] / sum
			var bind := binds[bones[i * each + k]] if sum > 0.0 and weight > 0.0 else binds[0]
			_arrays[Mesh.ARRAY_CUSTOM0].append(bind)
			_arrays[Mesh.ARRAY_CUSTOM1].append(weight)
			if weight > 0.0:
				var used := _binds[bind]
				used.box = used.box.expand(points[i]) if used.is_used else AABB(points[i], Vector3.ZERO)
				used.is_used = true
	_arrays[Mesh.ARRAY_VERTEX].append_array(points)
	_arrays[Mesh.ARRAY_NORMAL].append_array(from[Mesh.ARRAY_NORMAL])
	if from[Mesh.ARRAY_INDEX]:
		for index: int in from[Mesh.ARRAY_INDEX]:
			_arrays[Mesh.ARRAY_INDEX].append(first + index)
	else:
		_arrays[Mesh.ARRAY_INDEX].append_array(range(first, first + points.size()))


func _layer(texture: Texture2D) -> int:
	if not _layer_of.has(texture):
		var picture := texture.get_image() if texture else null
		if picture and picture.is_compressed() and picture.decompress() != OK:
			picture = null
		if not picture:
			picture = Image.create_empty(4, 4, false, Image.FORMAT_RGBA8)
			picture.fill(Color.WHITE)
		_layer_of[texture] = _layers.size()
		_layers.append(picture)
	return _layer_of[texture]


func _add_clips(clips: Dictionary) -> bool:
	var player: AnimationPlayer = null
	for node: AnimationPlayer in _model.find_children("*", "AnimationPlayer", true, false):
		if not player or node.get_animation_list().size() > player.get_animation_list().size():
			player = node
	var names := clips.keys()
	names.sort_custom(func(a: StringName, b: StringName) -> bool: return clips[a] < clips[b])
	if not player or names.is_empty() or names.size() > MOST_CLIPS:
		push_error("BcCrowd: dress() needs a model with an AnimationPlayer, and one to four clips.")
		return false
	var rows: Array[PackedFloat32Array] = []
	var firsts := PackedFloat32Array()
	var steps := PackedFloat32Array()
	var places := {null: _to_crowd}
	for bind in _binds:
		if bind.skeleton:
			places[bind.skeleton] = _to_crowd * _place_in_model(bind.skeleton)
	var is_first := true
	for name: StringName in names:
		if not player.has_animation(name):
			push_error("BcCrowd: the model has no clip \"%s\". It has: %s" % [name, ", ".join(player.get_animation_list())])
			return false
		if speeds and is_equal_approx(speeds[-1], clips[name]):
			push_error("BcCrowd: two clips have the same speed, %s m/s." % clips[name])
			return false
		var length := maxf(player.get_animation(name).length, 0.01)
		var count := maxi(1, roundi(length * RATE))
		for node: Variant in places:
			if node:
				(node as Skeleton3D).reset_bone_poses()
		player.play(name)
		var moments: Array[Array] = []
		for i in count + 1:
			# Not quite to the end, because a clip that loops is at its beginning there.
			player.seek(minf(length * i / count, length - 0.0001), true)
			var moment: Array[Transform3D] = []
			for bind in _binds:
				var place: Transform3D = places[bind.skeleton]
				moment.append(place * bind.skeleton.get_bone_global_pose(bind.bone) * bind.pose if bind.skeleton else place * bind.pose)
			moments.append(moment)
		player.stop()
		# A clip that walks away has to stay on the spot here: the crowd moves the figure.
		var drift := Vector3.ZERO
		var used := 0
		for k in _binds.size():
			if _binds[k].is_used and _binds[k].skeleton:
				var middle := _binds[k].box.get_center()
				drift += moments[-1][k] * middle - moments[0][k] * middle
				used += 1
		drift = Vector3(drift.x, 0.0, drift.z) / maxi(used, 1)
		firsts.append(rows.size())
		steps.append(count)
		speeds.append(clips[name])
		lengths.append(length)
		strides.append(clips[name] * length)
		for i in moments.size():
			var row := PackedFloat32Array()
			for k in _binds.size():
				var pose: Transform3D = moments[i][k]
				pose.origin -= drift * i / count
				for line in 3:
					row.append_array([pose.basis.x[line], pose.basis.y[line], pose.basis.z[line], pose.origin[line]])
				if _binds[k].is_used:
					var space := pose * _binds[k].box
					box = space if is_first else box.merge(space)
					is_first = false
			rows.append(row)
	if speeds[0] <= 0.0 and strides.size() > 1:
		strides[0] = strides[1] # Standing has no length, so slow steps are as long as those of walking.
	elif strides[0] <= 0.0:
		strides[0] = 1.0
	var data := PackedFloat32Array()
	for row in rows:
		data.append_array(row)
	var picture := Image.create_from_data(_binds.size() * 3, rows.size(), false, Image.FORMAT_RGBAF, data.to_byte_array())
	material = ShaderMaterial.new()
	material.shader = preload("res://addons/bouldercat/crowd_body.gdshader")
	material.set_shader_parameter(&"poses", ImageTexture.create_from_image(picture))
	material.set_shader_parameter(&"clips", speeds.size())
	for entry: Array in [[&"clip_first", firsts], [&"clip_steps", steps], [&"clip_speed", speeds], [&"clip_stride", strides]]:
		var four: PackedFloat32Array = entry[1].duplicate()
		four.resize(4)
		material.set_shader_parameter(entry[0], Vector4(four[0], four[1], four[2], four[3]))
	return true


func _finish() -> void:
	const FORMAT := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT | Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM1_SHIFT
	mesh = ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, _arrays, [], {}, FORMAT)
	mesh.custom_aabb = box
	var simpler := ImporterMesh.new()
	simpler.add_surface(Mesh.PRIMITIVE_TRIANGLES, _arrays, [], {}, null, "", FORMAT)
	simpler.generate_lods(60.0, 0.0, [])
	var count := simpler.get_surface_lod_count(0)
	if count > 0:
		# The first with less than a tenth of the triangles, or the simplest one.
		var fewer := PackedInt32Array()
		for i in count:
			fewer = simpler.get_surface_lod_indices(0, i)
			if fewer.size() * 10 < _arrays[Mesh.ARRAY_INDEX].size():
				break
		var arrays := simpler.get_surface_arrays(0)
		arrays[Mesh.ARRAY_INDEX] = fewer
		far_mesh = ArrayMesh.new()
		far_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, FORMAT)
		far_mesh.custom_aabb = box
	# All textures in one, each with the same size.
	var size := Vector2i(4, 4)
	for layer in _layers:
		size = size.max(layer.get_size())
	size = size.min(Vector2i(LARGEST_TEXTURE, LARGEST_TEXTURE))
	for layer in _layers:
		layer.clear_mipmaps()
		layer.convert(Image.FORMAT_RGBA8)
		layer.resize(size.x, size.y, Image.INTERPOLATE_LANCZOS if layer.get_size() != size else Image.INTERPOLATE_NEAREST)
		layer.generate_mipmaps()
	var textures := Texture2DArray.new()
	textures.create_from_images(_layers)
	material.set_shader_parameter(&"albedo_textures", textures)
	_arrays = []
	_layers.clear()
	_layer_of.clear()
