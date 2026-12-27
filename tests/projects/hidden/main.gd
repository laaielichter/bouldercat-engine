extends Node3D
## Much behind walls, for the switches "hidden" and "hidden_depth": the picture has to be the same with and without them.
## Separate objects, groups (also turned and scaled), shaders that move vertices with and without saying how far, things that
## come out from behind a wall, a camera that turns and jumps, and a second view. The same at every start.

const MOVING := """shader_type spatial;
%s
void vertex() {
	VERTEX.x += sin(TIME * 3.0 + float(INSTANCE_ID)) * 1.5;
}
void fragment() {
	ALBEDO = vec3(0.9, 0.5, 0.1);
}
"""

var camera := Camera3D.new()
var second := Camera3D.new()
var movers: Array[Node3D] = []
var materials := {} # Per color, so the engine can draw objects together.
var frame := 0


func _ready() -> void:
	seed(11)
	var sun := DirectionalLight3D.new()
	sun.rotation = Vector3(-0.8, 0.5, 0.0)
	sun.shadow_enabled = true
	add_child(sun)
	var world := WorldEnvironment.new()
	world.environment = Environment.new()
	world.environment.background_mode = Environment.BG_COLOR
	world.environment.background_color = Color(0.6, 0.75, 0.9)
	world.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	world.environment.ambient_light_color = Color(0.5, 0.55, 0.6)
	add_child(world)
	_object(BoxMesh.new(), Vector3(0, -0.5, 0), Color(0.4, 0.4, 0.4)).scale = Vector3(400, 1, 400)

	# Walls in rings around the camera, with openings.
	for ring in 3:
		for i in 14:
			var angle := i * TAU / 14.0 + ring * 0.2
			var radius := 14.0 + ring * 22.0
			var wall := _object(BoxMesh.new(), Vector3(cos(angle) * radius, 3.0 + ring * 2.0, sin(angle) * radius), Color(0.7, 0.6 - ring * 0.1, 0.5))
			wall.rotation.y = -angle
			wall.scale = Vector3(1.0, 7.0 + ring * 4.0, TAU * radius / 14.0 * 0.8)

	var ball := SphereMesh.new()
	for i in 500:
		_object(ball, _place(), Color.from_hsv(i % 5 / 5.0, 0.7, 0.9))
	for i in 12:
		movers.append(_object(ball, Vector3(), Color(1, 0, 1)))

	var stone := StandardMaterial3D.new()
	stone.albedo_color = Color(0.3, 0.5, 0.3)
	_group(TorusMesh.new(), 900, stone, Transform3D())
	_group(TorusMesh.new(), 300, stone, Transform3D(Basis(Vector3(1, 1, 0).normalized(), 0.3).scaled(Vector3(0.4, 0.7, 0.4)), Vector3(0, 2, 0)))
	_group(ball, 300, _moving("uniform float bc_vertex_margin = 1.6;"), Transform3D())
	_group(ball, 300, _moving(""), Transform3D())
	_group(ball, 300, _moving(""), Transform3D()).custom_aabb = AABB(Vector3(-90, -4, -90), Vector3(180, 16, 180))
	for i in 60:
		var moving := _object(ball, _place(), Color.WHITE)
		moving.material_override = _moving("uniform float bc_vertex_margin = 1.6;" if i % 2 == 0 else "")

	camera.far = 500.0
	add_child(camera)
	camera.make_current()
	var view := SubViewport.new()
	view.size = Vector2i(320, 200)
	view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(view)
	view.add_child(second)
	var shown := TextureRect.new()
	shown.texture = view.get_texture()
	add_child(shown)


func _physics_process(_delta: float) -> void:
	frame += 1
	camera.rotation.y = frame * 0.03
	camera.position = Vector3(sin(frame * 0.02) * 5.0, 2.0, cos(frame * 0.02) * 5.0)
	if frame % 20 >= 10: # Jumps to the other side of the first ring of walls, and back.
		camera.position += Vector3(25, 3, 0)
	second.position = Vector3(-20, 12, frame * 0.1)
	second.rotation = Vector3(-0.3, -frame * 0.05, 0)
	for i in movers.size():
		var angle := frame * 0.04 + i * TAU / movers.size()
		movers[i].position = Vector3(cos(angle) * (8.0 + i % 3 * 12.0), 1.5, sin(angle) * (8.0 + i % 3 * 12.0))


func _place() -> Vector3:
	return Vector3(randf_range(-80, 80), randf_range(0, 5), randf_range(-80, 80))


func _moving(margin: String) -> ShaderMaterial:
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = MOVING % margin
	return material


func _object(mesh: Mesh, place: Vector3, color: Color) -> MeshInstance3D:
	var object := MeshInstance3D.new()
	object.mesh = mesh
	if not materials.has(color):
		materials[color] = StandardMaterial3D.new()
		materials[color].albedo_color = color
	object.material_override = materials[color]
	object.position = place
	add_child(object)
	return object


func _group(mesh: Mesh, count: int, material: Material, place: Transform3D) -> MultiMeshInstance3D:
	var group := MultiMeshInstance3D.new()
	group.multimesh = MultiMesh.new()
	group.multimesh.transform_format = MultiMesh.TRANSFORM_3D
	group.multimesh.mesh = mesh
	group.multimesh.instance_count = count
	for i in count:
		group.multimesh.set_instance_transform(i, Transform3D(Basis(Vector3.UP, randf() * TAU).scaled(Vector3.ONE * randf_range(0.5, 1.5)), _place()))
	group.material_override = material
	group.transform = place
	add_child(group)
	return group
