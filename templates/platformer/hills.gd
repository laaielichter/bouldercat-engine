extends Parallax2D
## One row of hills far away. `scroll_scale` of this node says how far.

@export var color := Color("6b4a83")
@export var height := 90.0
@export var trees := false
@export var hills_seed := 1

const WIDTH := 1280.0


func _ready() -> void:
	repeat_size = Vector2(WIDTH, 0)
	repeat_times = 3


func _top(x: float) -> float:
	var turn := x / WIDTH * TAU # Whole waves, so that the end fits to the beginning.
	return height * (0.6 + 0.22 * sin(turn * 2.0 + hills_seed) + 0.13 * sin(turn * 5.0 + hills_seed * 2.0) + 0.05 * sin(turn * 11.0 + hills_seed * 5.0))


func _draw() -> void:
	var points := PackedVector2Array([Vector2(0, 700)])
	for i in 129:
		var x := WIDTH * i / 128.0
		points.append(Vector2(x, -_top(x)))
	points.append(Vector2(WIDTH, 700))
	draw_colored_polygon(points, color)
	if not trees:
		return
	var corners := PackedVector2Array() # All trees in one go: that is one draw call instead of hundreds.
	var dice := RandomNumberGenerator.new()
	dice.seed = hills_seed
	for i in 46:
		var x := dice.randf_range(12, WIDTH - 12)
		var foot := Vector2(x, -_top(x) + 4)
		var tall := dice.randf_range(16, 38)
		for part in 3:
			var y := foot.y - tall * (0.15 + part * 0.27)
			var wide := tall * (0.26 - part * 0.06)
			corners.append_array([Vector2(x - wide, y), Vector2(x, y - tall * 0.42), Vector2(x + wide, y)])
		corners.append_array([foot + Vector2(-1.5, 3), foot + Vector2(0, -tall * 0.4), foot + Vector2(1.5, 3)])
	RenderingServer.canvas_item_add_triangle_array(get_canvas_item(), range(corners.size()), corners, [color])
