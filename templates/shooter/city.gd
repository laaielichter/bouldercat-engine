class_name City
extends Node3D
## The towers around the roofs, the clouds below them and the traffic in between. Only something to look at.

const TOWERS := 420
const CARS := 260
const CLOUDS := -26.0 # How far below the roofs the clouds lie.

var _windows := ShaderMaterial.new()
var _clouds := ShaderMaterial.new()
var _signs := ShaderMaterial.new()


func _ready() -> void:
	var random := RandomNumberGenerator.new()
	random.seed = 7
	var towers := MultiMesh.new()
	towers.transform_format = MultiMesh.TRANSFORM_3D
	towers.use_custom_data = true
	towers.mesh = Shapes.box(1, 1, 1)
	towers.instance_count = TOWERS
	var signs: Array[Transform3D] = []
	for i in TOWERS:
		# Near ones are low, so that they don't stand in front of the sky.
		var away := lerpf(75.0, 900.0, pow(random.randf(), 1.6))
		var place := Vector3.FORWARD.rotated(Vector3.UP, random.randf() * TAU) * away
		var wide := random.randf_range(14.0, 34.0) * (1.0 + away / 900.0)
		var top := random.randf_range(-22.0, -4.0) + pow(random.randf(), 2.2) * away * 0.42
		var high := top - CLOUDS + 40.0
		var turned := Basis(Vector3.UP, [0.0, 0.35, -0.2][random.randi() % 3])
		var deep := wide * random.randf_range(0.7, 1.3)
		towers.set_instance_transform(i, Transform3D(turned * Basis.from_scale(Vector3(wide, high, deep)), place + Vector3.UP * (top - high / 2.0)))
		if away < 420.0 and top > 12.0 and signs.size() < 26: # Large lit signs on the side that you see.
			var to_you := turned.inverse() * -place.normalized()
			var facing := Vector3(signf(to_you.x), 0, 0) if absf(to_you.x) > absf(to_you.z) else Vector3(0, 0, signf(to_you.z))
			var reach := (wide if facing.x else deep) / 2.0 + 0.6
			var tall := random.randf_range(12.0, minf(top + 6.0, 34.0))
			var broad := tall * random.randf_range(0.3, 0.5) if random.randf() < 0.6 else wide * 0.7
			signs.append(Transform3D(turned * Basis.looking_at(-facing) * Basis.from_scale(Vector3(broad, tall if broad < wide * 0.6 else broad * 0.4, 1.0)), place + turned * facing * reach + Vector3.UP * (top - 4.0 - (tall if broad < wide * 0.6 else broad * 0.4) / 2.0)))
		towers.set_instance_custom_data(i, Color(random.randf(), wide, high, random.randf()))
	_windows.shader = _shader("""shader_type spatial;
uniform float dark = 0.0;
varying flat vec4 data;
varying vec3 place;
varying flat vec3 side;

void vertex() {
	data = INSTANCE_CUSTOM;
	place = VERTEX * vec3(data.g, data.b, data.g);
	side = abs(NORMAL);
}

float random(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec2 at = side.x > 0.5 ? place.zy : place.xy;
	vec2 cell = floor(at / vec2(1.8, 3.2));
	vec2 within = fract(at / vec2(1.8, 3.2));
	// Far away windows are smaller than a pixel. There only their mean is left.
	float fine = 1.0 - smoothstep(0.25, 0.9, max(fwidth(at.x) / 1.8, fwidth(at.y) / 3.2));
	float pane = mix(0.37, step(0.16, within.x) * step(within.x, 0.84) * step(0.3, within.y) * step(within.y, 0.85), fine);
	float on = mix(0.22, step(0.66 - 0.25 * step(0.8, random(vec2(cell.y, data.a * 91.0))), random(cell + data.r * 517.0)), fine);
	float roof = step(0.5, side.y);
	vec3 wall = mix(vec3(0.2, 0.22, 0.27), vec3(0.34, 0.31, 0.3), data.a);
	ALBEDO = mix(mix(wall, vec3(0.07, 0.09, 0.12), pane), wall * 0.6, roof);
	ROUGHNESS = mix(0.8, 0.2, pane * (1.0 - roof));
	METALLIC = 0.4 * pane * (1.0 - roof);
	vec3 warm = mix(vec3(1.0, 0.66, 0.32), vec3(0.55, 0.8, 1.0), step(0.72, random(cell.yx + data.a * 33.0)));
	EMISSION = warm * pane * on * (1.0 - roof) * dark * 1.5;
}
""")
	_show(towers, _windows)
	_make_signs(signs, random)

	var sea := PlaneMesh.new()
	sea.size = Vector2.ONE * 5000.0
	var noise := FastNoiseLite.new()
	noise.frequency = 0.012
	noise.fractal_octaves = 5
	_clouds.shader = _shader("""shader_type spatial;
uniform sampler2D shapes : repeat_enable, filter_linear_mipmap;
varying vec3 place;

void vertex() {
	place = VERTEX;
}

float high(vec2 at) {
	return texture(shapes, at / 420.0 + TIME * 0.0012).r * 0.65 + texture(shapes, at / 130.0 - TIME * 0.002).r * 0.35;
}

void fragment() {
	float here = high(place.xz);
	vec3 way = normalize(vec3(here - high(place.xz + vec2(6.0, 0.0)), 0.16, here - high(place.xz + vec2(0.0, 6.0))));
	NORMAL = normalize((VIEW_MATRIX * vec4(way, 0.0)).xyz);
	ALBEDO = vec3(mix(0.42, 0.86, smoothstep(0.3, 0.7, here)));
	ROUGHNESS = 1.0;
	SPECULAR = 0.0;
}
""")
	var image := noise.get_seamless_image(256, 256)
	image.generate_mipmaps()
	_clouds.set_shader_parameter(&"shapes", ImageTexture.create_from_image(image))
	var plane := MeshInstance3D.new()
	plane.mesh = sea
	plane.material_override = _clouds
	plane.position.y = CLOUDS
	plane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(plane)
	_make_traffic(random)


# Signs in letters that nobody can read, some of which roll by.
func _make_signs(places: Array[Transform3D], random: RandomNumberGenerator) -> void:
	var signs := MultiMesh.new()
	signs.transform_format = MultiMesh.TRANSFORM_3D
	signs.use_custom_data = true
	signs.mesh = QuadMesh.new()
	signs.instance_count = places.size()
	for i in places.size():
		signs.set_instance_transform(i, places[i])
		signs.set_instance_custom_data(i, Color(random.randf(), places[i].basis.x.length(), places[i].basis.y.length(), random.randf()))
	_signs.shader = _shader("""shader_type spatial;
render_mode unshaded, cull_disabled;
uniform float dark = 0.0;
varying flat vec4 data;

void vertex() {
	data = INSTANCE_CUSTOM;
}

float random(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec2 at = UV * data.gb;
	vec2 edge = min(at, data.gb - at);
	float letter = min(data.g, data.b) * 0.62;
	bool tall = data.b > data.g;
	vec2 text = (at - data.gb * 0.5) / letter + 0.5;
	if (data.a > 0.5) {
		text += (tall ? vec2(0.0, 1.0) : vec2(1.0, 0.0)) * TIME * 0.35;
	}
	vec2 which = floor(text);
	vec2 dot_ = floor(fract(text) * 6.0);
	float middle = tall ? step(0.0, text.x) * step(text.x, 1.0) : step(0.0, text.y) * step(text.y, 1.0);
	float on = step(0.45, random(dot_ + which * 7.0 + data.r * 91.0)) * step(0.5, dot_.x) * step(0.5, dot_.y) * middle;
	float border = 1.0 - smoothstep(0.35, 0.4, abs(min(edge.x, edge.y) - 0.5));
	vec3 color = 0.5 + 0.5 * cos(6.2832 * (data.r + vec3(0.0, 0.4, 0.62)));
	color = mix(color, vec3(1.0), 0.1);
	ALBEDO = vec3(0.01, 0.012, 0.02) + color * color * max(on, border) * mix(1.0, 2.6, dark) + color * 0.04;
}
""")
	_show(signs, _signs)


# Lights that go around in lanes, moved by their shader.
func _make_traffic(random: RandomNumberGenerator) -> void:
	var cars := MultiMesh.new()
	cars.transform_format = MultiMesh.TRANSFORM_3D
	cars.use_custom_data = true
	cars.mesh = Shapes.box(0.9, 0.35, 2.6)
	cars.instance_count = CARS
	for i in CARS:
		var lane := i % 6
		var turned := Basis(Vector3.UP, [0.0, PI / 2.0, 0.35, PI, -PI / 2.0, 0.35 + PI][lane])
		var from: Vector3 = turned * Vector3([95.0, 120.0, 210.0, 105.0, 135.0, 150.0][lane], 0, 0) + Vector3.UP * [-13.0, -7.0, 14.0, -10.0, 4.0, 22.0][lane]
		cars.set_instance_transform(i, Transform3D(turned, from))
		cars.set_instance_custom_data(i, Color(random.randf(), random.randf_range(-1, 1), random.randf_range(-1, 1), 0))
	var look := ShaderMaterial.new()
	look.shader = _shader("""shader_type spatial;
render_mode unshaded;
varying float front;

void vertex() {
	float along = fract(INSTANCE_CUSTOM.r + TIME * 0.028) * 900.0 - 450.0;
	front = step(VERTEX.z, 0.0);
	VERTEX += vec3(INSTANCE_CUSTOM.g * 3.0, INSTANCE_CUSTOM.b * 1.5, -along);
}

void fragment() {
	ALBEDO = mix(vec3(2.2, 0.25, 0.15), vec3(2.0, 1.9, 1.6), front);
}
""")
	_show(cars, look)


func _show(many: MultiMesh, look: Material) -> void:
	var node := MultiMeshInstance3D.new()
	node.multimesh = many
	node.material_override = look
	node.custom_aabb = AABB(Vector3.ONE * -1000.0, Vector3.ONE * 2000.0)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)


func _shader(code: String) -> Shader:
	var shader := Shader.new()
	shader.code = code
	return shader


## Windows are lit from 0, by day, to 1, at night.
func light_up(dark: float) -> void:
	_windows.set_shader_parameter(&"dark", dark)
	_signs.set_shader_parameter(&"dark", dark)
