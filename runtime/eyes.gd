extends RefCounted
## Tells in words what is in a picture, for shot --describe, and where two pictures differ, for shot --baseline.
##
## The scene is drawn a second time with one plain color for each node. So this knows exactly what can be seen and how much of
## it, also behind other things, without recognizing anything.

const STEP := 17 # Between two values of a color. 51, 68 ... 255: dark ones are not exact enough on the Mobile renderer.
const LEVELS := 13
const MOST := LEVELS * LEVELS * LEVELS - 1
const GRID := 2 # Every second pixel in both directions is enough.
const LISTED := 30

var tree: SceneTree
var _nodes: Array[Node] = [] # The number of a color is the place in this list.


func _init(scene_tree: SceneTree) -> void:
	tree = scene_tree


#region what can be seen

## Draws the scene with a color for each node. The game must stand still, and looks as before afterwards.
func _drawn_as_numbers() -> Image:
	var root := tree.root
	var shown: Array[Node] = []
	_collect(root, shown)
	var camera := root.get_camera_3d()
	if shown.size() > MOST: # The nearest ones, so that what is left out is small.
		var from := camera.global_position if camera else Vector3.ZERO
		var near := func(node: Node) -> float: return from.distance_squared_to(node.global_position) if node is Node3D else 0.0
		shown.sort_custom(func(a: Node, b: Node) -> bool: return near.call(a) < near.call(b))
		shown.resize(MOST)
	_nodes = shown

	var undo: Array[Callable] = []
	var set_for_now := func(object: Object, name: StringName, value: Variant) -> void:
		undo.append(object.set.bind(name, object.get(name)))
		object.set(name, value)
	var flat := Shader.new()
	flat.code = "shader_type canvas_item; render_mode unshaded; uniform vec4 number; void fragment() { COLOR = vec4(number.rgb, step(0.5, COLOR.a)); }"
	for i in shown.size():
		var node := shown[i]
		if node is GeometryInstance3D:
			var paint := StandardMaterial3D.new()
			paint.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
			paint.cull_mode = BaseMaterial3D.CULL_DISABLED
			paint.disable_fog = true
			paint.albedo_color = _color_of(i)
			if node is SpriteBase3D or node is Label3D:
				paint.billboard_mode = node.billboard
			set_for_now.call(node, &"material_override", paint)
			set_for_now.call(node, &"material_overlay", null)
			set_for_now.call(node, &"transparency", 0.0)
		else:
			var paint := ShaderMaterial.new()
			paint.shader = flat
			paint.set_shader_parameter(&"number", _color_of(i))
			set_for_now.call(node, &"material", paint)
			set_for_now.call(node, &"use_parent_material", false)
	for node in tree.root.find_children("*", "CanvasModulate", true, false):
		set_for_now.call(node, &"color", Color.WHITE)
	for node in tree.root.find_children("*", "GPUParticles3D", true, false) + tree.root.find_children("*", "CPUParticles3D", true, false):
		set_for_now.call(node, &"layers", 0)

	for node in tree.get_nodes_in_group(&"bouldercat_look"): # BcLook would change the numbers.
		set_for_now.call(node, &"visible", false)
	if camera:
		var plain := Environment.new()
		plain.background_mode = Environment.BG_COLOR
		plain.background_color = Color.BLACK
		plain.ambient_light_source = Environment.AMBIENT_SOURCE_DISABLED
		set_for_now.call(camera, &"environment", plain)
		set_for_now.call(camera, &"attributes", CameraAttributesPractical.new())
		set_for_now.call(camera, &"compositor", Compositor.new())
	for setting: Array in [[&"msaa_2d", 0], [&"msaa_3d", 0], [&"screen_space_aa", 0], [&"use_taa", false], [&"use_debanding", false], [&"scaling_3d_mode", 0], [&"scaling_3d_scale", 1.0]]:
		if root.get(setting[0]) != setting[1]:
			set_for_now.call(root, setting[0], setting[1])
	RenderingServer.force_draw(false)
	var image := root.get_texture().get_image()
	undo.reverse()
	for back in undo:
		back.call()
	RenderingServer.force_draw(false) # So that a picture that is made now is a normal one again.
	return image


func _collect(node: Node, result: Array[Node]) -> void:
	if node is Window and node != tree.root or node is SubViewport:
		return
	if (node is CanvasLayer or node is Node3D or node is CanvasItem) and not node.visible:
		return
	if node is CanvasItem and node.modulate.a < 0.05:
		return
	if node is GeometryInstance3D and not (node is GPUParticles3D or node is CPUParticles3D) or node is CanvasItem and not (node is CanvasModulate or node is GPUParticles2D or node is CPUParticles2D):
		result.append(node)
	for child in node.get_children():
		_collect(child, result)


func _color_of(number: int) -> Color:
	return Color8(51 + number % LEVELS * STEP, 51 + number / LEVELS % LEVELS * STEP, 51 + number / (LEVELS * LEVELS) * STEP)


## The number of each looked at pixel, -1 where there is nothing of a node. Row by row.
func _numbers(image: Image) -> PackedInt32Array:
	image.convert(Image.FORMAT_RGB8)
	var data := image.get_data()
	var width := image.get_width()
	var result := PackedInt32Array()
	var wide := width / GRID
	var high := image.get_height() / GRID
	result.resize(wide * high)
	var count := _nodes.size()
	var at := 0
	for y in high:
		var from := y * GRID * width * 3
		for x in wide:
			var r := data[from] - 51 + 3
			var g := data[from + 1] - 51 + 3
			var b := data[from + 2] - 51 + 3
			from += GRID * 3
			var number := -1
			if r >= 0 and g >= 0 and b >= 0 and r % STEP < 7 and g % STEP < 7 and b % STEP < 7: # Otherwise a soft edge.
				number = r / STEP + (g / STEP + b / STEP * LEVELS) * LEVELS
				if number >= count:
					number = -1
			result[at] = number
			at += 1
	return result


## What can be seen in a picture: the nodes, how much of the screen each takes, where, and in which color.
func describe(picture: Image) -> Dictionary:
	var image := picture.duplicate() as Image
	image.convert(Image.FORMAT_RGB8)
	var numbers := _numbers(_drawn_as_numbers())
	var width := image.get_width()
	var wide := width / GRID
	var high := image.get_height() / GRID
	if numbers.size() != wide * high:
		return {}
	var data := image.get_data()
	var count := _nodes.size()
	var pixels := PackedInt32Array()
	var sums := PackedInt64Array()
	var edges := PackedInt32Array() # Left, top, right, bottom.
	pixels.resize(count)
	sums.resize(count * 3)
	edges.resize(count * 4)
	for i in count:
		edges[i * 4] = wide
		edges[i * 4 + 1] = high
	var at := 0
	var empty := 0
	for y in high:
		var from := y * GRID * width * 3
		for x in wide:
			var i := numbers[at]
			at += 1
			if i < 0:
				empty += 1
			else:
				pixels[i] += 1
				sums[i * 3] += data[from]
				sums[i * 3 + 1] += data[from + 1]
				sums[i * 3 + 2] += data[from + 2]
				var e := i * 4
				if x < edges[e]:
					edges[e] = x
				if y < edges[e + 1]:
					edges[e + 1] = y
				if x > edges[e + 2]:
					edges[e + 2] = x
				edges[e + 3] = y
			from += GRID * 3

	var camera := tree.root.get_camera_3d()
	var groups := {} # Many of the same, such as coins, are one line.
	var names := {} # And what an add-on made for itself, such as the pieces of a landscape.
	for i in count:
		if pixels[i] == 0:
			continue
		var node := _nodes[i]
		var parent := node.get_parent()
		var key := "%d %s %s" % [parent.get_instance_id(), node.get_class(), _look_of(node)]
		if parent.scene_file_path and parent.get_parent(): # Copies of a small scene, such as coin.tscn.
			key = "%d %s %s" % [parent.get_parent().get_instance_id(), parent.scene_file_path, node.name]
		var maker := _made_by_add_on(node)
		if maker:
			key = str(maker.get_instance_id())
			names[key] = maker
		groups.get_or_add(key, []).append(i)
	var seen: Array[Dictionary] = []
	var to_game := tree.root.get_visible_rect().size / Vector2(image.get_size())
	for key: String in groups:
		var members: Array = groups[key]
		for part: Array in [members] if members.size() > 4 or key in names else members.map(func(i: int) -> Array: return [i]):
			var total := 0
			var color := Vector3.ZERO
			var area := Rect2i(edges[part[0] * 4], edges[part[0] * 4 + 1], 0, 0)
			for i: int in part:
				total += pixels[i]
				color += Vector3(sums[i * 3], sums[i * 3 + 1], sums[i * 3 + 2])
				area = area.expand(Vector2i(edges[i * 4], edges[i * 4 + 1])).expand(Vector2i(edges[i * 4 + 2] + 1, edges[i * 4 + 3] + 1))
			color /= total
			var node := _nodes[part[0]]
			var place := Rect2(Vector2(area.position * GRID) * to_game, Vector2(area.size * GRID) * to_game)
			var path := str(tree.root.get_path_to(node))
			if key in names:
				path = str(tree.root.get_path_to(names[key]))
			elif part.size() > 1:
				var parent := node.get_parent()
				path = "%s/*/%s" % [tree.root.get_path_to(parent.get_parent()), node.name] if parent.scene_file_path and parent.get_parent() else "%s/*" % tree.root.get_path_to(parent)
			var entry := {
				"path": path, "type": node.get_class() if key not in names else str(names[key].get_script().get_global_name()),
				"part": snappedf(float(total) / numbers.size(), 0.0001), "x": roundi(place.position.x), "y": roundi(place.position.y), "width": roundi(place.size.x), "height": roundi(place.size.y),
				"color": "#" + Color8(int(color.x), int(color.y), int(color.z)).to_html(false),
			}
			if key in names:
				pass
			elif part.size() > 1:
				entry["count"] = part.size()
				entry["at"] = part.slice(0, 12).map(func(i: int) -> Vector2: return (Vector2(edges[i * 4] + edges[i * 4 + 2], edges[i * 4 + 1] + edges[i * 4 + 3]) * GRID / 2.0 * to_game).round())
			elif node is Node3D and camera:
				entry["distance"] = snappedf(camera.global_position.distance_to(node.global_transform * node.get_aabb().get_center()), 0.1)
			if node is Label or node is Button or node is RichTextLabel or node is Label3D:
				entry["text"] = str(node.text).left(60)
			seen.append(entry)
	seen.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.part > b.part)
	var result := {"seen": seen.slice(0, LISTED), "empty": snappedf(float(empty) / numbers.size(), 0.001), "light": _light(data, width, high)}
	if seen.size() > LISTED:
		result["smaller"] = seen.size() - LISTED
	var missing := _not_seen(pixels)
	if missing:
		result["not_seen"] = missing
	var advice := _advice(result.light, pixels, numbers.size())
	if advice:
		result["advice"] = advice
	return result


## How much of the picture these nodes take, and what is in front of them when that is nothing. area: their place on the screen.
func who(nodes: Array[Node], area: Rect2) -> Dictionary:
	RenderingServer.force_draw(false)
	var image := tree.root.get_texture().get_image()
	image.convert(Image.FORMAT_RGB8)
	var numbers := _numbers(_drawn_as_numbers())
	var width := image.get_width()
	var wide := width / GRID
	var high := image.get_height() / GRID
	if numbers.size() != wide * high:
		return {"part": -1.0}
	var ours := {}
	for i in _nodes.size():
		if _nodes[i] in nodes:
			ours[i] = true
	var to_picture := Vector2(image.get_size()) / tree.root.get_visible_rect().size / GRID
	var box := Rect2i(Rect2(area.position * to_picture, area.size * to_picture)).grow(6).intersection(Rect2i(0, 0, wide, high))
	var data := image.get_data()
	var count := 0
	var there := {}
	var its := Vector3.ZERO
	var around := Vector3.ZERO
	var others := 0
	var lowest := Vector3.ONE * 255.0
	var highest := Vector3.ZERO
	for y in high:
		for x in wide:
			var mine: bool = numbers[y * wide + x] in ours
			if not mine and not box.has_point(Vector2i(x, y)):
				continue
			var from := (y * width + x) * GRID * 3
			var color := Vector3(data[from], data[from + 1], data[from + 2])
			if mine:
				count += 1
				its += color
				lowest = lowest.min(color)
				highest = highest.max(color)
			else:
				var number := numbers[y * wide + x]
				there[number] = there.get(number, 0) + 1
				others += 1
				around += color
	var result := {"part": snappedf(float(count) / numbers.size(), 0.00001), "pixels": count * GRID * GRID, "covered_by": null}
	if count:
		its /= count
		result.color = "#" + Color8(int(its.x), int(its.y), int(its.z)).to_html(false)
		if others:
			around /= others
			if its.distance_to(around) < 14.0 and (highest - lowest).length() < 60.0: # Otherwise there is something on it, such as a text.
				result.like = "#" + Color8(int(around.x), int(around.y), int(around.z)).to_html(false)
		return result
	var most := 0
	for number: int in there:
		if number >= 0 and there[number] > most and there[number] > others * 0.3:
			most = there[number]
			result.covered_by = _nodes[number]
	return result


func _made_by_add_on(node: Node) -> Node:
	while node and node.owner == null:
		node = node.get_parent()
		var script := node.get_script() as Script if node else null
		if script and script.resource_path.begins_with("res://addons/"):
			return node
	return null


func _look_of(node: Node) -> int:
	var look: Variant = null
	if node is MeshInstance3D or node is MeshInstance2D:
		look = node.mesh
	elif node is MultiMeshInstance3D or node is MultiMeshInstance2D:
		look = node.multimesh.mesh if node.multimesh else null
	elif node is Sprite2D or node is Sprite3D or node is TextureRect:
		look = node.texture
	elif node.get_script():
		look = node.get_script()
	else:
		return node.get_instance_id() if node is Control else 0
	return look.get_instance_id() if look else 0


# Characters of which nothing is in the picture: behind a wall, out of view, or without anything to draw.
func _not_seen(pixels: PackedInt32Array) -> Array[String]:
	var visible := {}
	for i in _nodes.size():
		if pixels[i] > 0:
			var node := _nodes[i]
			while node:
				visible[node] = true
				node = node.get_parent()
	var result: Array[String] = []
	for kind: String in ["CharacterBody3D", "CharacterBody2D"]:
		for node in tree.root.find_children("*", kind, true, false):
			if node not in visible and result.size() < 10:
				result.append(str(tree.root.get_path_to(node)))
	return result

#endregion
#region light

# Numbers about the whole picture, each from 0 to 1.
func _light(data: PackedByteArray, width: int, high: int) -> Dictionary:
	var counts := PackedInt32Array()
	counts.resize(256)
	var total := 0
	var white := 0
	# How colorful: after Hasler and Süsstrunk, "Measuring colourfulness in natural images" (2003).
	var rg_sum := 0.0
	var yb_sum := 0.0
	var rg_square := 0.0
	var yb_square := 0.0
	for y in range(0, high * GRID, GRID * 2):
		for x in range(0, width - 1, GRID * 2):
			var at := (y * width + x) * 3
			var r := data[at]
			var g := data[at + 1]
			var b := data[at + 2]
			counts[(r * 54 + g * 183 + b * 19) >> 8] += 1
			white += int(r > 251 and g > 251 and b > 251)
			total += 1
			var rg := float(r - g)
			var yb := 0.5 * (r + g) - b
			rg_sum += rg
			yb_sum += yb
			rg_square += rg * rg
			yb_square += yb * yb
	var bright := 0.0
	var gone := 0
	var marks := [0.002, 0.05, 0.95, 0.998].map(func(share: float) -> float: return share * total)
	var found := []
	for value in 256:
		bright += value * counts[value]
		gone += counts[value]
		while found.size() < 4 and gone >= marks[found.size()]:
			found.append(value)
	var spread := sqrt(maxf(0.0, rg_square / total - pow(rg_sum / total, 2)) + maxf(0.0, yb_square / total - pow(yb_sum / total, 2)))
	var middle := sqrt(pow(rg_sum / total, 2) + pow(yb_sum / total, 2))
	return {
		"brightness": snappedf(bright / total / 255.0, 0.001), "contrast": snappedf((found[2] - found[1]) / 255.0, 0.001), "range": snappedf((found[3] - found[0]) / 255.0, 0.001),
		"black": snappedf((counts[0] + counts[1] + counts[2] + counts[3] + counts[4]) / float(total), 0.001), "white": snappedf(white / float(total), 0.001),
		"colorful": snappedf(minf(1.0, (spread + 0.3 * middle) / 109.0), 0.001),
	}


# What usually makes a game look better, and isn't done here. Taste is up to the maker, so these are no problems.
func _advice(light: Dictionary, pixels: PackedInt32Array, total: int) -> Array[String]:
	var result: Array[String] = []
	if light.range < 0.12:
		result.append("Everything has almost the same brightness. Make what matters lighter or darker than what is behind it.")
	elif light.contrast < 0.03:
		result.append("Nearly the whole picture is one plain color. A background with some shapes, lines or light makes it look finished.")
	elif light.black > 0.5:
		result.append("More than half of the picture is black. If that is not on purpose, add light, or a sky as ambient light.")
	elif light.white > 0.2:
		result.append("A large part is pure white, so no shapes are left there. Lower the light, or use tonemap_mode = 4 (AgX).")
	var root := tree.root
	var blurry: Array[String] = []
	var bare: Array[String] = []
	var bare_pixels := 0
	for i in _nodes.size():
		if pixels[i] == 0:
			continue
		if _is_blurry(_nodes[i]):
			blurry.append(str(root.get_path_to(_nodes[i])))
		elif _is_bare(_nodes[i]):
			bare.append(str(root.get_path_to(_nodes[i])))
			bare_pixels += pixels[i]
	if blurry:
		result.append("Small pictures are drawn large and blurry, such as %s. For pixel art set rendering/textures/canvas_textures/default_texture_filter=0 in project.godot." % blurry[0])
	if bare_pixels > 0.1 * total:
		result.append("%d things have no material, so they are plain white, such as %s. Give them a StandardMaterial3D with a color." % [bare.size(), bare[0]] if bare.size() > 1 else "%s has no material, so it is plain white. Give it a StandardMaterial3D with a color." % bare[0])
	var camera := root.get_camera_3d()
	if camera == null or not _nodes.any(func(node: Node) -> bool: return node is GeometryInstance3D):
		return result
	var world := camera.get_world_3d()
	var air := camera.environment if camera.environment else world.environment if world.environment else world.fallback_environment
	if air == null:
		return result + (["There is no Environment. Add a WorldEnvironment with a sky (background_mode = 2) for light from all sides, and tonemap_mode = 4 (AgX)."] as Array[String])
	if air.tonemap_mode == Environment.TONE_MAPPER_LINEAR:
		result.append("Bright colors are cut off, because the tone mapping is linear. Set tonemap_mode = 4 (AgX) in the Environment.")
	if air.background_mode != Environment.BG_SKY and air.ambient_light_source in [Environment.AMBIENT_SOURCE_BG, Environment.AMBIENT_SOURCE_DISABLED]:
		result.append("Shadows get no light from around. Use a sky (background_mode = 2), or ambient_light_source = 2 with a color.")
	var lights := root.find_children("*", "Light3D", true, false).filter(func(lamp: Light3D) -> bool: return lamp.is_visible_in_tree() and lamp.light_energy > 0.0)
	if not lights.is_empty() and not lights.any(func(lamp: Light3D) -> bool: return lamp.shadow_enabled):
		result.append("No light casts a shadow, so things seem to float. Set shadow_enabled = true on the DirectionalLight3D.")
	if RenderingServer.get_current_rendering_method() == "forward_plus" and not air.ssao_enabled and not air.sdfgi_enabled:
		result.append("Corners have no soft shade. Set ssao_enabled = true in the Environment.")
	if root.msaa_3d == Viewport.MSAA_DISABLED and root.screen_space_aa == Viewport.SCREEN_SPACE_AA_DISABLED and not root.use_taa and root.scaling_3d_mode in [Viewport.SCALING_3D_MODE_BILINEAR, Viewport.SCALING_3D_MODE_FSR]:
		result.append("Edges are jagged. Set rendering/anti_aliasing/quality/msaa_3d=1 in project.godot, or screen_space_aa=1, which costs less.")
	return result

# Pixel art of which the pixels run into each other.
func _is_blurry(node: Node) -> bool:
	var picture: Texture2D = node.texture if node is Sprite2D or node is TextureRect else null
	if picture == null or picture is not ImageTexture and picture is not CompressedTexture2D and picture is not AtlasTexture or maxi(picture.get_width(), picture.get_height()) > 64:
		return false
	var filter := (node as CanvasItem).texture_filter
	var above := node
	while filter == CanvasItem.TEXTURE_FILTER_PARENT_NODE:
		above = above.get_parent()
		if above is not CanvasItem:
			filter = [CanvasItem.TEXTURE_FILTER_NEAREST, CanvasItem.TEXTURE_FILTER_LINEAR, CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS, CanvasItem.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS][tree.root.canvas_item_default_texture_filter]
		else:
			filter = above.texture_filter
	var drawn: Vector2 = (node as CanvasItem).get_global_transform_with_canvas().get_scale() * (node.size / picture.get_size() if node is TextureRect else Vector2.ONE)
	if tree.root.content_scale_mode == Window.CONTENT_SCALE_MODE_CANVAS_ITEMS:
		drawn *= Vector2(tree.root.size) / tree.root.get_visible_rect().size
	return filter not in [CanvasItem.TEXTURE_FILTER_NEAREST, CanvasItem.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS, CanvasItem.TEXTURE_FILTER_NEAREST_WITH_MIPMAPS_ANISOTROPIC] and minf(drawn.x, drawn.y) >= 2.0


# A mesh in 3D without any material.
func _is_bare(node: Node) -> bool:
	if node is CSGShape3D:
		return node is CSGPrimitive3D and node.get(&"material") == null and node.material_override == null
	if node is not MeshInstance3D or node.mesh == null or node.material_override:
		return false
	return range(node.mesh.get_surface_count()).all(func(i: int) -> bool: return node.get_active_material(i) == null)

#endregion
#region comparing

## Where two pictures differ, and what is there now. Also makes a picture in which that is marked.
func compare(before: Image, now: Image, marked: String) -> Dictionary:
	var width := now.get_width()
	var height := now.get_height()
	var old := before.duplicate() as Image
	var new := now.duplicate() as Image
	old.convert(Image.FORMAT_RGB8)
	new.convert(Image.FORMAT_RGB8)
	var a := old.get_data()
	var b := new.get_data()
	if a == b:
		return {"different": 0.0, "places": []}
	const BLOCK := 16
	const VISIBLE := 12 # Of 255. Less is noise, such as the last digit of a graphics card.
	var columns := ceili(width / float(BLOCK))
	var rows := ceili(height / float(BLOCK))
	var blocks := PackedInt32Array()
	blocks.resize(columns * rows)
	var changed := 0
	var at := 0
	for y in height:
		var row := y / BLOCK * columns
		for x in width:
			if absi(a[at] - b[at]) > VISIBLE or absi(a[at + 1] - b[at + 1]) > VISIBLE or absi(a[at + 2] - b[at + 2]) > VISIBLE:
				blocks[row + x / BLOCK] += 1
				changed += 1
			at += 3
	var numbers := _numbers(_drawn_as_numbers())
	var places: Array[Dictionary] = []
	for start in blocks.size():
		if blocks[start] == 0:
			continue
		# Blocks that touch are one place.
		var area := Rect2i(start % columns, start / columns, 1, 1)
		var pixels := 0
		var there := {}
		var todo := PackedInt32Array([start])
		while not todo.is_empty():
			var block := todo[-1]
			todo.resize(todo.size() - 1)
			if blocks[block] == 0:
				continue
			pixels += blocks[block]
			blocks[block] = 0
			var column := block % columns
			var line := block / columns
			area = area.merge(Rect2i(column, line, 1, 1))
			_count_nodes(numbers, a, b, width, Rect2i(column * BLOCK, line * BLOCK, BLOCK, BLOCK).intersection(Rect2i(0, 0, width, height)), VISIBLE, there)
			for dy in range(maxi(0, line - 1), mini(rows, line + 2)):
				for dx in range(maxi(0, column - 1), mini(columns, column + 2)):
					if blocks[dy * columns + dx]:
						todo.append(dy * columns + dx)
		var ordered := there.keys()
		ordered.sort_custom(func(one: int, other: int) -> bool: return there[one] > there[other])
		var place := Rect2i(area.position * BLOCK, area.size * BLOCK).intersection(Rect2i(0, 0, width, height))
		places.append({"x": place.position.x, "y": place.position.y, "width": place.size.x, "height": place.size.y, "part": snappedf(pixels / float(width * height), 0.00001), "now_there": ordered.slice(0, 4).map(func(i: int) -> String: return str(tree.root.get_path_to(_nodes[i])) if i >= 0 else "nothing")})
	places.sort_custom(func(one: Dictionary, other: Dictionary) -> bool: return one.part > other.part)
	_mark(new, a, b, places, VISIBLE).save_png(marked)
	var to_game := tree.root.get_visible_rect().size / Vector2(width, height) # As in describe().
	for place in places:
		for side: Array in [["x", to_game.x], ["width", to_game.x], ["y", to_game.y], ["height", to_game.y]]:
			place[side[0]] = roundi(place[side[0]] * side[1])
	return {"different": snappedf(changed / float(width * height), 0.00001), "places": places.slice(0, 10), "marked": marked}


func _count_nodes(numbers: PackedInt32Array, a: PackedByteArray, b: PackedByteArray, width: int, area: Rect2i, limit: int, there: Dictionary) -> void:
	for y in range(area.position.y, area.end.y - GRID + 1, GRID):
		for x in range(area.position.x, area.end.x - GRID + 1, GRID):
			var at := (y * width + x) * 3
			if absi(a[at] - b[at]) > limit or absi(a[at + 1] - b[at + 1]) > limit or absi(a[at + 2] - b[at + 2]) > limit:
				var number := numbers[y / GRID * (width / GRID) + x / GRID]
				there[number] = there.get(number, 0) + 1


# The new picture in grey, with color only where it changed, and a frame around each place.
func _mark(image: Image, a: PackedByteArray, b: PackedByteArray, places: Array[Dictionary], limit: int) -> Image:
	var data := b.duplicate()
	for at in range(0, data.size(), 3):
		if absi(a[at] - b[at]) <= limit and absi(a[at + 1] - b[at + 1]) <= limit and absi(a[at + 2] - b[at + 2]) <= limit:
			var grey := (b[at] + b[at + 1] + b[at + 2]) / 6 + 30
			data[at] = grey
			data[at + 1] = grey
			data[at + 2] = grey
	var result := Image.create_from_data(image.get_width(), image.get_height(), false, Image.FORMAT_RGB8, data)
	for place in places.slice(0, 10):
		var area := Rect2i(place.x, place.y, place.width, place.height).grow(2)
		for side: Rect2i in [Rect2i(area.position, Vector2i(area.size.x, 2)), Rect2i(area.position, Vector2i(2, area.size.y)), Rect2i(area.position.x, area.end.y - 2, area.size.x, 2), Rect2i(area.end.x - 2, area.position.y, 2, area.size.y)]:
			result.fill_rect(side, Color.MAGENTA)
	return result

#endregion


# --------------------------------------------------------------------------------------------------------------------------
# Can it be read?

const SMALLEST := 18.0 # Pixels from the lowest to the highest part of the letters, on a screen of 1080. Xbox Accessibility Guideline 101, for a PC.
const LARGE := 24.0 # From this size of the letters on, less contrast is enough. 18 points, WCAG 2.
const CONTRAST := 4.5 # WCAG 2, success criterion 1.4.3.
const CONTRAST_OF_LARGE := 3.0
const NEAR := 15 # As far as this, of 255, a pixel has the color of the letters.


## Texts with letters that are too small, or too much like what is behind them. texts: {"control", "name", "area"}.
func hard_to_read(texts: Array, picture: Image) -> Array[Dictionary]:
	var found: Array[Dictionary] = []
	var small: Array[String] = []
	var smallest := INF
	picture = picture.duplicate()
	picture.convert(Image.FORMAT_RGBA8)
	var data := picture.get_data()
	var whole := Rect2i(Vector2i.ZERO, picture.get_size())
	var to_picture := Vector2(picture.get_size()) / tree.root.get_visible_rect().size
	var window := Vector2(tree.root.size)
	var in_window := window / Vector2(picture.get_size()) # The picture is smaller with black bars, and with stretch mode viewport.
	var to_1080 := minf(in_window.x, in_window.y) * 1080.0 / minf(window.x, window.y)
	for text: Dictionary in texts:
		var control: Control = text.control
		var area := Rect2i((text.area as Rect2).position * to_picture, (text.area as Rect2).size * to_picture).intersection(whole)
		if area.size.x < 4 or area.size.y < 4:
			continue
		var letters := _letters_of(control)
		var turned := control.get_global_transform_with_canvas()
		var scaled := turned.get_scale().y * to_picture.y * to_1080
		var high: float = letters.font.get_height(letters.size) * scaled
		if high < SMALLEST - 0.5:
			small.append(text.name)
			smallest = minf(smallest, high)
		var needed := CONTRAST_OF_LARGE if letters.size * scaled >= LARGE else CONTRAST
		if letters.color.a <= 0.0 or absf(turned.get_rotation()) > 0.01 or letters.edge.a > 0.5 and _contrast(letters.color, letters.edge) >= needed:
			continue
		var contrast := _contrast_in(data, picture.get_width(), area, letters.color)
		if contrast < needed:
			found.append({"code": "layout_contrast", "message": "%s is hard to read: the contrast with what is behind it is %.1f, and %.1f is needed." % [text.name, floorf(contrast * 10.0) / 10.0, needed], "hint": "Give the letters another color, an outline (outline_size, font_outline_color), or a panel behind them."})
	if not small.is_empty():
		found.append({"code": "layout_small_text", "message": "The letters of %s%s are small: %d pixels high on a screen of 1920 x 1080, and at least %d is needed." % [", ".join(small.slice(0, 3)), " and %d more" % (small.size() - 3) if small.size() > 3 else "", floori(smallest), SMALLEST], "hint": "Raise font_size. When the window is large and all of it is small, set display/window/stretch/mode to canvas_items."})
	return found


# The font, the size and the color of the letters, and of the outline or shadow around them. A color with alpha 0 when there
# is none, or no telling.
func _letters_of(control: Control) -> Dictionary:
	var is_rich := control is RichTextLabel
	var settings: LabelSettings = control.label_settings if control is Label else null
	var result := {
		"font": settings.font if settings and settings.font else control.get_theme_font(&"normal_font" if is_rich else &"font"),
		"size": settings.font_size if settings else control.get_theme_font_size(&"normal_font_size" if is_rich else &"font_size"),
		"color": settings.font_color if settings else control.get_theme_color(&"default_color" if is_rich else &"font_color"),
	}
	var outline: int = settings.outline_size if settings else control.get_theme_constant(&"outline_size")
	if outline > 0:
		result["edge"] = settings.outline_color if settings else control.get_theme_color(&"font_outline_color")
	else:
		result["edge"] = settings.shadow_color if settings else Color.TRANSPARENT if control is Button else control.get_theme_color(&"font_shadow_color")
	if control is Button:
		if control.disabled: # That may be hard to read, says WCAG too.
			result.color = Color.TRANSPARENT
		elif control.button_pressed:
			result.color = control.get_theme_color(&"font_pressed_color")
		elif control.has_focus():
			result.color = control.get_theme_color(&"font_focus_color")
	elif is_rich and control.bbcode_enabled and "[" in control.text:
		result.color = Color.TRANSPARENT # It may have colors of its own.
	var shade := control.self_modulate
	var node: Node = control
	while node is CanvasItem:
		shade *= node.modulate
		node = node.get_parent()
	result.color = result.color * shade if shade.a > 0.9 else Color.TRANSPARENT # It is only just appearing, or going.
	return result


# How much the letters differ from what is behind them: from 1, the same, to 21, black on white.
func _contrast_in(data: PackedByteArray, width: int, area: Rect2i, letters: Color) -> float:
	var step := maxi(1, floori(sqrt(area.get_area() / 12000.0)))
	var counts := {} # Of each color, about: how often it is there, and the sum of its parts.
	var total := 0
	for y in range(area.position.y, area.end.y, step):
		for x in range(area.position.x, area.end.x, step):
			var at := (y * width + x) * 4
			var key := data[at] >> 3 << 10 | data[at + 1] >> 3 << 5 | data[at + 2] >> 3
			var sum: Array = counts.get_or_add(key, [0, 0, 0, 0])
			sum[0] += 1
			sum[1] += data[at]
			sum[2] += data[at + 1]
			sum[3] += data[at + 2]
			total += 1
	var colors: Array[Dictionary] = []
	var most := 0
	var behind := Color.BLACK
	for sum: Array in counts.values():
		var color := Color8(sum[1] / sum[0], sum[2] / sum[0], sum[3] / sum[0])
		colors.append({"color": color, "count": sum[0]})
		if sum[0] > most and not (letters.a >= 0.99 and _is_near(color, letters)):
			most = sum[0]
			behind = color
	var others := 0
	for one in colors:
		one["is_letter"] = letters.a >= 0.99 and _is_near(one.color, letters)
		others += 0 if one.is_letter else int(one.count)
	if others < total * 0.15: # Nearly everything has the color of the letters.
		return 1.0
	var written := behind.lerp(Color(letters, 1.0), letters.a)
	if most > others * 0.35: # One color behind it, and the edges of the letters.
		var contrast := _contrast(written, behind)
		if contrast >= CONTRAST:
			return contrast
		# An outline, a shadow or an icon can make it readable after all. So look at what differs the most.
		for one in colors:
			one["contrast"] = _contrast(one.color, behind)
		colors.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.contrast > b.contrast)
		var seen := 0
		for one in colors:
			seen += one.count
			if seen > total * 0.01:
				return maxf(contrast, one.contrast)
		return contrast
	# A picture or a landscape behind it: what holds for half of it.
	for one in colors:
		one["contrast"] = _contrast(one.color, one.color.lerp(Color(letters, 1.0), letters.a))
	colors.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.contrast < b.contrast)
	var passed := 0
	for one in colors:
		passed += 0 if one.is_letter else int(one.count)
		if passed * 2 >= others:
			return one.contrast
	return 21.0


func _is_near(a: Color, b: Color) -> bool:
	return absi(a.r8 - b.r8) <= NEAR and absi(a.g8 - b.g8) <= NEAR and absi(a.b8 - b.b8) <= NEAR


# The formula of WCAG 2.
func _contrast(a: Color, b: Color) -> float:
	var lights := [_light_of(a), _light_of(b)]
	return (maxf(lights[0], lights[1]) + 0.05) / (minf(lights[0], lights[1]) + 0.05)


func _light_of(color: Color) -> float:
	var linear := color.srgb_to_linear()
	return 0.2126 * linear.r + 0.7152 * linear.g + 0.0722 * linear.b
