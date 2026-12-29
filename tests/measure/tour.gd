extends Node
## Measures many settings in one run of a game, each along the same route, in turns. measure.py adds it as an autoload.
## The variable TOUR names a file with {"out", "settle", "seconds", "rounds", "steps"}. Results are saved after every step.

const EFFECTS := {"ssao": "ssao_enabled", "ssil": "ssil_enabled", "ssr": "ssr_enabled", "sdfgi": "sdfgi_enabled", "fog": "volumetric_fog_enabled", "glow": "glow_enabled"}

var tour: Dictionary
var results: Array = []
var order: Array = []
var step: Dictionary
var number := -1
var clock := 0.0
var last := 0
var frames := PackedFloat32Array()
var gpu := PackedFloat32Array()
var shown := PackedFloat32Array()
var world: Environment
var usual := {}
var load_group: MultiMeshInstance3D
var dlss: Object
var usual_target := 0
var weight: MeshInstance3D


func _ready() -> void:
	if not OS.has_environment("TOUR"):
		queue_free()
		return
	tour = JSON.parse_string(FileAccess.get_file_as_string(OS.get_environment("TOUR")))
	process_priority = 1000
	Engine.max_fps = 0
	OS.low_processor_usage_mode = false
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_DISABLED)
	if Engine.has_singleton("BouldercatDLSS"):
		dlss = Engine.get_singleton("BouldercatDLSS")
		usual_target = dlss.get_target_fps()
	RenderingServer.viewport_set_measure_render_time(get_viewport().get_viewport_rid(), true)
	# Round 0 builds the shaders and doesn't count. Every second round goes the other way.
	for i in int(tour.rounds) + 1:
		var round_steps: Array = tour.steps.duplicate()
		if i % 2:
			round_steps.reverse()
		for one: Dictionary in round_steps:
			order.append([i, one])
	await get_tree().process_frame
	await get_tree().process_frame
	for node in get_tree().root.find_children("*", "WorldEnvironment", true, false):
		world = node.environment
	if world:
		world.volumetric_fog_density = 0.003 # Thin, so that the rest stays in view.
		for key: String in EFFECTS:
			usual[key] = world.get(EFFECTS[key])
	await _come_forward()
	_next()


# NVIDIA makes no extra frames for a window that isn't in front, and Windows doesn't always let a program put itself there.
# Then a person has to click it, once.
func _come_forward() -> void:
	DisplayServer.window_move_to_foreground()
	if not dlss or not tour.steps.any(func(one: Dictionary) -> bool: return int(one.get("framegen", 0)) > 0):
		return
	dlss.set_mode(2)
	dlss.set_framegen(1)
	var until := Time.get_ticks_msec() + 60000
	await get_tree().create_timer(3.0).timeout
	while "foreground" in dlss.get_framegen_reason() and Time.get_ticks_msec() < until:
		print("TOUR click the window of the game, it has to be in front")
		await get_tree().create_timer(5.0).timeout


func _next() -> void:
	number += 1
	if number >= order.size():
		print("TOUR DONE")
		get_tree().quit()
		return
	step = order[number][1]
	clock = 0.0
	frames.clear()
	gpu.clear()
	shown.clear()
	var view := get_viewport()
	view.msaa_3d = int(step.get("msaa", 0)) as Viewport.MSAA
	view.use_taa = bool(step.get("taa", false))
	view.scaling_3d_mode = int(step.get("scaling", 0)) as Viewport.Scaling3DMode
	view.scaling_3d_scale = float(step.get("scale", 1.0))
	if world:
		for key: String in EFFECTS:
			world.set(EFFECTS[key], bool(step.get(key, usual[key])))
	if Engine.has_singleton("BouldercatRays"):
		Engine.get_singleton("BouldercatRays").set_enabled(bool(step.get("rays", false)))
	if dlss:
		dlss.set_mode(int(step.get("dlss", 0)))
		dlss.set_framegen(int(step.get("framegen", 0)))
		dlss.set_reflex(1 if int(step.get("framegen", 0)) else 0)
		dlss.set_model(int(step.get("model", 0)))
		# Extra frames need the limit of the engine. At the limit of the driver NVIDIA shows none of them.
		dlss.set_target_fps(usual_target if step.has("framegen") else 0)
	for node in get_tree().root.find_children("*", "CanvasLayer", true, false):
		if node.get("style") != null:
			node.set("style", int(step.get("style", 0)))
	for node in get_tree().current_scene.get_children():
		if node is Node3D and node is not Camera3D and node is not Light3D:
			node.visible = not step.has("spheres") # Then only the spheres are drawn.
	_load(int(step.get("spheres", 0)))
	_weigh(int(step.get("weight", 0)))
	last = 0


# Spheres of 40,000 small triangles each, all in view, so that the triangles are the work and not the pixels.
func _load(count: int) -> void:
	if load_group:
		load_group.queue_free()
		load_group = null
	if count == 0:
		return
	var ball := SphereMesh.new()
	ball.radial_segments = 200
	ball.rings = 99
	load_group = MultiMeshInstance3D.new()
	load_group.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	load_group.multimesh = MultiMesh.new()
	load_group.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	load_group.multimesh.mesh = ball
	load_group.multimesh.instance_count = count
	var side := ceili(sqrt(count))
	for i in count:
		@warning_ignore("integer_division")
		var place := Vector2(i % side + 0.5, i / side + 0.5) / side - Vector2(0.5, 0.5)
		load_group.multimesh.set_instance_transform(i, Transform3D(Basis().scaled(Vector3.ONE * 24.0 / side), Vector3(place.x * 40.0, place.y * 22.0, -20.0)))
	get_viewport().get_camera_3d().add_child(load_group)


# Costly pixels in front of the camera that change nothing in the picture, so that the number of pixels decides the speed.
func _weigh(turns: int) -> void:
	if weight:
		weight.queue_free()
		weight = null
	if turns == 0:
		return
	var shader := Shader.new()
	shader.code = """shader_type spatial;
render_mode unshaded, cull_disabled, depth_draw_never, depth_test_disabled, shadows_disabled;
uniform int turns = 100;
void vertex() { POSITION = vec4(VERTEX.xy * 2.0, 1.0, 1.0); }
void fragment() {
	float sum = UV.x + TIME * 0.0001;
	for (int i = 0; i < turns; i++) {
		sum = fract(sin(sum * 12.9898 + float(i)) * 43758.5453);
	}
	ALBEDO = vec3(sum);
	ALPHA = 0.000001 * sum;
}
"""
	var material := ShaderMaterial.new()
	material.shader = shader
	material.set_shader_parameter("turns", turns)
	material.render_priority = 100
	weight = MeshInstance3D.new()
	weight.mesh = QuadMesh.new()
	weight.material_override = material
	weight.extra_cull_margin = 10000.0
	weight.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	get_viewport().get_camera_3d().add_child(weight)


func _process(_delta: float) -> void:
	if number < 0 or number >= order.size():
		return
	var now := Time.get_ticks_usec()
	var elapsed := (now - last) / 1000.0 if last else 0.0
	last = now
	clock += elapsed / 1000.0
	var settle := float(tour.settle)
	var seconds := float(tour.seconds) if order[number][0] else 1.0
	for node in get_tree().get_nodes_in_group("agent"):
		if node.has_method("agent_bench") and not step.has("spheres"):
			node.agent_bench(clampf((clock - settle) / seconds, 0.0, 1.0))
	if clock < settle or elapsed == 0.0:
		return
	frames.append(elapsed)
	gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(get_viewport().get_viewport_rid()))
	if dlss:
		shown.append(dlss.get_presented_fps())
	if clock >= settle + seconds:
		_save()
		_next()


func _middle(values: PackedFloat32Array, part := 0.5) -> float:
	if values.is_empty():
		return 0.0
	var sorted := values.duplicate()
	sorted.sort()
	return snappedf(sorted[mini(sorted.size() - 1, int(sorted.size() * part))], 0.001)


func _save() -> void:
	var total := 0.0
	for one in frames:
		total += one
	var view := get_viewport()
	var row := {"name": step.name, "round": order[number][0], "fps": snappedf(1000.0 * frames.size() / total, 0.1), "frame_ms_median": _middle(frames), "frame_ms_p99": _middle(frames, 0.99),
		"gpu_ms": _middle(gpu), "triangles": Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME), "draw_calls": Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME),
		"video_mb": snappedf(Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / 1048576.0, 1.0), "size": [get_window().size.x, get_window().size.y], "focused": DisplayServer.window_is_focused()}
	if dlss:
		row.merge({"dlss": dlss.get_mode(), "dlss_scale": dlss.get_scale(), "framegen": dlss.get_framegen(), "framegen_max": dlss.framegen_max(), "fps_shown": _middle(shown), "framegen_reason": dlss.get_framegen_reason() if dlss.has_method("get_framegen_reason") else "", "message": dlss.get_message()})
	results.append(row)
	print("TOUR ", JSON.stringify(row))
	if order[number][0] == 0:
		view.get_texture().get_image().save_png(str(tour.out) + "_" + str(step.name) + ".png")
	var file := FileAccess.open(str(tour.out) + ".json", FileAccess.WRITE)
	file.store_string(JSON.stringify({"gpu": RenderingServer.get_video_adapter_name(), "version": Engine.get_version_info().string, "rows": results}, " "))
	file.close()
