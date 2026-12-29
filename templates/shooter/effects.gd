class_name Effects
extends Node3D
## Sparks, tracers, bullet holes, explosions and beams of light. Only something to look at: the game goes on without it.
## Each kind is drawn in one go, however many there are.

const SPARKS := 320
const TRACERS := 48
const HOLES := 80
const BALLS := 8

var _sparks: Array[Spark] = []
var _tracers: Array[Tracer] = []
var _spark_mesh: MultiMesh
var _tracer_mesh: MultiMesh
var _hole_mesh: MultiMesh
var _next_hole := 0
var _balls: Array[Flash] = []
var _beams: Array[Flash] = []
var _random := RandomNumberGenerator.new()


class Spark:
	var place: Vector3
	var speed: Vector3
	var left: float
	var life: float
	var size: float
	var falls: float
	var color: Color


class Tracer:
	var from: Vector3
	var way: Vector3
	var length: float
	var gone := 0.0


## Something that grows and fades: an explosion or a beam.
class Flash:
	var node: MeshInstance3D
	var light: OmniLight3D
	var look: ShaderMaterial
	var age := 1.0 # From 0 to 1.
	var seconds := 1.0
	var size := 1.0
	var bright := 0.0


func _ready() -> void:
	physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	_spark_mesh = _many(Shapes.box(1, 1, 1), SPARKS, true)
	_tracer_mesh = _many(Shapes.box(1, 1, 1), TRACERS, true)
	var round_ := GradientTexture2D.new()
	round_.gradient = Gradient.new()
	round_.gradient.offsets = PackedFloat32Array([0.0, 0.35, 1.0])
	round_.gradient.colors = PackedColorArray([Color(0, 0, 0, 0.85), Color(0.02, 0.02, 0.03, 0.55), Color(0, 0, 0, 0)])
	round_.fill = GradientTexture2D.FILL_RADIAL
	round_.fill_from = Vector2(0.5, 0.5)
	round_.fill_to = Vector2(1.0, 0.5)
	var quad := QuadMesh.new()
	quad.size = Vector2.ONE
	_hole_mesh = _many(quad, HOLES, false)
	var dark := StandardMaterial3D.new()
	dark.albedo_texture = round_
	dark.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dark.roughness = 1.0
	(get_child(-1) as MultiMeshInstance3D).material_override = dark
	var ball := Shader.new()
	ball.code = """shader_type spatial;
render_mode unshaded, blend_add, shadows_disabled;
uniform vec3 color : source_color = vec3(1.0, 0.5, 0.15);
uniform float age = 0.0;
uniform sampler2D shapes : repeat_enable, filter_linear_mipmap;
varying vec3 place;

float flames(vec3 at) {
	return texture(shapes, at.xy * 0.35 + at.z * 0.2).r * 0.6 + texture(shapes, at.zy * 0.8 - at.x * 0.3).r * 0.4;
}

void vertex() {
	place = VERTEX;
	VERTEX *= 0.75 + 0.5 * flames(VERTEX + age * 0.4);
}

void fragment() {
	// It burns away in patches, from white over yellow and orange to dark red. Towards the edge it is thin.
	float left = flames(place * 1.3 - vec3(0.0, age * 0.7, 0.0)) - age * 0.85 + 0.18;
	float thick = pow(clamp(dot(NORMAL, VIEW), 0.0, 1.0), 0.8);
	float hot = clamp(left * 2.6, 0.0, 1.0) * thick;
	ALBEDO = mix(color * 0.5, color * vec3(2.2, 1.9, 1.2) + 0.08, hot) * smoothstep(0.0, 0.16, left) * thick * 1.5;
}
"""
	var column := Shader.new()
	column.code = """shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, shadows_disabled;
uniform vec3 color : source_color = vec3(1.0, 0.25, 0.1);
uniform float age = 0.0;

void fragment() {
	float middle = abs(dot(NORMAL, VIEW));
	ALBEDO = color * pow(middle, 2.0) * sin(age * 3.1416) * 1.6;
}
"""
	for i in BALLS:
		_balls.append(_flash(Shapes.ball(1.0, 2.0, 24, 12), ball, 9.0))
		_beams.append(_flash(Shapes.cone(0.75, 0.75, 60.0, 20), column, 3.0))
	var noise := FastNoiseLite.new()
	noise.frequency = 0.03
	var shapes := noise.get_seamless_image(64, 64)
	shapes.generate_mipmaps()
	var picture := ImageTexture.create_from_image(shapes)
	for flash in _balls:
		flash.look.set_shader_parameter(&"shapes", picture)
	clear()


func clear() -> void:
	_sparks.clear()
	_tracers.clear()
	for i in HOLES:
		_hole_mesh.set_instance_transform(i, Transform3D(Basis.from_scale(Vector3.ZERO), Vector3.DOWN * 300.0))
	for flash: Flash in _balls + _beams:
		flash.age = 1.0
	_process(0.0)


## Bright bits that fly off a place. way: mostly to there.
func sparks(place: Vector3, way: Vector3, count: int, color: Color, speed := 7.0, size := 0.035, life := 0.45) -> void:
	for i in count:
		if _sparks.size() >= SPARKS:
			return
		var spark := Spark.new()
		spark.place = place
		spark.speed = (way + Vector3(_random.randfn(), _random.randfn(), _random.randfn()) * 0.55) * speed * _random.randf_range(0.4, 1.2)
		spark.life = life * _random.randf_range(0.5, 1.2)
		spark.left = spark.life
		spark.size = size * _random.randf_range(0.6, 1.4)
		spark.falls = 14.0
		spark.color = color
		_sparks.append(spark)


func tracer(from: Vector3, to: Vector3) -> void:
	if _tracers.size() < TRACERS and from.distance_to(to) > 2.0:
		var line := Tracer.new()
		line.from = from
		line.way = from.direction_to(to)
		line.length = from.distance_to(to)
		_tracers.append(line)


func hole(place: Vector3, normal: Vector3, size := 0.11) -> void:
	var turned := Basis.looking_at(-normal, Vector3.UP if absf(normal.y) < 0.9 else Vector3.RIGHT)
	_hole_mesh.set_instance_transform(_next_hole, Transform3D(turned * Basis.from_scale(Vector3(size, size, 1.0)), place + normal * 0.012))
	_next_hole = (_next_hole + 1) % HOLES


func explode(place: Vector3, radius: float, color := Color(1.0, 0.5, 0.15)) -> void:
	_start(_balls, place, radius, 0.6, color, 7.0 if radius > 2.0 else 3.0)
	sparks(place, Vector3.UP * 0.4, 26 if radius > 2.0 else 14, Color(1.0, 0.6, 0.2) * 4.0, 5.0 + radius * 2.0, 0.05, 0.7)


## The light in which a robot arrives.
func beam(place: Vector3) -> void:
	_start(_beams, place + Vector3.UP * 29.9, 1.0, 1.1, Color(1.0, 0.25, 0.1), 0.0)


func _start(pool: Array[Flash], place: Vector3, size: float, seconds: float, color: Color, bright: float) -> void:
	var oldest := pool[0]
	for flash in pool:
		if flash.age > oldest.age:
			oldest = flash
	oldest.age = 0.0
	oldest.size = size
	oldest.seconds = seconds
	oldest.bright = bright
	oldest.node.position = place
	oldest.look.set_shader_parameter(&"color", color)
	oldest.light.light_color = color
	oldest.light.omni_range = 4.0 + size * 2.5


func _process(delta: float) -> void:
	for i in range(_sparks.size() - 1, -1, -1):
		var spark := _sparks[i]
		spark.left -= delta
		spark.speed.y -= spark.falls * delta
		spark.place += spark.speed * delta
		if spark.left <= 0.0:
			_sparks[i] = _sparks[-1]
			_sparks.pop_back()
	for i in _sparks.size():
		var spark := _sparks[i]
		var part := spark.left / spark.life
		var long := maxf(spark.size, spark.speed.length() * 0.022)
		_spark_mesh.set_instance_transform(i, Transform3D(_along(spark.speed) * Basis.from_scale(Vector3(spark.size * part, spark.size * part, long)), spark.place))
		_spark_mesh.set_instance_color(i, spark.color * part)
	_spark_mesh.visible_instance_count = _sparks.size()

	for i in range(_tracers.size() - 1, -1, -1):
		_tracers[i].gone += delta * 260.0
		if _tracers[i].gone > _tracers[i].length:
			_tracers.remove_at(i)
	for i in _tracers.size():
		var line := _tracers[i]
		var long := minf(9.0, line.length - line.gone)
		_tracer_mesh.set_instance_transform(i, Transform3D(_along(line.way) * Basis.from_scale(Vector3(0.022, 0.022, long)), line.from + line.way * (line.gone + long / 2.0)))
		_tracer_mesh.set_instance_color(i, Color(3.0, 2.0, 0.9))
	_tracer_mesh.visible_instance_count = _tracers.size()

	for flash: Flash in _balls + _beams:
		flash.age = minf(flash.age + delta / flash.seconds, 1.0)
		flash.node.visible = flash.age < 1.0
		flash.node.scale = Vector3.ONE * (flash.size * (0.25 + 0.75 * sqrt(flash.age)) if flash in _balls else 1.0)
		flash.look.set_shader_parameter(&"age", flash.age)
		flash.light.light_energy = flash.bright * pow(1.0 - flash.age, 2.0)
		flash.light.visible = flash.node.visible and flash.bright > 0.0


func _along(way: Vector3) -> Basis:
	if way.length() < 0.01:
		return Basis.IDENTITY
	return Basis.looking_at(way, Vector3.UP if absf(way.normalized().y) < 0.99 else Vector3.RIGHT)


func _many(mesh: Mesh, count: int, shines: bool) -> MultiMesh:
	var many := MultiMesh.new()
	many.transform_format = MultiMesh.TRANSFORM_3D
	many.use_colors = shines
	many.mesh = mesh
	many.instance_count = count
	var node := MultiMeshInstance3D.new()
	node.multimesh = many
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.custom_aabb = AABB(Vector3.ONE * -200.0, Vector3.ONE * 400.0)
	if shines:
		var look := StandardMaterial3D.new()
		look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		look.vertex_color_use_as_albedo = true
		node.material_override = look
	add_child(node)
	return many


func _flash(mesh: Mesh, shader: Shader, wide: float) -> Flash:
	var flash := Flash.new()
	flash.look = ShaderMaterial.new()
	flash.look.shader = shader
	flash.node = MeshInstance3D.new()
	flash.node.mesh = mesh
	flash.node.material_override = flash.look
	flash.node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	flash.light = OmniLight3D.new()
	flash.light.omni_range = wide
	flash.node.add_child(flash.light)
	add_child(flash.node)
	return flash
