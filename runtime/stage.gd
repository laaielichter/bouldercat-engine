extends Node
## Makes a picture possible of a scene that has no camera of its own, such as one enemy or one model. In 3D: light, a floor and a
## camera that takes every picture from another side. In 2D: a camera that has it in the middle.

const FIELD := 32.0 # Degrees from the bottom to the top of the picture. Little, so that things keep their real shape.
const FLOOR_UP_TO := 40.0 # Something wider than this many meters is a place, and has a ground of its own.

var _camera: Camera3D
var _all := AABB()
var _from := 32.0 # Degrees from the front, to the right.


## What the picture is made with, in words, or nothing when the scene does it itself.
func begin(scene: Node) -> String:
	if scene == null or scene.get_viewport().get_camera_3d() != null or scene.get_viewport().get_camera_2d() != null:
		return ""
	_from = scene.get_meta(&"seen_from", _from)
	var boxes: Array[AABB] = []
	var areas: Array[Rect2] = []
	var there := {}
	_collect(scene, boxes, areas, there)
	if not boxes.is_empty():
		_all = boxes.reduce(func(a: AABB, b: AABB) -> AABB: return a.merge(b))
		get_tree().root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED # The whole picture is for this one thing.
		_light(there)
		return "a camera%s of the tool, because the scene has none" % ("" if "light" in there else " and light")
	if areas.is_empty():
		return ""
	var area: Rect2 = areas.reduce(func(a: Rect2, b: Rect2) -> Rect2: return a.merge(b))
	var screen := scene.get_viewport().get_visible_rect()
	if screen.encloses(area) or area.size.x > screen.size.x * 0.6 or area.size.y > screen.size.y * 0.6:
		return "" # A level is seen without a camera.
	var camera := Camera2D.new()
	camera.position = area.get_center()
	camera.zoom = Vector2.ONE * clampf(minf(screen.size.x / maxf(area.size.x, 1.0), screen.size.y / maxf(area.size.y, 1.0)) * 0.5, 0.05, 8.0)
	add_child(camera)
	camera.make_current()
	return "a camera of the tool, because the scene has none; %.1f times as large as in the game" % camera.zoom.x


func _collect(node: Node, boxes: Array[AABB], areas: Array[Rect2], there: Dictionary) -> void:
	if node is Node3D and not node.visible or node is CanvasItem and not node.visible:
		return
	if node is Light3D:
		there["light"] = true
	elif node is WorldEnvironment:
		there["sky"] = true
	elif node is GeometryInstance3D and not (node is GPUParticles3D or node is CPUParticles3D):
		var box: AABB = node.global_transform * node.get_aabb()
		if box.is_finite() and box.size != Vector3.ZERO:
			boxes.append(box)
	elif node is Node2D:
		var area := Rect2()
		if node is Sprite2D:
			area = node.get_rect()
		elif node is AnimatedSprite2D and node.sprite_frames and node.sprite_frames.has_animation(node.animation):
			var picture: Texture2D = node.sprite_frames.get_frame_texture(node.animation, node.frame)
			if picture:
				area = Rect2(node.offset - (picture.get_size() / 2.0 if node.centered else Vector2.ZERO), picture.get_size())
		elif node is Polygon2D or node is Line2D or node is CollisionPolygon2D:
			var points: PackedVector2Array = node.points if node is Line2D else node.polygon
			for i in points.size():
				area = Rect2(points[0], Vector2.ZERO) if i == 0 else area.expand(points[i])
		elif node is CollisionShape2D and node.shape:
			area = node.shape.get_rect()
		if area.has_area():
			areas.append(node.global_transform * area)
	for child in node.get_children():
		_collect(child, boxes, areas, there)


func _light(there: Dictionary) -> void:
	if "sky" not in there:
		var world := WorldEnvironment.new()
		var look := Environment.new()
		look.background_mode = Environment.BG_COLOR
		look.background_color = Color("#aab4be")
		look.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		look.ambient_light_color = Color("#aebccc")
		look.ambient_light_energy = 0.55 if "light" not in there else 0.2
		world.environment = look
		add_child(world)
	if "light" not in there:
		var sun := DirectionalLight3D.new()
		sun.rotation_degrees = Vector3(-48, 38, 0)
		sun.light_color = Color("#fff3e0")
		sun.light_energy = 0.9
		sun.shadow_enabled = true
		sun.directional_shadow_max_distance = _all.size.length() * 6.0
		add_child(sun)
	if maxf(_all.size.x, _all.size.z) < FLOOR_UP_TO:
		var ground := MeshInstance3D.new()
		var plane := PlaneMesh.new()
		plane.size = Vector2.ONE * _all.size.length() * 12.0
		var paint := StandardMaterial3D.new()
		paint.albedo_color = Color("#7f8780")
		paint.roughness = 1.0
		ground.mesh = plane
		ground.material_override = paint
		# What reaches a little into the ground, such as a tree, stands on it.
		var low := _all.position.y
		ground.position = Vector3(_all.get_center().x, 0.0 if low < 0.0 and low > -0.2 * _all.size.y else low - 0.001 * _all.size.y, _all.get_center().z)
		ground.add_to_group(&"bouldercat_look") # So that eyes.gd doesn't tell about it.
		add_child(ground)
	_camera = Camera3D.new()
	_camera.fov = FIELD
	add_child(_camera)
	_camera.make_current()
	turn(0.0)


## How far around it, from 0 to 1.
func turn(share: float) -> void:
	if _camera == null:
		return
	var around := Basis.from_euler(Vector3(deg_to_rad(-20.0), deg_to_rad(_from) + share * TAU, 0.0))
	var size := _camera.get_viewport().get_visible_rect().size
	var high := tan(deg_to_rad(FIELD) / 2.0) * 0.9
	var wide := high * size.x / size.y
	var middle := _all.get_center()
	# As far away as it takes to see every corner.
	var far := 0.0
	for i in 8:
		var corner := (_all.get_endpoint(i) - middle) * around
		far = maxf(far, corner.z + maxf(absf(corner.x) / wide, absf(corner.y) / high))
	_camera.global_transform = Transform3D(around, middle + around.z * far)
	_camera.near = clampf((far - _all.size.length()) * 0.5, 0.01, 1.0)
	_camera.far = far + _all.size.length() * 14.0
