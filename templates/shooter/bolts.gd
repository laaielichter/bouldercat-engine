class_name Bolts
extends MultiMeshInstance3D
## Everything that flies slowly enough to dodge: the shots of the robots, and your rockets.

## mine: it came from you. near: what it hit directly, or null.
signal landed(place: Vector3, normal: Vector3, bolt: Dictionary, near: Object)

const MOST := 64

var flying: Array[Dictionary] = []


func _ready() -> void:
	multimesh = MultiMesh.new()
	multimesh.transform_format = MultiMesh.TRANSFORM_3D
	multimesh.use_colors = true
	multimesh.mesh = Shapes.ball(0.5, 1.0, 10, 6)
	multimesh.instance_count = MOST
	multimesh.visible_instance_count = MOST
	custom_aabb = AABB(Vector3.ONE * -200.0, Vector3.ONE * 400.0)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var look := StandardMaterial3D.new()
	look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	look.vertex_color_use_as_albedo = true
	material_override = look
	clear()


func clear() -> void:
	flying.clear()
	for i in MOST:
		_hide(i)


func add(from: Vector3, way: Vector3, speed: float, damage: float, radius: float, mine: bool) -> void:
	var used := flying.map(func(bolt: Dictionary) -> int: return bolt.number)
	for i in MOST:
		if i not in used:
			var bolt := {"number": i, "place": from, "way": way, "speed": speed, "damage": damage, "radius": radius, "mine": mine, "left": 5.0}
			flying.append(bolt)
			multimesh.set_instance_color(i, Color(1.0, 0.75, 0.35) * 2.5 if mine else (Color(1.0, 0.3, 0.12) * 3.0))
			_show(bolt)
			multimesh.reset_instance_physics_interpolation(i)
			return


## player: its shape is a line from the feet to the eyes, a little thicker than it looks.
func step(delta: float, player: Player) -> void:
	var space := get_world_3d().direct_space_state
	for bolt: Dictionary in flying.duplicate():
		var from: Vector3 = bolt.place
		var to: Vector3 = from + bolt.way * bolt.speed * delta
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, 3 if bolt.mine else 1))
		var end: Vector3 = hit.position if hit else to
		bolt.left -= delta
		var ended: bool = not hit.is_empty() or bolt.left <= 0.0
		if not bolt.mine and player.health > 0.0:
			var points := Geometry3D.get_closest_points_between_segments(from, end, player.position + Vector3.UP * 0.3, player.position + Vector3.UP * 1.6)
			if points[0].distance_to(points[1]) < 0.42:
				ended = true
				hit = {"position": points[0], "normal": -bolt.way, "collider": player}
		if ended:
			flying.erase(bolt)
			_hide(bolt.number)
			landed.emit(hit.get("position", to), hit.get("normal", -bolt.way), bolt, hit.get("collider"))
		else:
			bolt.place = to
			_show(bolt)


func _show(bolt: Dictionary) -> void:
	var thick := 0.16 if bolt.radius == 0.0 else 0.3 if not bolt.mine else 0.17
	var way: Vector3 = bolt.way
	var turned := Basis.looking_at(way, Vector3.UP if absf(way.y) < 0.99 else Vector3.RIGHT)
	multimesh.set_instance_transform(bolt.number, Transform3D(turned * Basis.from_scale(Vector3(thick, thick, maxf(thick, 0.75 if bolt.radius == 0.0 or bolt.mine else 0.4))), bolt.place))


func _hide(i: int) -> void:
	multimesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.DOWN * 300.0))
	multimesh.reset_instance_physics_interpolation(i)
