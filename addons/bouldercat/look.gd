class_name BcLook
extends CanvasLayer
## Draws the whole game in one style: as a film, a cartoon, a comic, with ink, paint or pixels. See docs/looks.md.
##
## It goes over the game in 2D or 3D, and under every CanvasLayer from 1 up, so texts and buttons stay sharp.

enum Style { NONE, FILM, NOIR, TOON, COMIC, INK, PAINT, PIXEL, CRT }

## Set to NONE to see the game without it.
@export var style := Style.FILM:
	set(value):
		style = value
		_change()
## 1: all of it. In between it is mixed with the game without a style.
@export_range(0.0, 1.0) var strength := 1.0:
	set(value):
		strength = value
		_change()
## Of the dots, strokes, blocks or grain. 1 is right for most games.
@export_range(0.5, 4.0) var size := 1.0:
	set(value):
		size = value
		_change()
## Only these colors, at most 32. This makes things that don't belong together fit. Empty: all colors.
@export var palette := PackedColorArray():
	set(value):
		palette = value
		_change()
## How dark the lines around things are. Below 0: what fits the style. In 3D they follow the shapes, in 2D the colors.
@export_range(-1.0, 1.0) var lines := -1.0:
	set(value):
		lines = value
		_change()
@export var line_color := Color(0.05, 0.05, 0.09):
	set(value):
		line_color = value
		_change()
## In 3D: further away than about so many meters there are no lines.
@export var line_reach := 90.0:
	set(value):
		line_reach = value
		_change()

const LINES := {Style.TOON: 0.9, Style.COMIC: 1.0, Style.INK: 1.0} # Where lines belong to it.

static var _shaders := {} # Of each style, made when it is first used.

var _over := ColorRect.new()
var _around := MeshInstance3D.new()


func _init() -> void:
	layer = 0


func _ready() -> void:
	_over.set_anchors_preset(Control.PRESET_FULL_RECT)
	_over.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_over, false, INTERNAL_MODE_BACK)
	var quad := QuadMesh.new() # The shader stretches it over the screen.
	var material := ShaderMaterial.new()
	material.shader = preload("look_lines.gdshader")
	material.render_priority = Material.RENDER_PRIORITY_MIN # Before glass, water and smoke.
	quad.material = material
	_around.mesh = quad
	_around.custom_aabb = AABB(Vector3.ONE * -1e5, Vector3.ONE * 2e5) # Always in view.
	_around.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_around.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_around.ignore_occlusion_culling = true
	add_child(_around, false, INTERNAL_MODE_BACK)
	visibility_changed.connect(_change)
	add_to_group(&"bouldercat_look") # So that the tools can look through it.
	_change()


## To the next style, for example with a key while you choose one.
func next() -> void:
	style = (style + 1) % Style.size() as Style


func _process(_delta: float) -> void:
	# A game can begin in 2D and go on in 3D.
	if _over.visible and _in_3d() != _around.visible:
		_change()


func _in_3d() -> bool:
	return visible and _dark() > 0.0 and get_viewport().get_camera_3d() != null


func _dark() -> float:
	return lines if lines >= 0.0 else float(LINES.get(style, 0.0))


func _change() -> void:
	if not is_inside_tree() or not _over.is_inside_tree():
		return
	_around.visible = _in_3d()
	_over.visible = style != Style.NONE or not palette.is_empty() or _dark() > 0.0 and not _around.visible
	var paint: ShaderMaterial = _around.mesh.material
	paint.set_shader_parameter(&"line_color", Color(line_color, _dark() * strength))
	paint.set_shader_parameter(&"reach", line_reach)
	if not _over.visible:
		return
	if style not in _shaders:
		var shader := Shader.new()
		shader.code = "shader_type canvas_item;\nrender_mode unshaded, blend_disabled;\n#define %s\n#include \"%s/look.gdshaderinc\"\n" % [Style.find_key(style), (get_script() as Script).resource_path.get_base_dir()]
		_shaders[style] = shader
	if not _over.material:
		_over.material = ShaderMaterial.new()
	var material: ShaderMaterial = _over.material
	material.shader = _shaders[style]
	material.set_shader_parameter(&"strength", strength)
	material.set_shader_parameter(&"size", size)
	material.set_shader_parameter(&"linear", get_viewport().use_hdr_2d)
	var colors := PackedVector3Array()
	for color in palette.slice(0, 32):
		colors.append(Vector3(color.r, color.g, color.b))
	material.set_shader_parameter(&"colors", colors.size())
	colors.resize(32)
	material.set_shader_parameter(&"palette", colors)
	material.set_shader_parameter(&"lines", 0.0 if _around.visible else _dark())
	material.set_shader_parameter(&"line_color", Vector3(line_color.r, line_color.g, line_color.b))
