extends Node3D
## A scene that touches what the engine changes: MultiMeshes with near and far shapes, rocks without a shader of their own,
## hills, soft sun shadows, windows, lamps, and a camera that turns. The same at every start.

const TREES := 12000
const ROCKS := 4000

var camera := Camera3D.new()
var turning: Node3D


func _ready() -> void:
	seed(7)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.7, 0.6, 0.0)
	sun.shadow_enabled = true
	sun.light_angular_distance = 0.5
	sun.directional_shadow_max_distance = 250.0
	add_child(sun)
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	world.environment.background_color = Color(0.6, 0.75, 0.9)
	world.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world.environment.ambient_light_color = Color(0.5, 0.55, 0.6)
	add_child(world)
	_box(Vector3(0, -0.5, 0), Vector3(800, 1, 800), Color(0.35, 0.4, 0.25))
	for i in 6:
		_box(Vector3(cos(i * 1.1) * 70.0, 4, sin(i * 1.1) * 70.0), Vector3(14, 8 + i * 3, 10), Color(0.6, 0.5, 0.45))

	var places: Array[Transform3D] = []
	for i in TREES:
		places.append(Transform3D(Basis(Vector3.UP, randf() * TAU).scaled(Vector3.ONE * randf_range(0.7, 1.4)), Vector3(randf_range(-250, 250), 0, randf_range(-250, 250))))
	var near_shape := CylinderMesh.new()
	near_shape.top_radius = 0.0
	near_shape.bottom_radius = 1.6
	near_shape.height = 7.0
	near_shape.radial_segments = 24
	near_shape.rings = 6
	var far_shape := near_shape.duplicate() as CylinderMesh
	far_shape.radial_segments = 5
	far_shape.rings = 0
	_group(near_shape, places, _tree_material(0.0, 60.0, Color(0.2, 0.42, 0.15)), 3.5)
	_group(far_shape, places, _tree_material(60.0, 300.0, Color(0.2, 0.42, 0.15)), 3.5)

	var stones: Array[Transform3D] = []
	for i in ROCKS:
		stones.append(Transform3D(Basis(Vector3.UP, randf() * TAU).scaled(Vector3.ONE * randf_range(0.3, 1.2)), Vector3(randf_range(-200, 200), 0.2, randf_range(-200, 200))))
	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.5, 0.5, 0.5)
	_group(SphereMesh.new(), stones, stone, 0.0)

	var glass := StandardMaterial3D.new()
	glass.albedo_color = Color(0.6, 0.8, 0.9, 0.25)
	glass.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA_DEPTH_PRE_PASS
	var pane := MeshInstance3D.new()
	pane.mesh = QuadMesh.new()
	(pane.mesh as QuadMesh).size = Vector2(3, 2)
	pane.material_override = glass
	pane.position = Vector3(1.0, 0.0, -3.0)
	camera.add_child(pane)

	for i in 4:
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(i * 8 - 12, 2, -14)
		lamp.omni_range = 9.0
		lamp.light_energy = float(i) # The first one gives no light.
		lamp.shadow_enabled = i == 2
		add_child(lamp)

	turning = _box(Vector3(4, 3, -12), Vector3(6, 0.3, 0.6), Color(0.8, 0.2, 0.2))
	camera.position = Vector3(0, 5, 0)
	camera.far = 600.0
	add_child(camera)
	camera.make_current()
	_choose()


# Only the settings for this measurement. HEAVY adds effects that cost the graphics card much.
func _choose() -> void:
	add_to_group("agent")
	if OS.get_environment("HEAVY") == "1":
		for child in get_children():
			if child is WorldEnvironment:
				child.environment.ssao_enabled = true
				child.environment.ssil_enabled = true
				child.environment.sdfgi_enabled = true
				child.environment.volumetric_fog_enabled = true
				child.environment.volumetric_fog_density = 0.003
	if Engine.has_singleton("BouldercatDLSS"):
		var dlss := Engine.get_singleton("BouldercatDLSS")
		if OS.has_environment("DLSS"):
			dlss.set_mode(OS.get_environment("DLSS").to_int())
			dlss.set_framegen(OS.get_environment("FRAMEGEN").to_int())
			dlss.set_reflex(1 if OS.get_environment("FRAMEGEN").to_int() else 0)
	if OS.has_environment("TARGET"):
		get_node("/root/Adapt").set("target_fps", OS.get_environment("TARGET").to_int())


var noted := false
var fps_real: Array = []
var fps_shown: Array = []


# The same route in every run, whatever the frame rate.
func agent_bench(progress: float) -> void:
	camera.rotation.y = progress * TAU
	camera.position = Vector3(progress * 60.0 - 30.0, 5.0, progress * 30.0 - 15.0)
	turning.rotation.y = progress * 40.0
	var dlss: Object = Engine.get_singleton("BouldercatDLSS") if Engine.has_singleton("BouldercatDLSS") else null
	if dlss and progress > 0.2:
		fps_real.append(dlss.get_real_fps())
		fps_shown.append(dlss.get_presented_fps())
	if progress < 0.9 or noted or not OS.has_environment("NOTE"):
		return
	noted = true
	fps_real.sort()
	fps_shown.sort()
	var note := {"scale": get_viewport().scaling_3d_scale, "screen": [DisplayServer.screen_get_size().x, DisplayServer.screen_get_size().y], "refresh": DisplayServer.screen_get_refresh_rate()}
	if dlss:
		note.merge({"can_dlss": dlss.can_dlss(), "can_framegen": dlss.can_framegen(), "can_reflex": dlss.can_reflex(), "mode": dlss.get_mode(), "dlss_scale": dlss.get_scale(), "framegen": dlss.get_framegen(), "message": dlss.get_message()})
		if not fps_real.is_empty():
			note.merge({"fps_real": fps_real[fps_real.size() / 2], "fps_shown": fps_shown[fps_shown.size() / 2]})
	if Engine.has_singleton("BouldercatUpscaler"):
		var up := Engine.get_singleton("BouldercatUpscaler")
		note.merge({"upscaler": up.get_kind(), "upscaler_version": up.get_version(), "upscaler_message": up.get_message()})
	var file := FileAccess.open(OS.get_environment("NOTE") + ".json", FileAccess.WRITE)
	file.store_string(JSON.stringify(note, " "))
	file.close()
	get_viewport().get_texture().get_image().save_png(OS.get_environment("NOTE") + ".png")


func _tree_material(begin: float, end: float, color: Color) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = load("res://tree.gdshader")
	material.set_shader_parameter("bc_range_begin", begin)
	material.set_shader_parameter("bc_range_end", end)
	material.set_shader_parameter("color", color)
	return material


func _group(mesh: Mesh, places: Array[Transform3D], material: Material, height: float) -> void:
	var group := MultiMeshInstance3D.new()
	group.multimesh = MultiMesh.new()
	group.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	group.multimesh.mesh = mesh
	group.multimesh.instance_count = places.size()
	for i in places.size():
		group.multimesh.set_instance_transform(i, places[i].translated_local(Vector3(0, height, 0)))
	group.material_override = material
	add_child(group)


func _box(place: Vector3, size: Vector3, color: Color) -> Node3D:
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	(box.mesh as BoxMesh).size = size
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	box.material_override = material
	box.position = place
	add_child(box)
	return box
