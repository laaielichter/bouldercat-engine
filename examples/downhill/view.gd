extends Node2D
## Draws everything: no pictures, only shapes and colors. It looks at the game and changes nothing in it.

const NIGHT := Color("17191d")
const BONE := Color("f2f0eb")
const CLAY := Color("d9572b")
## Sky above, sky below, far hills, near hills, ground, deep ground. The game goes from one to the next every 300 meters.
const TIMES := [
	["f7c98b", "fbe6c4", "eba877", "d98455", "d9572b", "b5431e"],
	["8fc6d6", "e3efe4", "8fb7a5", "5f9583", "3f7a63", "2f5f4d"],
	["b9a7d9", "f5d3cf", "a287bd", "7d649f", "5d4a86", "463768"],
	["f2a0a0", "fbdcb8", "d9777f", "b8566a", "97405a", "733046"],
]

var _camera := Vector2.ZERO
var _zoom := 1.0
var _lean := 0.0
var _bits: Array[Dictionary] = []
var _words: Array[Dictionary] = []
var _head := PackedVector2Array()
var _colors: Array[Color] = []

@onready var game: Node2D = get_parent()


func _ready() -> void:
	_head = _curve([Vector2(22, 84), Vector2(10, 72), Vector2(10, 52), Vector2(20, 42)])
	_head.append_array([Vector2(24, 16), Vector2(44, 32)])
	_head.append_array(_curve([Vector2(44, 32), Vector2(52, 29), Vector2(66, 29), Vector2(76, 33)]).slice(1))
	_head.append_array([Vector2(98, 16), Vector2(102, 44)])
	_head.append_array(_curve([Vector2(102, 44), Vector2(114, 56), Vector2(114, 76), Vector2(100, 88)]).slice(1))
	_head.append_array(_curve([Vector2(100, 88), Vector2(84, 102), Vector2(40, 102), Vector2(22, 84)]).slice(1, -1))


func begin() -> void:
	_bits.clear()
	_words.clear()
	_zoom = 1.0
	_camera = _wanted()


func say(text: String, where: Vector2) -> void:
	_words.append({"text": text, "at": where - Vector2(60, 90), "age": 0.0})


func crumbs(where: Vector2, color: Color, count: int) -> void:
	for i in count:
		var away := Vector2.from_angle(randf_range(-PI, 0.0)) * randf_range(60.0, 220.0)
		_bits.append({"at": where, "speed": away + game.speed * 0.4, "age": 0.0, "color": color, "size": randf_range(3.0, 8.0)})


func _wanted() -> Vector2:
	var ground: float = game.hills.y(game.at.x + 150.0)
	return Vector2(game.at.x + 190.0, lerpf(ground, game.at.y, 0.55) - 20.0)


func _process(delta: float) -> void:
	var height: float = game.hills.y(game.at.x) - game.at.y
	var wide := clampf(1.0 - maxf(height - 120.0, 0.0) / 900.0 - game.speed.length() / 6000.0, 0.45, 1.0)
	_zoom = lerpf(_zoom, wide, 1.0 - exp(-3.0 * delta))
	_camera = Vector2(_wanted().x, lerpf(_camera.y, _wanted().y, 1.0 - exp(-7.0 * delta)))
	var lean: float = clampf(game.speed.angle() * 0.55, -0.6, 0.6)
	_lean = lerpf(_lean, lean, 1.0 - exp(-9.0 * delta))
	if game.on_ground and game.state == game.ROLLING and randf() < delta * 30.0:
		crumbs(game.at + Vector2(-8.0, game.SIZE), _colors[4].lightened(0.25) if _colors else CLAY, 1)
	for bit in _bits:
		bit.age += delta
		bit.speed.y += 500.0 * delta
		bit.at += bit.speed * delta
	_bits = _bits.filter(func(bit: Dictionary) -> bool: return bit.age < 0.7)
	for word in _words:
		word.age += delta
		word.at.x += game.speed.x * delta * 0.85
		word.at.y -= 40.0 * delta
	_words = _words.filter(func(word: Dictionary) -> bool: return word.age < 1.1)
	queue_redraw()


func _draw() -> void:
	var size := get_viewport_rect().size
	_mix_colors()
	draw_polygon([Vector2.ZERO, Vector2(size.x, 0), size, Vector2(0, size.y)], [_colors[0], _colors[0], _colors[1], _colors[1]])
	draw_circle(Vector2(size.x * 0.78, size.y * 0.3), size.y * 0.13, Color(1, 1, 1, 0.45))
	_far(size, 0.08, size.y * 0.56, 46.0, 210.0, _colors[2])
	_far(size, 0.2, size.y * 0.7, 58.0, 150.0, _colors[3])

	var zoom := _zoom * minf(size.y / 540.0, size.x / 620.0)
	var middle := Vector2(size.x * 0.5, size.y * 0.56)
	draw_set_transform_matrix(Transform2D(0.0, Vector2.ONE * zoom, 0.0, middle - _camera * zoom))
	var left := _camera.x - middle.x / zoom - 40.0
	var right := _camera.x + (size.x - middle.x) / zoom + 40.0
	var bottom := _camera.y + (size.y - middle.y) / zoom + 40.0
	_ground(left, right, bottom)
	for one: Vector2 in game.fish:
		if one.x > left and one.x < right:
			_fish(one)
	for bit in _bits:
		draw_circle(bit.at, bit.size * (1.0 - bit.age / 0.7), bit.color)
	_cat(zoom, middle)
	draw_set_transform_matrix(Transform2D(0.0, Vector2.ONE * zoom, 0.0, middle - _camera * zoom))
	_snow(left, bottom)
	for word in _words:
		var faded := Color(NIGHT, 1.0 - word.age / 1.1)
		draw_string(ThemeDB.fallback_font, word.at, word.text, HORIZONTAL_ALIGNMENT_LEFT, -1, int(26.0 / _zoom), faded)


func _mix_colors() -> void:
	var part: float = maxf(game.at.x, 0.0) / game.METER / 300.0
	var now: Array = TIMES[int(part) % TIMES.size()]
	var next: Array = TIMES[(int(part) + 1) % TIMES.size()]
	_colors.clear()
	for i in now.size():
		_colors.append(Color(now[i]).lerp(Color(next[i]), smoothstep(0.8, 1.0, fposmod(part, 1.0))))


func _far(size: Vector2, follow: float, height: float, high: float, wide: float, color: Color) -> void:
	var points := PackedVector2Array()
	var shift := _camera.x * follow
	for i in 49:
		var x := size.x * i / 48.0
		var u := (x + shift) / wide
		points.append(Vector2(x, height + high * (0.6 * sin(u) + 0.4 * sin(u * 0.43 + 2.0))))
	points.append(size)
	points.append(Vector2(0, size.y))
	draw_colored_polygon(points, color)


func _ground(left: float, right: float, bottom: float) -> void:
	var top := PackedVector2Array()
	var step := maxf(8.0, (right - left) / 160.0)
	var x := floorf(left / step) * step
	while x < right + step:
		top.append(Vector2(x, game.hills.y(x)))
		x += step
	var lowest := bottom
	for point in top:
		lowest = maxf(lowest, point.y + 10.0)
	_band(top, 0.0, lowest, _colors[4])
	for i in 12:
		var line := PackedVector2Array()
		for point in top:
			line.append(point + Vector2(0.0, 46.0 + i * 62.0))
		draw_polyline(line, _colors[5], 20.0)
	draw_polyline(top, _colors[4].lightened(0.35), 9.0, true)


func _band(top: PackedVector2Array, down: float, lowest: float, color: Color) -> void:
	var points := PackedVector2Array()
	for point in top:
		points.append(point + Vector2(0.0, down))
	points.append(Vector2(top[-1].x, lowest))
	points.append(Vector2(top[0].x, lowest))
	draw_colored_polygon(points, color)


func _fish(where: Vector2) -> void:
	var up := Vector2(0.0, sin(game.time * 4.0 + where.x) * 4.0)
	var body := PackedVector2Array()
	for i in 20:
		var turn := TAU * i / 20.0
		body.append(where + up + Vector2(cos(turn) * 15.0, sin(turn) * 8.0))
	draw_colored_polygon(body, BONE)
	draw_colored_polygon([where + up + Vector2(-12, 0), where + up + Vector2(-24, -9), where + up + Vector2(-24, 9)], BONE)
	draw_circle(where + up + Vector2(8, -2), 2.0, NIGHT)


func _cat(zoom: float, middle: Vector2) -> void:
	var here: Vector2 = middle + (game.at - _camera) * zoom
	var size: float = game.SIZE
	draw_set_transform(here, game.turned, Vector2.ONE * zoom)
	var stone := PackedVector2Array()
	for i in 11:
		stone.append(Vector2.from_angle(TAU * i / 11.0) * size * (1.0 if i % 3 else 0.93))
	draw_colored_polygon(stone, Color("6d6a66"))
	draw_polyline([Vector2(-14, -10), Vector2(-3, -4), Vector2(2, 9)], Color("4c4a47"), 3.0)
	draw_polyline([Vector2(8, -16), Vector2(13, -5)], Color("4c4a47"), 3.0)
	draw_circle(Vector2(-6, 13), 3.0, Color("8a8681"))

	# The cat stays on top of the stone and leans with the hill.
	draw_set_transform(here, _lean, Vector2.ONE * zoom)
	var step := sin(game.turned * 2.0) * 5.0
	draw_line(Vector2(-9, -size - 12), Vector2(-9 + step, -size + 1), BONE, 7.0)
	draw_line(Vector2(9, -size - 12), Vector2(9 - step, -size + 1), BONE, 7.0)
	var tail := PackedVector2Array()
	for i in 9:
		tail.append(Vector2(-14.0 - i * 4.5, -size - 15.0 - i * i * 0.45 + sin(game.time * 9.0 - i * 0.6) * i * 0.7))
	draw_polyline(tail, BONE, 6.0, true)
	draw_circle(tail[-1], 3.0, BONE)
	var body := PackedVector2Array()
	for i in 20:
		body.append(Vector2(cos(TAU * i / 20.0) * 18.0, -size - 17.0 + sin(TAU * i / 20.0) * 11.0))
	draw_colored_polygon(body, BONE)

	var smaller := Vector2(0.5, 0.56)
	var face := func(point: Vector2) -> Vector2: return (point - Vector2(62, 62)) * smaller + Vector2(15, -size - 37)
	var head := PackedVector2Array()
	for point in _head:
		head.append(face.call(point))
	draw_colored_polygon(head, BONE)
	var outline := head.duplicate()
	outline.append(head[0])
	draw_polyline(outline, Color(NIGHT, 0.18), 1.5, true)
	for x: float in [47.0, 79.0]:
		if game.state == game.CAUGHT:
			draw_line(face.call(Vector2(x - 7, 54)), face.call(Vector2(x + 7, 66)), NIGHT, 2.5)
			draw_line(face.call(Vector2(x - 7, 66)), face.call(Vector2(x + 7, 54)), NIGHT, 2.5)
			continue
		var eye := PackedVector2Array()
		for i in 16:
			var turn := TAU * i / 16.0
			eye.append(face.call(Vector2(x + cos(turn) * 11.0, 60.0 + sin(turn) * (7.0 if game.on_ground else 10.0))))
		draw_colored_polygon(eye, NIGHT)
		draw_circle(face.call(Vector2(x + 3, 57)), 1.6, BONE)
	draw_colored_polygon([face.call(Vector2(58, 76)), face.call(Vector2(68, 76)), face.call(Vector2(63, 82))], NIGHT)


func _snow(left: float, bottom: float) -> void:
	var front: float = game.snow + 30.0
	if front < left - 160.0:
		return
	var top: float = game.hills.y(front) - 330.0
	draw_rect(Rect2(left - 400.0, top - 900.0, maxf(front - 90.0 - left + 400.0, 0.0), bottom - top + 900.0), BONE)
	for i in 14:
		var y := top - 800.0 + i * 100.0
		var puff := 95.0 + 18.0 * sin(game.time * 5.0 + i * 1.7)
		draw_circle(Vector2(front - 105.0 + 22.0 * sin(i * 2.3 + game.time * 3.0), y), puff, BONE)


func _curve(p: Array[Vector2]) -> PackedVector2Array:
	var points := PackedVector2Array()
	for i in 9:
		points.append(p[0].bezier_interpolate(p[1], p[2], p[3], i / 8.0))
	return points
