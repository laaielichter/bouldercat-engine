class_name Track
extends Node3D
## The race track: a line of places, and everything that stands along it. For another track change LINE.

## Places the road goes through, x to the east and z to the south, in meters. It is closed. The first one is the start.
## From above it is the head of a cat. The tips of its ears are the hairpins.
const LINE := [
	Vector2(60, 345), Vector2(-60, 345), Vector2(-190, 310), Vector2(-280, 215), Vector2(-300, 95), Vector2(-255, 0),
	Vector2(-280, -100), Vector2(-283, -200), Vector2(-275, -262), Vector2(-243, -286), Vector2(-208, -266), Vector2(-160, -190),
	Vector2(-90, -135), Vector2(0, -105), Vector2(90, -135), Vector2(160, -190), Vector2(208, -266), Vector2(243, -286),
	Vector2(275, -262), Vector2(283, -200), Vector2(280, -100), Vector2(240, 0), Vector2(285, 100), Vector2(315, 200),
	Vector2(265, 300), Vector2(170, 338),
]
const WIDTH := 13.0
const RAIL := 9.5 # How far from the middle the rails stand.
const KERB_FROM := 1.0 / 95.0 # Sharper bends than this get kerbs.

var road: BcRoad
var ground: Island
var shining: Array[StandardMaterial3D] = [] # What gives light at night.
var lamps: Array[OmniLight3D] = []
var outside: Array[Material] = [] # What gets wet in rain.


func _ready() -> void:
	ground = Island.new()
	ground.name = "Ground"
	ground.view_distance = 420.0 # From every place on the road, so the whole island.
	ground.tile_size = 128.0
	ground.quads = 32
	ground.collision_distance = 0.0 # The cars have no need of it.
	road = BcRoad.new()
	road.name = "Road"
	road.terrain = ground
	road.width = WIDTH
	road.shoulder = 4.0
	road.blend = 22.0
	road.lowest = 5.0
	road.steepest = 7.0
	road.smoothing = 60.0
	road.banking = 7.0
	road.color = Color(0.25, 0.25, 0.265)
	road.through(LINE, true)
	# The race is always on the road. So everything along it is made once, and nothing has to come while driving.
	for along in range(0, int(road.curve.get_baked_length()), 60):
		var place := road.curve.sample_baked(along)
		var post := Marker3D.new()
		post.position = Vector3(place.x, 8.0, place.z)
		add_child(post)
		ground.follow.append(post)
	add_child(ground)
	add_child(road)
	outside.append(ground.material)
	_kerbs()
	_rails()
	_start()
	_scenery()


## The bends that are sharp enough, each as [from, to, -1 left or 1 right], in meters along the road.
func bends() -> Array:
	var found := []
	var from := -1.0
	var way := 0.0
	var length := road.length()
	for along in range(0, int(length), 4):
		var bend := road.bend_at(along)
		var here := signf(bend) if absf(bend) > KERB_FROM else 0.0
		if here != way:
			if way != 0.0 and along - from > 16.0:
				found.append([from, float(along), way])
			from = along
			way = here
	return found


func _kerbs() -> void:
	var stripes := Image.create(4, 16, false, Image.FORMAT_RGB8)
	stripes.fill(Color(0.88, 0.88, 0.85))
	stripes.fill_rect(Rect2i(0, 0, 4, 8), Color(0.8, 0.13, 0.12))
	stripes.generate_mipmaps()
	var look := StandardMaterial3D.new()
	look.albedo_texture = ImageTexture.create_from_image(stripes)
	look.uv1_scale = Vector3(1.0, 0.25, 1.0)
	look.roughness = 0.7
	look.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS_ANISOTROPIC
	outside.append(look)
	var half := WIDTH / 2.0
	for bend: Array in bends():
		var side: float = bend[2] # On the inside of the bend.
		_strip(bend[0] - 8.0, bend[1] + 8.0, Vector2(half - 0.15, 0.03) if side > 0.0 else Vector2(-half - 1.0, 0.1), Vector2(half + 1.0, 0.1) if side > 0.0 else Vector2(-half + 0.15, 0.03), look)


func _strip(from: float, to: float, left: Vector2, right: Vector2, look: Material) -> void:
	# In parts, so that what is out of sight isn't drawn.
	var parts := maxi(1, roundi((to - from) / 80.0))
	for i in parts:
		var node := MeshInstance3D.new()
		node.mesh = road.strip(lerpf(from, to, float(i) / parts), lerpf(from, to, float(i + 1) / parts), left, right)
		node.material_override = look
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)


func _rails() -> void:
	var steel := StandardMaterial3D.new()
	steel.albedo_color = Color(0.72, 0.74, 0.77)
	steel.metallic = 0.6
	steel.roughness = 0.45
	steel.cull_mode = BaseMaterial3D.CULL_DISABLED
	outside.append(steel)
	var length := road.length()
	for side: float in [-1.0, 1.0]:
		_strip(0.0, length, Vector2(side * RAIL, 0.75), Vector2(side * RAIL, 0.42), steel)
	var white := Shapes.glow(Color(0.95, 0.95, 0.9))
	var red := Shapes.glow(Color(0.95, 0.12, 0.08))
	shining.append_array([white, red])
	var count := int(length / 8.0)
	var posts: Array[Transform3D] = []
	var lights := {-1.0: [] as Array[Transform3D], 1.0: [] as Array[Transform3D]}
	for i in count:
		for side: float in [-1.0, 1.0]:
			var spot := road.at(i * length / count, side * RAIL)
			posts.append(spot.translated_local(Vector3(side * 0.08, 0.3, 0)))
			if i % 2 == 0:
				lights[side].append(spot.translated_local(Vector3(-side * 0.03, 0.6, 0)))
	many(Shapes.box(0.1, 0.9, 0.14), posts, steel)
	many(Shapes.box(0.05, 0.14, 0.3), lights[-1.0], white)
	many(Shapes.box(0.05, 0.14, 0.3), lights[1.0], red)


## The same thing at many places, in groups of what is close together.
func many(mesh: Mesh, places: Array[Transform3D], look: Material = null, shadows := false) -> void:
	var groups := {}
	for place in places:
		var cell := Vector2i((Vector2(place.origin.x, place.origin.z) / 160.0).floor())
		if not groups.has(cell):
			groups[cell] = []
		groups[cell].append(place)
	for cell: Vector2i in groups:
		var group := MultiMesh.new()
		group.transform_format = MultiMesh.TRANSFORM_3D
		group.mesh = mesh
		group.instance_count = groups[cell].size()
		for i in group.instance_count:
			group.set_instance_transform(i, groups[cell][i])
		var node := MultiMeshInstance3D.new()
		node.multimesh = group
		node.material_override = look
		node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON if shadows else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(node)


# The start line with an arch over it.
func _start() -> void:
	var squares := Image.create(8, 2, false, Image.FORMAT_RGB8)
	for x in 8:
		for y in 2:
			squares.set_pixel(x, y, Color(0.93, 0.93, 0.9) if (x + y) % 2 else Color(0.06, 0.06, 0.07))
	var checks := StandardMaterial3D.new()
	checks.albedo_texture = ImageTexture.create_from_image(squares)
	checks.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	checks.uv1_scale = Vector3(1.0 / WIDTH * 2.0, 0.5, 1.0)
	_strip(-1.0, 1.0, Vector2(-WIDTH / 2.0, 0.02), Vector2(WIDTH / 2.0, 0.02), checks)
	var here := road.at(0.0)
	var dark := Color(0.13, 0.14, 0.18)
	var arch := MeshInstance3D.new()
	arch.mesh = Shapes.join([
		[Shapes.box(0.7, 7.4, 0.7), Shapes.at(-10.4, 3.4, 0), dark], [Shapes.box(0.7, 7.4, 0.7), Shapes.at(10.4, 3.4, 0), dark],
		[Shapes.box(21.5, 1.7, 0.9), Shapes.at(0, 7.4, 0), Color(0.88, 0.27, 0.16)], [Shapes.box(21.7, 0.14, 1.0), Shapes.at(0, 8.3, 0), Color(0.95, 0.93, 0.88)],
		[Shapes.box(21.7, 0.14, 1.0), Shapes.at(0, 6.5, 0), Color(0.95, 0.93, 0.88)]])
	arch.transform = here
	add_child(arch)
	var name_ := Label3D.new()
	name_.text = "START"
	name_.font_size = 160
	name_.outline_size = 0
	name_.pixel_size = 0.009
	name_.transform = here * Shapes.at(0, 7.38, 0.48)
	name_.modulate = Color(1.0, 0.96, 0.88)
	add_child(name_)
	var glow := Shapes.glow(Color(1.0, 0.9, 0.7))
	shining.append(glow)
	var bulbs: Array[Transform3D] = []
	for i in 9:
		bulbs.append(here * Shapes.at(-8.0 + i * 2.0, 6.4, 0))
	many(Shapes.ball(0.16, 0.32), bulbs, glow)


## Street lamps in the village: they light the road at night.
func _lamps() -> void:
	var bulb := Shapes.glow(Color(1.0, 0.8, 0.5))
	shining.append(bulb)
	var poles: Array[Transform3D] = []
	var bulbs: Array[Transform3D] = []
	for i in 13:
		var side := 1.0 if i % 2 else -1.0
		var spot := road.at(-190.0 + i * 31.0, side * (RAIL + 0.9))
		poles.append(spot * Shapes.at(0, 3.0, 0))
		bulbs.append(spot * Shapes.at(-side * 0.9, 6.45, 0))
		var lamp := OmniLight3D.new()
		lamp.position = spot * Vector3(-side * 1.6, 6.2, 0)
		lamp.omni_range = 21.0
		lamp.light_color = Color(1.0, 0.78, 0.5)
		lamp.distance_fade_enabled = true
		lamp.distance_fade_begin = 140.0
		add_child(lamp)
		lamps.append(lamp)
	many(Shapes.join([[Shapes.cone(0.06, 0.1, 7.2, 6), Shapes.at(0, 0, 0), Color(0.2, 0.21, 0.23)]]), poles)
	many(Shapes.box(1.7, 0.1, 0.24), bulbs, bulb)


func _scenery() -> void:
	var pine := Shapes.join([
		[Shapes.cone(0.16, 0.26, 1.6, 6), Shapes.at(0, 0.6, 0), Color(0.36, 0.25, 0.17)], [Shapes.cone(0.35, 1.9, 2.6), Shapes.at(0, 2.4, 0), Color(0.13, 0.27, 0.14)],
		[Shapes.cone(0.25, 1.5, 2.2), Shapes.at(0, 4.0, 0), Color(0.16, 0.32, 0.15)], [Shapes.cone(0.0, 1.0, 2.2), Shapes.at(0, 5.6, 0), Color(0.2, 0.38, 0.17)]])
	var round_ := Shapes.join([
		[Shapes.cone(0.15, 0.24, 2.4, 6), Shapes.at(0, 1.0, 0), Color(0.42, 0.33, 0.25)], [Shapes.ball(1.7, 2.9), Shapes.at(0, 3.2, 0), Color(0.45, 0.5, 0.17)],
		[Shapes.ball(1.2, 2.0), Shapes.at(0.9, 4.2, 0.4), Color(0.55, 0.55, 0.2)], [Shapes.ball(1.0, 1.7), Shapes.at(-0.8, 4.3, -0.5), Color(0.5, 0.53, 0.18)]])
	var stone := Shapes.join([[Shapes.ball(0.9, 1.1, 6, 3), Shapes.at(0, 0.1, 0), Color(0.5, 0.46, 0.42)], [Shapes.ball(0.5, 0.7, 6, 3), Shapes.at(0.8, 0, 0.3), Color(0.55, 0.5, 0.46)]])
	var blades := []
	for i in 5:
		blades.append([Shapes.cone(0.0, 0.06, 0.55, 3), Shapes.at(sin(i * 2.4) * 0.2, 0.2, cos(i * 2.4) * 0.2, Vector3(cos(i * 2.4) * 18.0, 0, -sin(i * 2.4) * 18.0)), Color(0.42, 0.52, 0.2)])
	var tuft := Shapes.join(blades)
	#         mesh, seed, spacing, cover, clumps, lowest, highest, steepest, distance, smallest, largest
	for kind: Array in [[pine, 1, 7.0, 0.5, 60.0, 14.0, 130.0, 34.0, 150.0, 0.8, 1.7], [round_, 2, 9.0, 0.35, 45.0, 4.5, 30.0, 24.0, 130.0, 0.8, 1.5],
			[stone, 3, 13.0, 0.25, 0.0, 1.5, 200.0, 60.0, 110.0, 0.4, 1.8], [tuft, 4, 2.3, 0.6, 14.0, 4.0, 80.0, 30.0, 12.0, 0.9, 1.9]]:
		var strewn := BcScatter.new()
		strewn.mesh = kind[0]
		strewn.terrain = ground
		strewn.scatter_seed = kind[1]
		strewn.spacing = kind[2]
		strewn.cover = kind[3]
		strewn.clump_size = kind[4]
		strewn.lowest = kind[5]
		strewn.highest = kind[6]
		strewn.steepest = kind[7]
		strewn.load_distance = kind[8]
		strewn.smallest = kind[9]
		strewn.largest = kind[10]
		strewn.cell_size = 32.0 if kind[0] == tuft else 96.0
		strewn.wait_distance = 1000.0
		strewn.shadows = kind[0] != tuft
		strewn.follow = ground.follow
		if kind[0] != tuft: # The camera swings over the rail in a slide, and a tree there would be in the way.
			strewn.only = func(place: Vector3, _up: Vector3) -> bool: return not road.covers(place.x, place.z, 9.5)
		add_child(strewn)
		outside.append(kind[0].surface_get_material(0))
	_houses()
	_lamps()
	_lighthouse()
	_balloons()


func _houses() -> void:
	var window := Shapes.glow(Color(1.0, 0.78, 0.4))
	shining.append(window)
	var lit: Array[Transform3D] = []
	var random := RandomNumberGenerator.new()
	random.seed = 8
	for i in 26:
		var along := -190.0 + i * 15.0
		var side := (1.0 if i % 2 else -1.0) * random.randf_range(21.0, 30.0)
		var spot := road.at(along, side)
		var place := ground.on_ground(spot.origin)
		if place.y < 3.5:
			continue
		var wide := random.randf_range(6.0, 9.0)
		var high := random.randf_range(3.2, 6.0)
		var wall: Color = [Color(0.93, 0.88, 0.78), Color(0.86, 0.62, 0.45), Color(0.75, 0.82, 0.85), Color(0.9, 0.78, 0.55)][random.randi() % 4]
		var house := MeshInstance3D.new()
		var roof := PrismMesh.new()
		roof.size = Vector3(wide + 0.8, 2.4, 8.0)
		house.mesh = Shapes.join([[Shapes.box(wide, high + 3.0, 7.0), Shapes.at(0, high / 2.0 - 1.5, 0), wall], [roof, Shapes.at(0, high + 1.2, 0), Color(0.62, 0.26, 0.18)],
			[Shapes.box(0.8, 1.8, 0.8), Shapes.at(wide * 0.25, high + 1.8, 1.5), Color(0.5, 0.36, 0.3)]])
		house.transform = Transform3D(Basis(Vector3.UP, spot.basis.get_euler().y + PI / 2.0), place)
		add_child(house)
		for x: float in [-0.28, 0.28]:
			for y in range(1, int(high), 2):
				for z: float in [-3.52, 3.52]:
					lit.append(house.transform * Shapes.at(x * wide, y + 0.6, z))
	many(Shapes.box(1.0, 1.1, 0.06), lit, window)


func _lighthouse() -> void:
	var foot := ground.on_ground(Vector3(-395, 0, -60))
	foot.y = maxf(foot.y, 1.0)
	var parts := []
	for i in 5:
		parts.append([Shapes.cone(2.9 - i * 0.35, 3.25 - i * 0.35, 5.0, 16), Shapes.at(0, 2.0 + i * 5.0, 0), Color(0.93, 0.92, 0.88) if i % 2 else Color(0.8, 0.2, 0.16)])
	parts.append([Shapes.cone(2.1, 2.1, 0.4, 16), Shapes.at(0, 24.7, 0), Color(0.2, 0.2, 0.22)])
	parts.append([Shapes.cone(0.0, 1.7, 1.8, 16), Shapes.at(0, 28.0, 0), Color(0.8, 0.2, 0.16)])
	parts.append([Shapes.ball(9.0, 7.0, 9, 4), Shapes.at(0, -2.5, 0), Color(0.45, 0.42, 0.4)])
	var tower := MeshInstance3D.new()
	tower.name = "Lighthouse"
	tower.mesh = Shapes.join(parts)
	tower.position = foot
	add_child(tower)
	var lamp := Shapes.glow(Color(1.0, 0.93, 0.7))
	shining.append(lamp)
	var bulb := MeshInstance3D.new()
	bulb.mesh = Shapes.cone(1.2, 1.2, 2.2, 12)
	bulb.material_override = lamp
	bulb.position = Vector3(0, 26.0, 0)
	tower.add_child(bulb)


func _balloons() -> void:
	var colors := [Color(0.9, 0.35, 0.2), Color(0.95, 0.75, 0.25), Color(0.3, 0.55, 0.75), Color(0.75, 0.3, 0.5), Color(0.9, 0.9, 0.85)]
	for i in 7:
		var color: Color = colors[i % 5]
		var balloon := MeshInstance3D.new()
		balloon.name = "Balloon%d" % i
		balloon.mesh = Shapes.join([[Shapes.ball(6.0, 13.0, 14, 9), Shapes.at(0, 9.0, 0), color], [Shapes.cone(3.6, 1.0, 4.6, 14), Shapes.at(0, 2.2, 0), color.darkened(0.15)],
			[Shapes.cone(6.05, 6.05, 1.6, 14), Shapes.at(0, 9.0, 0), color.lightened(0.5)], [Shapes.box(1.6, 1.3, 1.6), Shapes.at(0, -2.4, 0), Color(0.45, 0.3, 0.2)]])
		var look := Shapes.paint(0.8)
		look.emission_enabled = true
		look.emission = color
		look.emission_energy_multiplier = 0.0
		shining.append(look)
		balloon.mesh.surface_set_material(0, look)
		var turn := i * 0.9 + 1.0
		balloon.position = Vector3(cos(turn) * (330.0 + 40.0 * (i % 3)), 85.0 + 17.0 * (i % 4), sin(turn) * (330.0 + 40.0 * (i % 3)))
		add_child(balloon)


## How much everything that shines gives: 0 by day, 1 at night.
func light_up(strength: float) -> void:
	for lamp in lamps:
		lamp.visible = strength > 0.01
		lamp.light_energy = strength * 5.0
	for look in shining:
		look.emission_energy_multiplier = strength * (0.55 if look.vertex_color_use_as_albedo else 3.0)
