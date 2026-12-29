class_name Arena
extends Node3D
## The roofs you fight on. MAP is all of it: change a letter, and the floors, walls, ramps and the ways of the robots follow.

## Each letter is a square of 4 by 4 meters, seen from above with north on top.
##   space  nothing: whoever steps there falls      .  floor          1 2  a floor one or two levels higher
##   < > ^ v  a ramp, one level up to that side      #  a high wall    =  a low wall to hide behind
##   o  a pillar that breaks     S  you begin here   E  robots come in here     J  throws you up
##   H  health     A  ammunition     h a  the same, one level higher
const MAP := [
	"      ..EE..      ",
	"    ....==....    ",
	"   ..=.o..o.=..   ",
	"  .....11h1.....  ",
	" .o.E..1111..E.o. ",
	" ....#..^^..#.... ",
	" .=..#......#..=. ",
	".....=.o..o.=.....",
	"E.11<...22...>11.E",
	"E.1a1...22...1a1.E",
	"..11<.o....o.>11..",
	" ....=..J...=.... ",
	" .=..#......#..=. ",
	" .o..#..=...#..o. ",
	"  .....H..A.....  ",
	"   ..=..==..=..   ",
	"    ...S......    ",
	"      ......      ",
]
const CELL := 4.0
const LEVEL := 2.0 # How much higher the next floor is.
const WALL := 6.0
const COVER := 1.15 # Low enough to shoot over, high enough to crouch behind a jump.
const DEEP := 3.5 # How thick the roofs are.
const UP := {"<": Vector2i.LEFT, ">": Vector2i.RIGHT, "^": Vector2i.UP, "v": Vector2i.DOWN}
const FLOOR := Color(0.4, 0.44, 0.52)
const HIGH := Color(0.55, 0.56, 0.6)
const SIDE := Color(0.2, 0.22, 0.28)
const ORANGE := Color(0.95, 0.42, 0.1)

var size := Vector2i(MAP[0].length(), MAP.size())
var start := Vector3.ZERO
var entrances: Array[Vector3] = []
var pads: Array[Vector3] = []
var things: Array = [] # What lies there to pick up: [kind, place].
var pillars: Array[BcBreakable] = []

var _ways := AStar2D.new()
var _strips: Array = []
var _dirt: ImageTexture
var _strip_look := Shapes.glow(Color(0.15, 0.85, 1.0), 1.6)


func _ready() -> void:
	var floor_parts := []
	for z in size.y:
		for x in size.x:
			_make_cell(Vector2i(x, z), floor_parts)
	_draw(Shapes.join(floor_parts), _plates())
	_draw(Shapes.join(_strips), _strip_look)
	_make_ways()
	stand()


## Puts the pillars back, for a new game.
func stand() -> void:
	for pillar in pillars:
		if is_instance_valid(pillar):
			pillar.queue_free()
	pillars.clear()
	var stone := _plates(Color(0.62, 0.58, 0.54), 0.0)
	var inside := StandardMaterial3D.new()
	inside.albedo_color = Color(0.45, 0.36, 0.32)
	for z in size.y:
		for x in size.x:
			if letter(Vector2i(x, z)) == "o":
				var pillar := BcBreakable.new()
				pillar.mesh = Shapes.box(1.5, 5.0, 1.5)
				pillar.material = stone
				pillar.inside_material = inside
				pillar.pieces = 16
				pillar.pieces_stay = 6.0
				pillar.break_seed = x * 31 + z
				pillar.position = middle(Vector2i(x, z)) + Vector3.UP * 2.5
				add_child(pillar)
				pillars.append(pillar)


func letter(cell: Vector2i) -> String:
	return MAP[cell.y][cell.x] if cell.x >= 0 and cell.y >= 0 and cell.x < size.x and cell.y < size.y else " "


func cell_at(place: Vector3) -> Vector2i:
	return Vector2i(floori(place.x / CELL + size.x / 2.0), floori(place.z / CELL + size.y / 2.0))


func middle(cell: Vector2i) -> Vector3:
	var x := (cell.x + 0.5 - size.x / 2.0) * CELL
	var z := (cell.y + 0.5 - size.y / 2.0) * CELL
	return Vector3(x, height_at(Vector3(x, 0, z)), z)


## The height of the floor there. Far below where there is none.
func height_at(place: Vector3) -> float:
	var cell := cell_at(place)
	var what := letter(cell)
	if what == " ":
		return -100.0
	if what in UP:
		var up: Vector2i = UP[what]
		var x := place.x / CELL + size.x / 2.0 - cell.x - 0.5
		var z := place.z / CELL + size.y / 2.0 - cell.y - 0.5
		return (_level(cell + up) - 0.5 + x * up.x + z * up.y) * LEVEL
	return _level(cell) * LEVEL


func _level(cell: Vector2i) -> int:
	match letter(cell):
		"1", "h", "a":
			return 1
		"2":
			return 2
	return 0


## Robots can walk there.
func is_free(cell: Vector2i) -> bool:
	return letter(cell) not in [" ", "#", "=", "o", "2"]


## The way from one place to another for who walks, without the first place. Empty when there is none.
func way(from: Vector3, to: Vector3) -> PackedVector3Array:
	var result := PackedVector3Array()
	var a := _ways.get_closest_point(Vector2(from.x, from.z))
	var b := _ways.get_closest_point(Vector2(to.x, to.z))
	for spot in _ways.get_point_path(a, b):
		var place := Vector3(spot.x, 0, spot.y)
		result.append(Vector3(spot.x, height_at(place), spot.y))
	# The first square can be behind the walker.
	while result.size() > 1 and _straight(from, result[1]):
		result.remove_at(0)
	return result


## All places a robot can stand on, within so many meters.
func places_near(place: Vector3, reach: float) -> PackedVector3Array:
	var result := PackedVector3Array()
	for id in _ways.get_point_ids():
		var spot := _ways.get_point_position(id)
		if spot.distance_to(Vector2(place.x, place.z)) <= reach:
			result.append(Vector3(spot.x, height_at(Vector3(spot.x, 0, spot.y)), spot.y))
	return result


# Nothing in the way for somebody who walks straight on.
func _straight(from: Vector3, to: Vector3) -> bool:
	var steps := ceili(from.distance_to(to) / 0.5)
	var before := height_at(from)
	for i in range(1, steps + 1):
		var place := from.lerp(to, float(i) / steps)
		var height := height_at(place)
		if not is_free(cell_at(place)) or absf(height - before) > 0.6:
			return false
		before = height
	return true


func _make_ways() -> void:
	for z in size.y:
		for x in size.x:
			if is_free(Vector2i(x, z)):
				var place := middle(Vector2i(x, z))
				_ways.add_point(z * size.x + x, Vector2(place.x, place.z))
	for z in size.y:
		for x in size.x:
			for step: Vector2i in [Vector2i(1, 0), Vector2i(0, 1), Vector2i(1, 1), Vector2i(1, -1)]:
				var to := Vector2i(x, z) + step
				if not is_free(Vector2i(x, z)) or not is_free(to):
					continue
				var fits := _straight(middle(Vector2i(x, z)), middle(to))
				if step.x and step.y: # Not through the corner of a wall.
					fits = fits and _straight(middle(Vector2i(x, z)), middle(Vector2i(to.x, z))) and _straight(middle(Vector2i(x, z)), middle(Vector2i(x, to.y)))
				if fits:
					_ways.connect_points(z * size.x + x, to.y * size.x + to.x)


#region building

func _make_cell(cell: Vector2i, parts: Array) -> void:
	var what := letter(cell)
	if what == " ":
		return
	var here := middle(cell)
	var high := _level(cell) * LEVEL
	match what:
		"S":
			start = here
		"E":
			entrances.append(here)
		"J":
			pads.append(here)
			_strips.append([Shapes.cone(1.1, 1.3, 0.12, 24), Transform3D(Basis.IDENTITY, here + Vector3.UP * 0.06), Color.WHITE])
		"H", "h":
			things.append(["health", here])
		"A", "a":
			things.append(["ammo", here])
	if what in UP:
		_make_ramp(cell, here, parts)
		return
	var even := (cell.x + cell.y) % 2 == 0
	var color := (HIGH if high > 0.0 else FLOOR) * (1.0 if even else 0.93)
	_block(Vector3(here.x, (high - DEEP) / 2.0, here.z), Vector3(CELL, high + DEEP, CELL), color, parts)
	if what == "#":
		_block(here + Vector3.UP * WALL / 2.0, Vector3(CELL, WALL, CELL), SIDE.lightened(0.18), parts)
		_strips.append([Shapes.box(CELL + 0.06, 0.08, CELL + 0.06), Transform3D(Basis.IDENTITY, here + Vector3.UP * (WALL - 0.7)), Color.WHITE])
	elif what == "=":
		_solid(_box_shape(Vector3(3.0, COVER, 1.1)), Transform3D(Basis.IDENTITY, here + Vector3.UP * COVER / 2.0))
		parts.append([Shapes.plate(3.0, COVER, 1.1, 0.09), Transform3D(Basis.IDENTITY, here + Vector3.UP * COVER / 2.0), ORANGE])
		for side: float in [-1.0, 1.0]:
			parts.append([Shapes.plate(0.3, COVER + 0.06, 1.2, 0.07), Transform3D(Basis.IDENTITY, here + Vector3(side * 1.1, COVER / 2.0, 0)), SIDE])
	# A line of light along every edge that goes down.
	for step: Vector2i in UP.values():
		var beside := cell + step
		if letter(beside) in UP or letter(beside) != " " and _level(beside) * LEVEL >= high:
			continue
		var edge := here + Vector3(step.x, 0, step.y) * (CELL / 2.0 - 0.06)
		_strips.append([Shapes.box(0.12 if step.x else CELL, 0.06, 0.12 if step.y else CELL), Transform3D(Basis.IDENTITY, edge + Vector3.UP * 0.02), Color.WHITE])


func _make_ramp(cell: Vector2i, here: Vector3, parts: Array) -> void:
	var up: Vector2i = UP[letter(cell)]
	var turned := Basis.looking_at(Vector3(up.x, 0, up.y))
	var low := (_level(cell + up) - 1) * LEVEL
	_block(Vector3(here.x, (low - DEEP) / 2.0, here.z), Vector3(CELL, low + DEEP, CELL), FLOOR, parts)
	var wedge := PrismMesh.new() # A triangle from the side, so turned a quarter.
	wedge.left_to_right = 1.0
	wedge.size = Vector3(CELL, LEVEL, CELL)
	var place := Transform3D(turned * Basis(Vector3.UP, PI / 2.0), Vector3(here.x, low + LEVEL / 2.0, here.z))
	parts.append([wedge, place, HIGH * 0.9])
	_solid(wedge.create_convex_shape(), place)
	for side: float in [-1.0, 1.0]:
		var along := turned * Basis(Vector3.RIGHT, atan(LEVEL / CELL))
		_strips.append([Shapes.box(0.1, 0.06, Vector2(CELL, LEVEL).length()), Transform3D(along, here + turned * Vector3(side * (CELL / 2.0 - 0.06), 0.03, 0)), Color.WHITE])


func _block(place: Vector3, wide: Vector3, color: Color, parts: Array) -> void:
	parts.append([Shapes.box(wide.x, wide.y, wide.z), Transform3D(Basis.IDENTITY, place), color])
	_solid(_box_shape(wide), Transform3D(Basis.IDENTITY, place))


func _box_shape(wide: Vector3) -> BoxShape3D:
	var shape := BoxShape3D.new()
	shape.size = wide
	return shape


func _solid(shape: Shape3D, place: Transform3D) -> void:
	if not has_node("Solid"):
		var body := StaticBody3D.new()
		body.name = "Solid"
		add_child(body)
	var collision := CollisionShape3D.new()
	collision.shape = shape
	collision.transform = place
	$Solid.add_child(collision)


func _draw(mesh: Mesh, look: Material) -> void:
	var node := MeshInstance3D.new()
	node.mesh = mesh
	node.material_override = look
	add_child(node)


# Metal plates with grooves and bolts. Drawn by numbers instead of a picture, so they stay sharp from close by.
func _plates(tint := Color.WHITE, metal := 0.4) -> ShaderMaterial:
	var look := ShaderMaterial.new()
	look.shader = Shader.new()
	look.shader.code = """shader_type spatial;
uniform sampler2D dirt : repeat_enable, filter_linear_mipmap_anisotropic;
uniform vec3 tint : source_color = vec3(1.0);
uniform float metal = 0.4;
varying vec3 place;
varying vec3 side;

void vertex() {
	place = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	side = normalize(mat3(MODEL_MATRIX) * NORMAL);
}

float random(vec2 p) {
	return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453);
}

void fragment() {
	vec3 a = abs(side);
	vec3 right = a.y > 0.6 || a.z > a.x ? vec3(1.0, 0.0, 0.0) : vec3(0.0, 0.0, 1.0);
	vec3 up = a.y > 0.6 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	vec2 at = vec2(dot(place, right), dot(place, up));
	// Rows of large plates, and in between rows of plates half as wide.
	float row = floor(at.y / 2.0);
	vec2 plate = vec2(mod(row, 2.0) < 0.5 ? 2.0 : 1.0, 2.0);
	vec2 cell = floor(at / plate);
	vec2 within = at - cell * plate;
	vec2 edge = min(within, plate - within);
	vec2 out_ = sign(within - plate * 0.5); // To the nearest edge.
	float near = min(edge.x, edge.y);
	float pixel = max(length(dFdx(at)), length(dFdy(at)));
	float fine = 1.0 - smoothstep(0.02, 0.09, pixel); // Far away it would only flicker.
	float groove = (1.0 - smoothstep(0.012, 0.018 + pixel, near)) * mix(0.35, 1.0, fine);
	float slope = smoothstep(0.012, 0.02, near) * (1.0 - smoothstep(0.035, 0.05, near)) * fine;
	vec2 to_bolt = edge - vec2(0.15);
	float bolt = length(to_bolt);
	float head = (1.0 - smoothstep(0.04, 0.045 + pixel, bolt)) * fine;
	float rim = smoothstep(0.03, 0.042, bolt) * (1.0 - smoothstep(0.045, 0.06, bolt)) * fine;
	vec2 tilt = (edge.x < edge.y ? vec2(out_.x, 0.0) : vec2(0.0, out_.y)) * slope * 0.8;
	tilt -= normalize(to_bolt + vec2(0.0001)) * out_ * rim * 0.7;
	float spots = texture(dirt, at * 0.11).r;
	float small = texture(dirt, at * 0.53 + 0.3).r;
	tilt += (vec2(small, texture(dirt, at * 0.53 + 0.7).r) - 0.5) * 0.05;
	vec3 color = COLOR.rgb;
	if (!OUTPUT_IS_SRGB) {
		color = mix(color / 12.92, pow((color + 0.055) / 1.055, vec3(2.4)), step(0.04045, color));
	}
	color *= mix(0.86, 1.08, random(cell + floor(place.y * 0.1))) * mix(0.72, 1.1, spots);
	color *= (1.0 - 0.8 * groove) * (1.0 - 0.25 * head);
	ALBEDO = color * tint;
	ROUGHNESS = clamp(0.7 - metal + 0.32 * small + 0.4 * groove, 0.0, 1.0);
	METALLIC = metal;
	NORMAL = normalize((VIEW_MATRIX * vec4(side + right * tilt.x + up * tilt.y, 0.0)).xyz);
}
"""
	if not _dirt:
		var noise := FastNoiseLite.new()
		noise.frequency = 0.02
		noise.fractal_octaves = 4
		var image := noise.get_seamless_image(128, 128)
		image.generate_mipmaps()
		_dirt = ImageTexture.create_from_image(image)
	look.set_shader_parameter(&"dirt", _dirt)
	look.set_shader_parameter(&"tint", tint)
	look.set_shader_parameter(&"metal", metal)
	return look


## How much the lines of light give: little by day, all of it at night.
func light_up(dark: float) -> void:
	_strip_look.emission_energy_multiplier = lerpf(0.9, 2.6, dark)

#endregion
