extends RefCounted
## Says why something in a running game can't be seen, clicked or heard, why its script doesn't run, or why two things never
## touch. For the command "why".
##
## Each reason has the node that is to blame, and when it is a property, what it should be. When that value stands in the scene,
## the command can be repaired there; otherwise a script changed it.

const ALL_LAYERS := 0xFFFFFFFF
const NEAR := 1.0 # So far apart is still touching.
const MOST_DRAWERS := 40
const DRAWN: PackedStringArray = [ # What draws something by itself. Anything else needs _draw() in its script.
	"Sprite2D", "AnimatedSprite2D", "Polygon2D", "Line2D", "MeshInstance2D", "MultiMeshInstance2D", "TileMapLayer", "TileMap", "GPUParticles2D",
	"CPUParticles2D", "TouchScreenButton", "PointLight2D", "Label", "RichTextLabel", "BaseButton", "ColorRect", "TextureRect", "NinePatchRect", "Panel",
	"PanelContainer", "Range", "LineEdit", "TextEdit", "ItemList", "Tree", "TabContainer", "TabBar", "Separator", "GraphEdit", "VideoStreamPlayer",
	"SubViewportContainer", "MenuBar", "SplitContainer", "GeometryInstance3D", "GridMap",
]

var harness: SceneTree
var names: RefCounted # runtime/follow.gd, which finds nodes by their name.
var path := ""
var other := ""
var question := ""
var picture := false # Whether something is drawn, so that it can be looked at.
var view: Viewport # In which the node is drawn: the window, or a SubViewport.
var reasons: Array[Dictionary] = []
var answers := {}
var closest := INF # Of the two things: the distance between their shapes.
var closest_frame := 0
var overlapped := -1 # The first frame in which their shapes were over each other.
var noticed := -1 # And in which one of them noticed.
var passed := -1 # In which one went over the other in one step.
var places: Array = [] # Where they were in the frame before.
var played := {} # What made a sound.


func _init(tree: SceneTree, job: Dictionary) -> void:
	harness = tree
	path = job.node
	other = job.get("other", "")
	question = job.get("question", "")
	picture = job.get("picture", false)
	names = load((get_script() as Script).resource_path.get_base_dir() + "/follow.gd").new(tree, {"names": [path, other] if other else [path], "changes": true, "most": 0})
	if question == "touches":
		tree.physics_frame.connect(_watch_them)
	if question in ["", "heard"]:
		tree.process_frame.connect(_listen)


func _listen() -> void:
	var node: Node = names._node(path)
	for one: Node in ([node] if _is_player(node) else node.find_children("*", "", true, false).filter(_is_player)) if node else []:
		if one.playing:
			played[one] = true


func close() -> void:
	names.close()
	var node: Node = names._node(path)
	var second: Node = names._node(other) if other else null
	if node == null or (other and second == null):
		for one: String in [path, other]:
			if one and one in names.known and names._node(one) == null:
				harness._send({"event": "why", "gone": names.known[one]})
		return
	var facts := {"node": _name(node), "is": node.get_class()}
	if question == "seen" or question == "" and (_is_body(node) or not _drawers(node).is_empty()):
		_ask("seen", _seen.bind(node, facts))
	if question == "runs" or question == "" and [&"_process", &"_physics_process", &"_input"].any(node.has_method):
		_ask("runs", _runs.bind(node))
	if question == "clicked" or question == "" and node is BaseButton:
		_ask("clicked", _clicked.bind(node))
	if question == "heard" or question == "" and _is_player(node):
		_ask("heard", _heard.bind(node, facts))
	if question == "touches":
		facts.other = _name(second)
		_ask("touches", _touches.bind(node, second, facts))
	facts.merge({"event": "why", "answers": answers, "reasons": reasons})
	harness._send(facts)


func _ask(what: String, look: Callable) -> void:
	var before := reasons.size()
	look.call()
	for i in range(before, reasons.size()):
		reasons[i].question = what
	answers[what] = not reasons.slice(before).any(func(reason: Dictionary) -> bool: return reason.sure)


func _a(node: Node) -> String:
	return ("an " if node.get_class().left(1) in "AEIOU" else "a ") + node.get_class()


func _name(node: Node) -> String:
	return str(node.get_path()).trim_prefix("/root/")


# better: what the property should be, when that can be said.
func _because(node: Node, message: String, hint: String, property := "", better: Variant = null, sure := true) -> void:
	if reasons.any(func(reason: Dictionary) -> bool: return reason.message == message):
		return
	var reason := {"message": message, "hint": hint, "node": _name(node), "sure": sure}
	reason.merge(_place_of(node, property))
	if property:
		reason.property = property
		if better != null:
			reason.set = better if better is Dictionary and property in better else {property: better}
	reasons.append(reason)


## In which scene the node is, and whether the value it has now stands there.
func _place_of(node: Node, property: String) -> Dictionary:
	var scene_root := node.owner if node.owner else node
	if scene_root.scene_file_path.is_empty():
		return {}
	var result := {"scene": scene_root.scene_file_path, "path": str(scene_root.get_path_to(node))}
	if property.is_empty():
		return result
	var stored := _stored(scene_root.scene_file_path, result.path, property)
	if stored.is_empty() and node != scene_root and node.scene_file_path:
		stored = _stored(node.scene_file_path, ".", property)
	if stored.is_empty() and property in ["position", "rotation", "scale"]: # In 3D the scene has these together.
		stored = _stored(scene_root.scene_file_path, result.path, "transform")
		if stored:
			result.in_scene = node.transform.is_equal_approx(stored[0])
			return result
	if stored.is_empty():
		var script := node.get_script() as Script
		stored = [script.get_property_default_value(property) if script and property in script.get_script_property_list().map(func(p: Dictionary) -> String: return p.name) else ClassDB.class_get_property_default_value(node.get_class(), property)]
	result.in_scene = harness._same(harness._plain(stored[0]), harness._plain(node.get(property)))
	return result


func _stored(file: String, inside: String, property: String) -> Array:
	var scene := load(file) as PackedScene
	var state := scene.get_state() if scene else null
	while state:
		for i in state.get_node_count():
			if str(state.get_node_path(i)).trim_prefix("./") == inside:
				for k in state.get_node_property_count(i):
					if state.get_node_property_name(i, k) == property:
						return [state.get_node_property_value(i, k)]
		state = state.get_base_scene_state()
	return []


#region seen

func _seen(node: Node, facts: Dictionary) -> void:
	var drawers := _drawers(node)
	if drawers.is_empty():
		var shape := node.find_children("*", "CollisionShape2D", true, false).size() + node.find_children("*", "CollisionShape3D", true, false).size() + node.find_children("*", "CollisionPolygon2D", true, false).size()
		var way := "a MeshInstance3D with a mesh" if node is Node3D else "a Sprite2D with a texture, a Polygon2D, or a script with _draw()"
		_because(node, "%s is %s. That draws nothing, and nothing below it does." % [_name(node), _a(node)], ("A collision shape is only drawn by shot --shapes. " if shape or node.get_class().begins_with("Collision") else "") + "Add %s." % way)
		return
	var before := reasons.duplicate()
	var hindered: Array[Dictionary] = []
	var fine: Array[Node] = []
	for drawer in drawers:
		reasons = before.duplicate()
		_hindrances(drawer)
		var on_screen := _on_screen(drawer, facts)
		if on_screen and not on_screen in fine:
			fine.append(on_screen)
		for reason in reasons.slice(before.size()):
			if not hindered.any(func(known: Dictionary) -> bool: return known.message == reason.message):
				hindered.append(reason)
	reasons = before
	if fine.is_empty():
		reasons.append_array(hindered.slice(0, 6))
		return
	fine.assign(fine.filter(func(one: Node) -> bool: return one.get_viewport() == harness.root))
	if fine.is_empty():
		return # In a window of its own, of which there is no picture.
	if not picture:
		facts.look = true # Nothing is wrong with the numbers. Only a picture can tell the rest.
		return
	var area := Rect2()
	for drawer in fine:
		var its := _area(drawer)
		area = its if not area.has_area() else area.merge(its)
	var found: Dictionary = harness._eyes().who(fine, area)
	var what := fine[0] if "shown_by" in facts else node
	facts.part_of_screen = found.part
	if found.part > 0.0:
		if found.get("like", "") :
			_because(node, "%s is in the picture, but it is %s, almost the same color as what is around it (%s)." % [_name(what), found.color, found.like], "Give one of them another color.", "", null, false)
		elif found.part < 0.0003:
			_because(node, "%s is in the picture, but it is only about %d pixels large." % [_name(what), found.pixels], "Make it larger, or bring the camera closer.", "", null, false)
		return
	if found.covered_by:
		var cover: Node = found.covered_by
		var how := "It stands between it and the camera." if cover is Node3D else "What comes later in the tree is drawn on top, and a higher z_index or CanvasLayer goes over everything below it."
		_because(cover, "%s is behind %s, which covers its whole place on the screen." % [_name(what), _name(cover)], how)
	else:
		_because(fine[0], "%s is drawn on the screen at %s, but no pixel of it shows." % [_name(fine[0]), _written(area)], "Its picture or material may be transparent there, or a shader leaves it out.")


# The node and what is below it, as far as they draw something.
func _drawers(node: Node, result: Array[Node] = []) -> Array[Node]:
	if result.size() >= MOST_DRAWERS:
		return result
	if _is_any(node, DRAWN) or node is CanvasItem and node.has_method(&"_draw"):
		if not (node is Control and node.name.begins_with("@")): # The inside of a slider and the like.
			result.append(node)
	for child in node.get_children():
		_drawers(child, result)
	return result


func _is_any(node: Node, kinds: PackedStringArray) -> bool:
	for kind in kinds:
		if node.is_class(kind):
			return true
	return false


# Everything in the numbers of the game that keeps this node out of the picture.
func _hindrances(node: Node) -> void:
	if not _is_shown(node):
		return
	view = node.get_viewport()
	_is_empty(node)
	if node is CanvasItem:
		_hindrances_2d(node)
	else:
		_hindrances_3d(node)
	view = harness.root


# The node itself, or what shows the picture of the SubViewport it is in. Null when something is in the way.
func _on_screen(node: Node, facts: Dictionary) -> Node:
	for deep in 4:
		if reasons.any(func(reason: Dictionary) -> bool: return reason.sure):
			return null
		var inside := node.get_viewport()
		if inside is Window:
			return node
		var by := _shown_by(inside)
		if by == null:
			_because(inside, "%s is drawn by %s, and nothing shows the picture of that SubViewport." % [_name(node), _name(inside)], "Put the SubViewport in a SubViewportContainer, or give its ViewportTexture to something.")
			return null
		if inside.render_target_update_mode == SubViewport.UPDATE_DISABLED:
			_because(inside, "The picture of %s stays as it is." % _name(inside), "", "render_target_update_mode", SubViewport.UPDATE_ALWAYS, false)
		facts.shown_by = _name(by)
		node = by
		_hindrances(node)
	return null


func _shown_by(inside: Viewport) -> Node:
	if inside.get_parent() is SubViewportContainer:
		return inside.get_parent()
	for node in harness.root.find_children("*", "", true, false):
		if (node is CanvasItem or node is Node3D) and _has_picture(node, node, inside):
			return node
	return null


# In a property of the node, in its material, or in the material of its mesh.
func _has_picture(thing: Object, node: Node, inside: Viewport, deep := 0) -> bool:
	for property in thing.get_property_list():
		if property.type != TYPE_OBJECT:
			continue
		var value: Variant = thing.get(property.name)
		if value is ViewportTexture:
			if value == inside.get_texture():
				return true
			for from: Node in [node.owner, node]: # The path begins at the root of the scene.
				if from and not value.viewport_path.is_empty() and from.get_node_or_null(value.viewport_path) == inside:
					return true
		elif deep < 2 and (value is Material or value is Mesh) and _has_picture(value, node, inside, deep + 1):
			return true
	if thing is Mesh:
		for surface in thing.get_surface_count():
			var material: Material = thing.surface_get_material(surface)
			if material and _has_picture(material, node, inside, deep + 1):
				return true
	return false


func _is_shown(node: Node) -> bool:
	var at := node
	while at:
		if at is CanvasLayer or at is CanvasItem or at is Node3D or at is Window and at != harness.root:
			if not at.visible:
				_because(at, "%s is hidden%s." % [_name(at), "" if at == node else ", and with it everything below it, such as %s" % _name(node)], "visible is false.", "visible", true)
				return false
			if at is CanvasLayer or at is Window:
				return true
			if at is CanvasItem and at.modulate.a < 0.05:
				_because(at, "%s is transparent%s: the alpha of its modulate is %s." % [_name(at), "" if at == node else ", and with it everything below it, such as %s" % _name(node), harness._written(harness._plain(at.modulate.a))], "The fourth number of modulate goes from 0 to 1.", "modulate", "#" + Color(at.modulate, 1.0).to_html(false))
				return false
			if at is Node3D and at.scale.abs().x * at.scale.abs().y * at.scale.abs().z < 1e-9 or at is Node2D and absf(at.scale.x * at.scale.y) < 1e-7 or at is Control and absf(at.scale.x * at.scale.y) < 1e-7:
				_because(at, "The scale of %s is %s, so it has no size." % [_name(at), at.scale], "", "scale", [1, 1, 1] if at is Node3D else [1, 1])
				return false
			if at is CanvasItem and at.top_level or not (at.get_parent() is CanvasItem or at.get_parent() is Node3D or at.get_parent() is CanvasLayer):
				return true
		at = at.get_parent()
	return true


# Nothing to draw, although it could.
func _is_empty(node: Node) -> void:
	if (node is Sprite2D or node is Sprite3D or node is TextureRect or node is NinePatchRect or node is MultiMeshInstance2D and node.multimesh == null) and node.texture == null:
		_because(node, "%s has no texture." % _name(node), "Set texture to a picture, such as res://player.png.", "texture")
	elif node is AnimatedSprite2D or node is AnimatedSprite3D:
		var frames: SpriteFrames = node.sprite_frames
		if frames == null:
			_because(node, "%s has no sprite_frames, so no pictures." % _name(node), "Set sprite_frames to a SpriteFrames.", "sprite_frames")
		elif not frames.has_animation(node.animation):
			_because(node, "%s should show the animation '%s', and its SpriteFrames doesn't have that. It has: %s." % [_name(node), node.animation, ", ".join(frames.get_animation_names())], "", "animation", frames.get_animation_names()[0] if frames.get_animation_names() else null)
		elif frames.get_frame_count(node.animation) == 0:
			_because(node, "The animation '%s' of %s has no pictures." % [node.animation, _name(node)], "Add frames to its SpriteFrames.")
	elif (node is MeshInstance2D or node is MeshInstance3D) and (node.mesh == null or node.mesh.get_surface_count() == 0):
		_because(node, "%s has no mesh." % _name(node), "Set mesh, such as {\"type\": \"BoxMesh\"}.", "mesh", {"type": "BoxMesh"} if node is MeshInstance3D else null)
	elif (node is MultiMeshInstance2D or node is MultiMeshInstance3D) and (node.multimesh == null or node.multimesh.mesh == null or node.multimesh.instance_count == 0 or node.multimesh.visible_instance_count == 0):
		_because(node, "%s has no multimesh with a mesh and at least one instance." % _name(node), "Set mesh and instance_count of its MultiMesh.", "multimesh")
	elif node is Polygon2D and node.polygon.size() < 3:
		_because(node, "%s has %d points. A polygon needs three." % [_name(node), node.polygon.size()], "", "polygon")
	elif node is Line2D and node.points.size() < 2:
		_because(node, "%s has %d points. A line needs two." % [_name(node), node.points.size()], "", "points")
	elif (node is Label or node is Label3D or node is RichTextLabel) and node.text.is_empty():
		_because(node, "%s has no text." % _name(node), "", "text")
	elif node is TileMapLayer and node.tile_set == null:
		_because(node, "%s has no tile_set." % _name(node), "", "tile_set")
	elif node is TileMapLayer and node.get_used_cells().is_empty():
		_because(node, "%s has no tiles." % _name(node), "set_cell(place, source, tile) puts one down.")
	elif node is GridMap and (node.mesh_library == null or node.get_used_cells().is_empty()):
		_because(node, "%s has no %s." % [_name(node), "mesh_library" if node.mesh_library == null else "cells"], "set_cell_item(place, item) puts one down.")
	elif (node is GPUParticles2D or node is CPUParticles2D or node is GPUParticles3D or node is CPUParticles3D) and not node.emitting:
		_because(node, "%s gives no particles now: emitting is false%s." % [_name(node), ", and one_shot stops it after one time" if node.one_shot else ""], "restart() begins again.", "emitting", true)
	elif (node is GPUParticles2D or node is GPUParticles3D) and node.process_material == null:
		_because(node, "%s has no process_material." % _name(node), "Such as {\"type\": \"ParticleProcessMaterial\"}.", "process_material", {"type": "ParticleProcessMaterial"})
	elif node is ColorRect and node.color.a < 0.05:
		_because(node, "The color of %s is transparent." % _name(node), "", "color")
	elif node is PointLight2D and node.texture == null:
		_because(node, "%s has no texture. That gives the light its form." % _name(node), "Such as a GradientTexture2D with fill = 1.", "texture")


func _hindrances_2d(node: CanvasItem) -> void:
	if node.self_modulate.a < 0.05:
		_because(node, "%s is transparent: the alpha of its self_modulate is %s." % [_name(node), harness._written(harness._plain(node.self_modulate.a))], "", "self_modulate", "#" + Color(node.self_modulate, 1.0).to_html(false))
	if node.visibility_layer & view.canvas_cull_mask == 0:
		_because(node, "%s is only on visibility layers that the screen doesn't show." % _name(node), "", "visibility_layer", 1)
	if node.material is CanvasItemMaterial and node.material.light_mode == CanvasItemMaterial.LIGHT_MODE_LIGHT_ONLY:
		_because(node, "%s is only drawn where a light shines on it." % _name(node), "Its material has light_mode = 2.", "", null, false)
	if node is Control and (node.size.x < 1.0 or node.size.y < 1.0) and not (node is Label and node.text):
		var above := node.get_parent()
		_because(node, "%s is %d x %d large." % [_name(node), node.size.x, node.size.y], "In a container, custom_minimum_size gives it a size." if above is Container else "Set size, or anchors.", "custom_minimum_size" if above is Container else "size", [100, 40])
		return
	var area := _area(node)
	var screen := view.get_visible_rect()
	if not screen.grow(-0.5).intersects(area.grow(0.5)):
		var world := view.canvas_transform.affine_inverse() * screen
		var camera := view.get_camera_2d()
		if node is Node2D and node.get_canvas_layer_node() == null:
			_because(node, "%s is outside of the picture. It is at %s, and the screen shows %s." % [_name(node), _point(node.global_position), _written(world)], "%s looks at %s." % [_name(camera), _point(camera.get_screen_center_position())] if camera else "There is no Camera2D, so the screen begins at (0, 0). A Camera2D below the player follows it.")
		else:
			_because(node, "%s is outside of the screen: at %s, and the screen is %s." % [_name(node), _written(area), _written(screen)], "Use anchors or a container.")
		return
	var above := node.get_parent()
	while above is CanvasItem:
		if above is Control and above.clip_contents and not _area(above).intersects(area):
			_because(above, "%s only shows what is inside of it (clip_contents), and %s is outside of that." % [_name(above), _name(node)], "", "clip_contents", false)
			return
		above = above.get_parent()


# Its place on the screen.
func _area(node: Node) -> Rect2:
	if node is Node3D:
		return _area_3d(node)
	var box := Rect2(-4, -4, 8, 8)
	if node is Control:
		box = Rect2(Vector2.ZERO, node.size)
	elif node is Sprite2D:
		box = node.get_rect()
	elif node is AnimatedSprite2D and node.sprite_frames and node.sprite_frames.has_animation(node.animation) and node.sprite_frames.get_frame_count(node.animation):
		var texture: Texture2D = node.sprite_frames.get_frame_texture(node.animation, node.frame)
		if texture:
			box = Rect2(node.offset - (texture.get_size() / 2.0 if node.centered else Vector2.ZERO), texture.get_size())
	elif node is Polygon2D and node.polygon.size() > 2:
		box = _around(node.polygon)
		box.position += node.offset
	elif node is Line2D and node.points.size() > 1:
		box = _around(node.points).grow(node.width / 2.0)
	elif node is TileMapLayer and node.tile_set:
		var used: Rect2i = node.get_used_rect()
		box = _around([node.map_to_local(used.position), node.map_to_local(used.end - Vector2i.ONE)]).grow(maxf(node.tile_set.tile_size.x, node.tile_set.tile_size.y) / 2.0)
	elif node is MeshInstance2D and node.mesh:
		var its: AABB = node.mesh.get_aabb()
		box = Rect2(its.position.x, its.position.y, its.size.x, its.size.y)
	elif node is GPUParticles2D:
		box = node.visibility_rect
	elif node is TouchScreenButton and node.texture_normal:
		box = Rect2(Vector2.ZERO, node.texture_normal.get_size())
	elif node.has_method(&"_draw"):
		box = Rect2(-200, -200, 400, 400) # Nobody knows how far it draws.
	return node.get_global_transform_with_canvas() * box


func _around(points: Array) -> Rect2:
	var box := Rect2(points[0], Vector2.ZERO)
	for point: Vector2 in points:
		box = box.expand(point)
	return box


func _hindrances_3d(node: Node3D) -> void:
	var camera := view.get_camera_3d()
	if camera == null:
		var cameras := view.find_children("*", "Camera3D", true, false)
		_because(cameras[0] if cameras else node, "No camera looks at the world%s." % (", although there is a %s" % _name(cameras[0]) if cameras else ""), "Set current = true." if cameras else "Add a Camera3D.", "current" if cameras else "", true if cameras else null)
		return
	if not node is VisualInstance3D:
		return
	if node.layers & camera.cull_mask == 0:
		_because(node, "%s is on layers that %s doesn't show (cull_mask)." % [_name(node), _name(camera)], "", "layers", 1)
	if node is GeometryInstance3D:
		if node.transparency > 0.95:
			_because(node, "The transparency of %s is %s." % [_name(node), harness._written(harness._plain(node.transparency))], "0 is solid.", "transparency", 0)
		if node.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY:
			_because(node, "Of %s only the shadow is drawn." % _name(node), "", "cast_shadow", 1)
	var paint: Material = node.material_override if node is GeometryInstance3D else null
	if paint == null and node is MeshInstance3D and node.mesh and node.mesh.get_surface_count() == 1:
		paint = node.get_active_material(0)
	if paint is BaseMaterial3D and paint.transparency != BaseMaterial3D.TRANSPARENCY_DISABLED and paint.albedo_color.a < 0.05:
		_because(node, "The material of %s is transparent: the alpha of its albedo_color is %s." % [_name(node), harness._written(harness._plain(paint.albedo_color.a))], "The fourth number goes from 0 to 1.")
	var box: AABB = node.global_transform * node.get_aabb()
	var middle := box.get_center()
	var far := camera.global_position.distance_to(middle)
	if node is GeometryInstance3D and (node.visibility_range_end > 0.0 and far > node.visibility_range_end + node.visibility_range_end_margin or far < node.visibility_range_begin - node.visibility_range_begin_margin):
		_because(node, "%s is %.1f m from the camera, and it is only shown from %s to %s m." % [_name(node), far, node.visibility_range_begin, node.visibility_range_end if node.visibility_range_end else "any"], "", "visibility_range_end", 0)
	var where := "The camera %s is at %s and looks to %s. This is at %s." % [_name(camera), _point(camera.global_position), _point(-camera.global_basis.z), _point(middle)]
	var planes := camera.get_frustum()
	for i in planes.size():
		if not range(8).all(func(k: int) -> bool: return planes[i].is_point_over(box.get_endpoint(k))):
			continue
		var to := camera.global_transform.affine_inverse() * middle
		if to.z > 0.0:
			_because(node, "%s is behind the camera." % _name(node), where + " %s.look_at(...) turns it." % camera.name)
		elif i == 1:
			_because(node, "%s is %.0f m away, and the camera sees %.0f m far." % [_name(node), far, camera.far], where, "", null)
		elif i == 0:
			_because(node, "%s is nearer than what the camera can see (near = %s)." % [_name(node), camera.near], where)
		else:
			_because(node, "%s is outside of what the camera sees: too far %s." % [_name(node), "to the left" if i == 2 else "up" if i == 3 else "to the right" if i == 4 else "down"], where)
		return
	if box.has_point(camera.global_position) and box.get_longest_axis_size() < 200.0:
		_because(node, "The camera is inside of %s, and a mesh can't be seen from the inside." % _name(node), where, "", null, false)
	var lights := harness.root.find_children("*", "Light3D", true, false).filter(func(light: Light3D) -> bool: return light.is_visible_in_tree() and light.light_energy > 0.0)
	if lights.is_empty() and view.find_world_3d().environment == null and camera.environment == null and node is MeshInstance3D:
		_because(node, "There is no light at all, so %s is black or gray." % _name(node), "Add a DirectionalLight3D and a WorldEnvironment.", "", null, false)


func _area_3d(node: Node3D) -> Rect2:
	var camera := view.get_camera_3d()
	if camera == null or not node is VisualInstance3D:
		return Rect2()
	var box: AABB = node.global_transform * node.get_aabb()
	var points := []
	for k in 8:
		if not camera.is_position_behind(box.get_endpoint(k)):
			points.append(camera.unproject_position(box.get_endpoint(k)))
	return _around(points).intersection(view.get_visible_rect()) if points.size() == 8 else view.get_visible_rect()


func _point(place: Variant) -> String:
	return str(place.snappedf(0.1)) if place is Vector2 or place is Vector3 else str(place)


func _written(area: Rect2) -> String:
	return "%s to %s" % [_point(area.position), _point(area.end)]

#endregion
#region runs

func _runs(node: Node) -> void:
	var script := node.get_script() as Script
	if script == null:
		_because(node, "%s has no script." % _name(node), "{\"node\": ..., \"set\": {\"script\": \"res://name.gd\"}} gives it one.", "script")
		return
	var each := {"_process": node.is_processing(), "_physics_process": node.is_physics_processing(), "_input": node.is_processing_input(), "_unhandled_input": node.is_processing_unhandled_input()}
	var has := each.keys().filter(func(name: String) -> bool: return node.has_method(name))
	if has.is_empty():
		_because(node, "The script of %s has no _process(), _physics_process() or _input(), so nothing in it runs by itself." % _name(node), "Such as: func _process(delta: float) -> void:")
	for name: String in has:
		if not each[name]:
			_because(node, "%s() of %s is switched off." % [name, _name(node)], "Something called set%s(false)." % {"_process": "_process", "_physics_process": "_physics_process", "_input": "_process_input", "_unhandled_input": "_process_unhandled_input"}[name])
	_stands_still(node)
	if Engine.time_scale == 0.0:
		_because(node, "Engine.time_scale is 0, so delta is 0 and nothing moves.", "Set it back to 1.")


func _stands_still(node: Node) -> void:
	if node.can_process():
		return
	var at := node
	while at.process_mode == Node.PROCESS_MODE_INHERIT and at.get_parent():
		at = at.get_parent()
	if at.process_mode == Node.PROCESS_MODE_DISABLED:
		_because(at, "%s is switched off (process_mode), and with it everything below it%s." % [_name(at), "" if at == node else ", such as %s" % _name(node)], "", "process_mode", 0)
	elif harness.paused:
		_because(node, "The game is paused (get_tree().paused), and %s stops with it." % _name(node), "What must go on in a pause, such as its menu, gets process_mode = 3.", "process_mode", 3)
	else:
		_because(at, "%s only runs while the game is paused (process_mode = 2)." % _name(at), "", "process_mode", 0)

#endregion
#region clicked

func _clicked(node: Node) -> void:
	var facts := {}
	view = node.get_viewport()
	if node is CollisionObject2D or node is CollisionObject3D:
		if not node.input_pickable if node is CollisionObject2D else not node.input_ray_pickable:
			_because(node, "%s doesn't notice the mouse." % _name(node), "", "input_pickable" if node is CollisionObject2D else "input_ray_pickable", true)
		_has_shape(node)
		if node is CollisionObject2D and node.collision_layer == 0:
			_because(node, "%s is on no collision layer, and then the mouse doesn't find it either." % _name(node), "", "collision_layer", 1)
		if not node.has_method(&"_input_event") and node.get_signal_connection_list(&"input_event").is_empty():
			_because(node, "Nobody listens to the signal input_event of %s." % _name(node), "Connect it, or write func _input_event(viewport, event, shape) in its script.")
	elif node is Control:
		_is_shown(node)
		if reasons.is_empty():
			_hindrances_2d(node)
		if node is BaseButton and node.disabled:
			_because(node, "%s is disabled." % _name(node), "", "disabled", false)
		if node.mouse_filter == Control.MOUSE_FILTER_IGNORE:
			_because(node, "%s lets the mouse go through (mouse_filter = 2)." % _name(node), "", "mouse_filter", 0)
		if node is BaseButton:
			var heard_by := 0
			for name: StringName in [&"pressed", &"toggled", &"button_down", &"button_up", &"gui_input", &"item_selected", &"color_changed", &"popup_closed", &"about_to_popup"]:
				heard_by += node.get_signal_connection_list(name).size() if node.has_signal(name) else 0
			if node is MenuButton:
				heard_by += node.get_popup().id_pressed.get_connections().size() + node.get_popup().index_pressed.get_connections().size()
			if node is LinkButton and node.uri:
				heard_by += 1
			var tells := "item_selected" if node is OptionButton else "color_changed" if node is ColorPickerButton else "pressed"
			if heard_by == 0 and not node.has_method(&"_pressed") and not node.has_method(&"_toggled") and not node.has_method(&"_gui_input") and node.button_group == null:
				_because(node, "Nobody listens to %s: its signal %s isn't connected." % [_name(node), tells], "{\"connect\": \"%s\", \"from\": \"%s\", \"to\": \".\", \"method\": \"_on_%s\"} connects it." % [tells, node.owner.get_path_to(node) if node.owner else node.name, tells])
	else:
		_because(node, "%s is %s, which can't be clicked." % [_name(node), _a(node)], "Use a Button, or an Area2D with a shape and its signal input_event.")
		return
	_stands_still(node)
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		_because(node, "The mouse is captured, so it has no place on the screen.", "Input.mouse_mode = Input.MOUSE_MODE_VISIBLE while there is something to click.")
	if reasons.any(func(reason: Dictionary) -> bool: return reason.sure) or node is Node3D:
		return
	# Only the engine knows for sure who gets it, so the mouse goes there.
	var middle: Vector2 = node.get_global_transform_with_canvas() * (node.size / 2.0 if node is Control else Vector2.ZERO)
	var moved := InputEventMouseMotion.new()
	moved.position = middle
	moved.global_position = middle
	harness.sending = true
	harness.root.push_input(moved, true)
	harness.sending = false
	var under := harness.root.gui_get_hovered_control()
	if under and under != node and not (node.is_ancestor_of(under) and under.mouse_filter == Control.MOUSE_FILTER_PASS):
		_because(under, "%s lies on top of %s and catches the mouse." % [_name(under), _name(node)], "mouse_filter = 2 lets the mouse go through it.", "mouse_filter", 2)

#endregion
#region heard

func _is_player(node: Node) -> bool:
	return node is AudioStreamPlayer or node is AudioStreamPlayer2D or node is AudioStreamPlayer3D


func _heard(node: Node, facts: Dictionary) -> void:
	if not _is_player(node):
		var below := node.find_children("*", "", true, false).filter(_is_player)
		if below.is_empty():
			_because(node, "%s is %s, and no AudioStreamPlayer is below it." % [_name(node), _a(node)], "Add an AudioStreamPlayer, or an AudioStreamPlayer2D that sounds from its place.")
			return
		node = below[0]
		facts.node = _name(node)
	if node.stream == null:
		_because(node, "%s has no stream, so no sound." % _name(node), "Set stream to a file, such as res://jump.wav.", "stream")
		return
	facts.playing = node.playing
	if not node.playing and not node in played:
		_because(node, "%s never played in this run." % _name(node), "play() begins it, or autoplay = true.", "autoplay", true)
	elif not node.playing:
		facts.note = "It played, and is done."
	if node.stream_paused:
		_because(node, "%s stands still (stream_paused)." % _name(node), "", "stream_paused", false)
	var loud: float = node.volume_db
	if loud < -50.0:
		_because(node, "The volume of %s is %.0f dB, which nobody hears." % [_name(node), loud], "0 is as in the file, -6 is half as strong.", "volume_db", 0)
	var its_place := _place_of(node, "")
	var asked := _stored(its_place.scene, its_place.path, "bus") if its_place else []
	if asked and AudioServer.get_bus_index(asked[0]) < 0: # The node itself says Master then.
		_because(node, "There is no bus '%s', so it goes to Master." % asked[0], "The project has: %s." % ", ".join(range(AudioServer.bus_count).map(func(i: int) -> String: return AudioServer.get_bus_name(i))), "", null, false)
	var bus := maxi(0, AudioServer.get_bus_index(node.bus))
	while true:
		var its := AudioServer.get_bus_name(bus)
		if AudioServer.is_bus_mute(bus):
			_because(node, "The bus '%s' is muted." % its, "AudioServer.set_bus_mute(%d, false)" % bus)
		if AudioServer.get_bus_volume_db(bus) < -50.0:
			_because(node, "The bus '%s' is at %.0f dB, which nobody hears." % [its, AudioServer.get_bus_volume_db(bus)], "AudioServer.set_bus_volume_db(%d, 0)" % bus)
		if bus == 0:
			break
		bus = maxi(0, AudioServer.get_bus_index(AudioServer.get_bus_send(bus)))
	if node is AudioStreamPlayer2D or node is AudioStreamPlayer3D:
		var ear := Vector3.ZERO
		var here: Variant = node.global_position
		var from := "the middle of the screen"
		if node is AudioStreamPlayer2D:
			var listener := harness.root.get_audio_listener_2d()
			var middle: Vector2 = listener.global_position if listener else harness.root.canvas_transform.affine_inverse() * (harness.root.get_visible_rect().size / 2.0)
			ear = Vector3(middle.x, middle.y, 0.0)
			here = Vector3(here.x, here.y, 0.0)
		else:
			var camera: Node3D = harness.root.get_audio_listener_3d()
			camera = camera if camera else harness.root.get_camera_3d()
			from = "the camera"
			if camera == null:
				_because(node, "Nobody listens to the world: there is no camera and no AudioListener3D.", "Add a Camera3D.")
				return
			ear = camera.global_position
		var far := ear.distance_to(here)
		if node.max_distance > 0.0 and far > node.max_distance:
			_because(node, "%s is %.0f away from %s, and it is only heard up to %.0f (max_distance)." % [_name(node), far, from, node.max_distance], "", "max_distance", ceilf(far * 1.5))
	_stands_still(node)

#endregion
#region touches

func _is_body(node: Node) -> bool:
	return node is CollisionObject2D or node is CollisionObject3D or node is TileMapLayer or node is GridMap or node is CSGShape3D


# What touches, when it is asked for a node next to it.
func _body(node: Node) -> Node:
	if node == null or _is_body(node):
		return node
	for below in node.find_children("*", "", true, false):
		if _is_body(below):
			return below
	var above := node.get_parent()
	while above and not _is_body(above):
		above = above.get_parent()
	return above


func _shapes(node: Node) -> Array:
	var result := []
	if node is CollisionObject2D or node is CollisionObject3D:
		for owner_id: int in node.get_shape_owners():
			if not node.is_shape_owner_disabled(owner_id):
				for i: int in node.shape_owner_get_shape_count(owner_id):
					result.append([node.shape_owner_get_shape(owner_id, i), node.global_transform * node.shape_owner_get_transform(owner_id)])
	return result


# The place of all its shapes together, as an AABB, also in 2D.
func _box(node: Node) -> AABB:
	var box := AABB()
	var first := true
	for shape: Array in _shapes(node):
		var its: AABB
		if shape[0] is Shape2D:
			var flat: Rect2 = shape[1] * shape[0].get_rect()
			its = AABB(Vector3(flat.position.x, flat.position.y, 0.0), Vector3(flat.size.x, flat.size.y, 0.0))
		else:
			its = shape[1] * shape[0].get_debug_mesh().get_aabb()
		box = its if first else box.merge(its)
		first = false
	if first and node is TileMapLayer:
		var flat: Rect2 = node.global_transform * _around([node.map_to_local(node.get_used_rect().position), node.map_to_local(node.get_used_rect().end)])
		box = AABB(Vector3(flat.position.x, flat.position.y, 0.0), Vector3(flat.size.x, flat.size.y, 0.0))
	elif first and node is Node3D:
		box = AABB(node.global_position, Vector3.ZERO)
	elif first and node is Node2D:
		box = AABB(Vector3(node.global_position.x, node.global_position.y, 0.0), Vector3.ZERO)
	return box


func _gap(a: AABB, b: AABB) -> float:
	var between := Vector3.ZERO
	for i in 3:
		between[i] = maxf(0.0, maxf(a.position[i] - b.end[i], b.position[i] - a.end[i]))
	return between.length()


func _watch_them() -> void:
	var a := _body(names._node(path))
	var b := _body(names._node(other))
	if a == null or b == null or a is Node3D != b is Node3D:
		places = []
		return
	var now := [_box(a), _box(b)]
	var gap := _gap(now[0], now[1])
	if gap < closest:
		closest = gap
		closest_frame = harness.frame
	if noticed < 0 and (_has_noticed(a, b) or _has_noticed(b, a)):
		noticed = harness.frame
	if overlapped < 0 and gap <= NEAR and _overlap(a, b):
		overlapped = harness.frame
	if passed < 0 and overlapped < 0 and places and gap > 0.0:
		# Seen from b: did a go through it between two frames?
		var step: Vector3 = (now[0].get_center() - now[1].get_center()) - (places[0].get_center() - places[1].get_center())
		var from: Vector3 = places[0].get_center() - places[1].get_center() + now[1].get_center()
		if step.length() > 0.01 and _gap(places[0], places[1]) > 0.0 and now[1].grow(0.01).intersects_segment(from, from + step):
			passed = harness.frame
	places = now


func _overlap(a: Node, b: Node) -> bool:
	if _shapes(a).is_empty():
		if _shapes(b).is_empty():
			return false
		var swap := a
		a = b
		b = swap
	if b is TileMapLayer or b is GridMap or b is CSGShape3D:
		return _has_noticed(a, b)
	for shape: Array in _shapes(a):
		var flat := shape[0] is Shape2D
		var query: Variant = PhysicsShapeQueryParameters2D.new() if flat else PhysicsShapeQueryParameters3D.new()
		query.shape = shape[0]
		query.transform = shape[1]
		query.margin = 0.5 if flat else 0.02
		query.collision_mask = ALL_LAYERS
		query.collide_with_areas = true
		var space: Variant = a.get_world_2d().direct_space_state if flat else a.get_world_3d().direct_space_state
		for hit: Dictionary in space.intersect_shape(query, 128):
			if hit.collider == b:
				return true
	return false


func _has_noticed(a: Node, b: Node) -> bool:
	if a is Area2D or a is Area3D:
		if not a.monitoring:
			return false
		return a.overlaps_area(b) if b is Area2D or b is Area3D else a.overlaps_body(b)
	if a is CharacterBody2D or a is CharacterBody3D:
		for i: int in a.get_slide_collision_count():
			if a.get_slide_collision(i).get_collider() == b:
				return true
	elif (a is RigidBody2D or a is RigidBody3D) and a.contact_monitor:
		return b in a.get_colliding_bodies()
	return false


func _touches(first: Node, second: Node, facts: Dictionary) -> void:
	var a := _body(first)
	var b := _body(second)
	for pair: Array in [[a, first], [b, second]]:
		if pair[0] == null:
			_because(pair[1], "%s is %s. That has no shape for the physics, and nothing above or below it has one." % [_name(pair[1]), _a(pair[1])], "Use a CharacterBody, a StaticBody or an Area, with a CollisionShape below it.")
	if a == null or b == null:
		return
	facts.merge({"node": _name(a), "is": a.get_class(), "other": _name(b), "other_is": b.get_class()}, true)
	if a is Node3D != b is Node3D:
		_because(a, "%s is in %s and %s in %s. These never touch." % [_name(a), "3D" if a is Node3D else "2D", _name(b), "3D" if b is Node3D else "2D"], "Make both 2D or both 3D.")
		return
	if closest < INF:
		facts.closest = snappedf(closest, 0.01)
		facts.closest_frame = closest_frame
	if overlapped >= 0:
		facts.shapes_met_in_frame = overlapped
	if noticed >= 0:
		facts.noticed_in_frame = noticed
	_has_shape(a)
	_has_shape(b)
	if reasons.is_empty():
		_can_notice(a, b)
	_who_listens(a, b, noticed >= 0)
	_who_listens(b, a, noticed >= 0)
	if noticed < 0 and overlapped < 0 and _has_size(a) and _has_size(b):
		var unit := "m" if a is Node3D else "pixels"
		if passed >= 0:
			_because(a, "%s went over %s in one step, in frame %d: it moves farther in a frame than that is large." % [_name(a), _name(b), passed], "Make the shape larger, go slower, or look ahead with a ray: move_and_collide(), or RayCast.")
		else:
			_because(a, "They never came together. They were %s %s apart at the nearest, in frame %d." % [snappedf(closest, 0.1), unit, closest_frame], "%s is at %s and %s at %s now. Does one of them have to walk there? Give --steps." % [_name(a), _point(a.global_position), _name(b), _point(b.global_position)])


func _has_size(node: Node) -> bool:
	return not _shapes(node).is_empty() or not (node is CollisionObject2D or node is CollisionObject3D)


func _has_shape(node: Node) -> void:
	if not (node is CollisionObject2D or node is CollisionObject3D):
		if node is CSGShape3D and not node.use_collision:
			_because(node, "%s has no collision." % _name(node), "", "use_collision", true)
		elif node is TileMapLayer:
			if not node.collision_enabled:
				_because(node, "The tiles of %s are not solid." % _name(node), "", "collision_enabled", true)
			elif node.tile_set and node.tile_set.get_physics_layers_count() == 0:
				_because(node, "The TileSet of %s has no physics layer, so no tile is solid." % _name(node), "Give it one, and draw a polygon in each solid tile.")
		return
	var kinds := ["CollisionShape2D", "CollisionPolygon2D"] if node is CollisionObject2D else ["CollisionShape3D", "CollisionPolygon3D"]
	var direct := node.get_children().filter(func(child: Node) -> bool: return child.get_class() in kinds)
	if direct.is_empty() and _shapes(node).is_empty():
		var deeper := node.find_children("*", kinds[0], true, false).filter(func(shape: Node) -> bool: return not _is_body(shape.get_parent()))
		if deeper:
			_because(node, "%s is not directly below %s, so it doesn't count." % [_name(deeper[0]), _name(node)], "Move it: {\"move\": \"%s\", \"to\": \"%s\"}." % [deeper[0].name, node.name])
		else:
			_because(node, "%s has no %s below it." % [_name(node), kinds[0]], "{\"add\": \"%s\", \"parent\": \"%s\", \"set\": {\"shape\": {\"type\": \"%s\"}}}" % [kinds[0], node.name, "RectangleShape2D" if node is CollisionObject2D else "BoxShape3D"])
		return
	if not _shapes(node).is_empty():
		return
	for shape: Node in direct:
		if shape.disabled:
			_because(shape, "%s is disabled." % _name(shape), "", "disabled", false)
		elif shape.get_class() == kinds[0] and shape.shape == null:
			_because(shape, "%s has no shape." % _name(shape), "", "shape", {"type": "RectangleShape2D" if node is CollisionObject2D else "BoxShape3D"})
		else:
			_because(shape, "%s has no points." % _name(shape), "", "polygon")


func _is_area(node: Node) -> bool:
	return node is Area2D or node is Area3D


func _moves(node: Node) -> bool:
	return node is CharacterBody2D or node is CharacterBody3D or node is RigidBody2D or node is RigidBody3D


func _layers(bits: int, three: bool) -> String:
	var result := PackedStringArray()
	for i in 32:
		if bits & (1 << i):
			var called := str(ProjectSettings.get_setting("layer_names/%s_physics/layer_%d" % ["3d" if three else "2d", i + 1], ""))
			result.append("%d%s" % [i + 1, " (%s)" % called if called else ""])
	return "layer " + ", ".join(result) if result else "no layer"


func _layer_of(node: Node) -> int:
	if node is TileMapLayer:
		var bits := 0
		for i in node.tile_set.get_physics_layers_count() if node.tile_set else 0:
			bits |= node.tile_set.get_physics_layer_collision_layer(i)
		return bits
	return node.collision_layer


# Whether one of them can notice the other at all, by what they are and by their layers.
func _can_notice(a: Node, b: Node) -> void:
	var tried := []
	for pair: Array in [[a, b], [b, a]]:
		var one: Node = pair[0]
		var that: Node = pair[1]
		if not (_is_area(one) or _moves(one)) or _is_area(that) and not _is_area(one):
			continue # Something that stands still notices nothing, and a body doesn't feel an area.
		if _is_area(one) and not one.monitoring:
			tried.append([one, "%s looks at nothing (monitoring is false)." % _name(one), "monitoring", true])
		elif _is_area(one) and _is_area(that) and not that.monitorable:
			tried.append([that, "%s can't be noticed by other areas (monitorable is false)." % _name(that), "monitorable", true])
		elif one.collision_mask & _layer_of(that) == 0:
			tried.append([one, "%s looks at %s (collision_mask), and %s is on %s (collision_layer)." % [_name(one), _layers(one.collision_mask, one is Node3D), _name(that), _layers(_layer_of(that), one is Node3D)], "collision_mask" if _layer_of(that) else "", one.collision_mask | _layer_of(that)])
		elif one is PhysicsBody2D and that is PhysicsBody2D and that in one.get_collision_exceptions() or one is PhysicsBody3D and that is PhysicsBody3D and that in one.get_collision_exceptions():
			tried.append([one, "%s goes through %s on purpose: add_collision_exception_with() was called." % [_name(one), _name(that)], "", null])
		else:
			return
	if tried.is_empty():
		_because(a, "%s is %s and %s %s. Neither of them notices anything." % [_name(a), _a(a), _name(b), _a(b)], "Put an Area below one of them, or make the one that moves a CharacterBody.")
	for one: Array in tried:
		_because(one[0], one[1], "One of the two is enough." if tried.size() > 1 else "", one[2], one[3])


# The signal that somebody waits for may never come.
func _who_listens(node: Node, that: Node, did: bool) -> void:
	if _is_area(node):
		var comes := "area_entered" if _is_area(that) else "body_entered"
		var waits := "body_entered" if _is_area(that) else "area_entered"
		if node.get_signal_connection_list(comes).is_empty() and not node.get_signal_connection_list(waits).is_empty():
			_because(node, "%s waits for %s, but %s is %s, so %s comes." % [_name(node), waits, _name(that), "an area" if _is_area(that) else "a body", comes], "Connect %s." % comes)
		elif did and node.get_signal_connection_list(comes).is_empty() and node.get_signal_connection_list(comes.replace("entered", "exited")).is_empty() and not _is_area(that):
			_because(node, "%s noticed %s, but nobody listens to its signal %s." % [_name(node), _name(that), comes], "Connect it, or ask overlaps_body() in _physics_process.", "", null, false)
	elif node is RigidBody2D or node is RigidBody3D:
		if not node.get_signal_connection_list(&"body_entered").is_empty() and (not node.contact_monitor or node.max_contacts_reported == 0):
			_because(node, "%s never gives its signal body_entered, because %s." % [_name(node), "contact_monitor is false" if not node.contact_monitor else "max_contacts_reported is 0"], "It needs contact_monitor = true and max_contacts_reported of 1 or more.", "contact_monitor" if not node.contact_monitor else "max_contacts_reported", {"contact_monitor": true, "max_contacts_reported": 4})

#endregion
