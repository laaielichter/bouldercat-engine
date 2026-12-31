extends SceneTree
## Paints the pictures of a material from a recipe, and a picture to judge it by. Every picture goes on without a seam where
## it begins again. Called by tools/bouldercat/texture.py, which explains what a recipe can have.

var _n := 512 # Points along a side, a power of two.
var _meters := 1.0 # What the picture is wide in the game.
var _random := RandomNumberGenerator.new()

# What was painted so far, for each point.
var _colors := PackedColorArray()
var _high := PackedFloat32Array() # In meters.
var _rough := PackedFloat32Array()
var _metal := PackedFloat32Array()
var _glow := PackedColorArray()
var _glows := false
var _pieces := PackedFloat32Array() # A number from 0 to 1 for the brick, stone or plank that a point belongs to.
var _rim := PackedFloat32Array() # And how many meters it is to the edge of that.

# What a layer has at each point: how far it goes from its first color to its last, and how much of it is there.
var _shade := PackedFloat32Array()
var _there := PackedFloat32Array()


func _init() -> void:
	var words := OS.get_cmdline_user_args()
	var answers := []
	for job: Dictionary in JSON.parse_string(FileAccess.get_file_as_string(words[0])):
		answers.append(_make(job))
	var file := FileAccess.open(words[1], FileAccess.WRITE)
	file.store_string(JSON.stringify(answers))
	quit()


func _make(job: Dictionary) -> Dictionary:
	_n = int(job.size)
	if "ground" in job:
		return _ground(job)
	_paint(job.recipe, int(job.seed))
	return _finish(job)


## Several materials in one picture, two by two, for addons/bouldercat/ground.gdshader.
func _ground(job: Dictionary) -> Dictionary:
	var all := {}
	var means := []
	for place in 4:
		if place >= job.ground.size(): # The first one again, so that nothing is empty.
			for name: String in all:
				all[name].blit_rect(all[name], Rect2i(0, 0, _n, _n), Vector2i(place % 2, place >> 1) * _n)
			continue
		_paint(job.ground[place], int(job.seed) + place)
		var images := _images()
		images.preview = _lit(images)
		images.preview.resize(_n, _n)
		means.append("#" + _mean(images.color).to_html(false))
		_stretch(_high)
		images.color.convert(Image.FORMAT_RGBA8)
		for y in _n:
			for x in _n:
				var c: Color = images.color.get_pixel(x, y)
				images.color.set_pixel(x, y, Color(c, 0.01 + _high[y * _n + x] * 0.99))
		for name: String in ["color", "normal", "surface", "preview"]:
			if place == 0:
				all[name] = Image.create_empty(_n * 2, _n * 2, false, images[name].get_format())
			all[name].blit_rect(images[name], Rect2i(0, 0, _n, _n), Vector2i(place % 2, place >> 1) * _n)
	for name: String in all:
		all[name].save_png(job.files[name])
	return {"colors": means}


func _paint(recipe: Dictionary, own_seed: int) -> void:
	_meters = recipe.meters
	_glows = false
	_colors.resize(_n * _n)
	_colors.fill(Color.GRAY)
	_glow.resize(_n * _n)
	_glow.fill(Color.BLACK)
	for field: PackedFloat32Array in [_high, _rough, _metal, _pieces, _rim]:
		field.resize(_n * _n)
		field.fill(0.0)
	_rough.fill(0.9)
	var number := 0
	for layer: Dictionary in recipe.layers:
		number += 1
		_random.seed = hash([own_seed, number])
		_layer(layer)


# ----------------------------------------------------------------------------------------------------------------------
# Layers


func _layer(layer: Dictionary) -> void:
	_there = PackedFloat32Array()
	match layer.get("shape", "noise"):
		"noise": _shade = _noise(_two(layer.get("cells", 4)), int(layer.get("octaves", 5)), layer.get("gain", 0.5))
		"ridges":
			_shade = _noise(_two(layer.get("cells", 4)), int(layer.get("octaves", 5)), layer.get("gain", 0.5))
			for i in _shade.size():
				_shade[i] = 1.0 - absf(_shade[i] * 2.0 - 1.0)
		"plain":
			_shade = PackedFloat32Array()
			_shade.resize(_n * _n)
			_shade.fill(0.5)
		"cells", "cracks": _stones(layer)
		"bricks": _bricks(layer)
		"spots": _spots(layer)
		"blades": _blades(layer)
		"waves": _waves(layer)
		"weave": _weave(layer)
		"steps": _steps(layer)
	if layer.get("apart", false):
		_shade = _apart(_shade)
	_where(layer.get("where", {}))
	_lay(layer)


## Puts the layer over what is there.
func _lay(layer: Dictionary) -> void:
	var ramp := []
	for color: String in layer.get("colors", []):
		ramp.append(Color(color))
	var amount: float = layer.get("amount", 1.0)
	var vary: float = layer.get("vary", 0.0)
	var shade: float = layer.get("shade", 0.0)
	var up: float = layer.get("raise", 0.0)
	var rough := _two_floats(layer.get("rough", -1.0))
	var metal: float = layer.get("metal", -1.0)
	var contrast: float = layer.get("contrast", 1.0)
	var glow := Color(layer.get("glow", "black"))
	_glows = _glows or "glow" in layer
	var last := ramp.size() - 1
	var everywhere := _there.is_empty()
	for i in _n * _n:
		var much := amount if everywhere else amount * _there[i]
		if much <= 0.0:
			continue
		var v := _shade[i]
		if up != 0.0:
			_high[i] += up * v * much
		var s := clampf((v - 0.5) * contrast + 0.5 + (_pieces[i] - 0.5) * vary, 0.0, 1.0)
		if last >= 0:
			var at := s * last
			var k := mini(int(at), last - 1) if last > 0 else 0
			_colors[i] = _colors[i].lerp(ramp[k].lerp(ramp[k + 1], at - k) if last > 0 else ramp[0], much)
		if shade != 0.0:
			var times := 1.0 + (s - 0.5) * 2.0 * shade * much
			var c := _colors[i]
			_colors[i] = Color(c.r * times, c.g * times, c.b * times)
		if rough.x >= 0.0:
			_rough[i] = lerpf(_rough[i], lerpf(rough.x, rough.y, s), much)
		if metal >= 0.0:
			_metal[i] = lerpf(_metal[i], metal, much)
		if glow != Color.BLACK:
			_glow[i] = _glow[i].lerp(glow * s, much)
		elif _glows and last >= 0:
			_glow[i] = _glow[i].lerp(Color.BLACK, much)


## Leaves the layer only in some places.
func _where(where: Dictionary) -> void:
	if where.is_empty():
		return
	var from: float = where.get("from", 0.5)
	var to: float = where.get("to", from + 0.1)
	var field := PackedFloat32Array()
	if "noise" in where:
		field = _noise(_two(where.noise), int(where.get("octaves", 5)), 0.5)
	elif "each" in where: # Some of the pieces.
		field = _pieces.duplicate()
		from = 1.0 - float(where.each)
		to = from + 0.0001
		for i in field.size(): # Another number than the one that chooses the color.
			field[i] = fposmod(field[i] * 97.31, 1.0)
	elif "rim" in where: # Near the edge of each piece.
		field = _rim.duplicate()
		for i in field.size():
			field[i] = float(where.rim) - field[i]
		from = 0.0
		to = 0.0001
	else: # What lies low, or high.
		field = _high.duplicate()
		_stretch(field)
		if where.has("low"):
			from = 1.0 - float(where.low)
			to = from + float(where.get("soft", 0.2))
			for i in field.size():
				field[i] = 1.0 - field[i]
		else:
			from = 1.0 - float(where.get("high", 0.5))
			to = from + float(where.get("soft", 0.2))
	if _there.is_empty():
		_there.resize(_n * _n)
		_there.fill(1.0)
	for i in field.size():
		_there[i] *= smoothstep(from, to, field[i])


# ----------------------------------------------------------------------------------------------------------------------
# Shapes


## Clouds from 0 to 1. Every octave is a small picture of random points that is made larger smoothly, which is fast.
func _noise(cells: Vector2i, octaves: int, gain: float) -> PackedFloat32Array:
	var sum := PackedFloat32Array()
	sum.resize(_n * _n)
	var much := 1.0
	for octave in octaves:
		var size := Vector2i(mini(nearest_po2(cells.x), _n), mini(nearest_po2(cells.y), _n)) * (1 << octave)
		if size.x > _n or size.y > _n:
			break
		var points := PackedFloat32Array()
		points.resize(size.x * size.y)
		for i in points.size():
			points[i] = _random.randf()
		var large := _larger(points, size)
		for i in sum.size():
			sum[i] += large[i] * much
		much *= gain
	_stretch(sum)
	return sum


## Makes a small field as large as the picture. It goes on at the edges, so four more points are needed on each side.
func _larger(points: PackedFloat32Array, size: Vector2i) -> PackedFloat32Array:
	if size == Vector2i(_n, _n):
		return points
	var wide := PackedFloat32Array()
	wide.resize((size.x + 8) * (size.y + 8))
	var i := 0
	for y in range(-4, size.y + 4):
		var row := posmod(y, size.y) * size.x
		for x in range(-4, size.x + 4):
			wide[i] = points[row + posmod(x, size.x)]
			i += 1
	var image := Image.create_from_data(size.x + 8, size.y + 8, false, Image.FORMAT_RF, wide.to_byte_array())
	var times := Vector2i(_n, _n) / size
	image.resize((size.x + 8) * times.x, (size.y + 8) * times.y, Image.INTERPOLATE_CUBIC)
	return image.get_region(Rect2i(times * 4, Vector2i(_n, _n))).get_data().to_float32_array()


func _stretch(field: PackedFloat32Array) -> void:
	var low := INF
	var most := -INF
	for v in field:
		low = minf(low, v)
		most = maxf(most, v)
	var times := 1.0 / maxf(most - low, 1e-9)
	for i in field.size():
		field[i] = (field[i] - low) * times


## Moves every piece to another part of the picture, so that no two planks have the same grain.
func _apart(field: PackedFloat32Array) -> PackedFloat32Array:
	var moved := PackedFloat32Array()
	moved.resize(field.size())
	var mask := _n - 1
	var i := 0
	for y in _n:
		for x in _n:
			var piece := int(_pieces[i] * 65521.0)
			moved[i] = field[((y + piece * 7) & mask) * _n + ((x + piece * 13) & mask)]
			i += 1
	return moved


## How far each point is moved before a shape is looked up, in points.
func _bent(layer: Dictionary) -> Array[PackedFloat32Array]:
	if "bend" not in layer:
		return []
	var much: float = float(layer.bend) / _meters * _n
	var made: Array[PackedFloat32Array] = []
	for side in 2:
		var field := _noise(_two(layer.get("bend_cells", 8)), 3, 0.5)
		for i in field.size():
			field[i] = (field[i] - 0.5) * 2.0 * much
		made.append(field)
	return made


## Stones that touch each other, or the cracks between them.
func _stones(layer: Dictionary) -> void:
	var cells := _two(layer.get("cells", 6))
	var jitter: float = layer.get("jitter", 0.8)
	var size := Vector2(_n, _n) / Vector2(cells)
	var middles := PackedVector2Array()
	var numbers := PackedFloat32Array()
	for y in cells.y:
		for x in cells.x:
			middles.append(Vector2(x + 0.5 + _random.randf_range(-0.5, 0.5) * jitter, y + 0.5 + _random.randf_range(-0.5, 0.5) * jitter) * size)
			numbers.append(_random.randf())
	var per_meter := _n / _meters
	var gap: float = layer.get("gap", 0.01) * per_meter
	var curve: float = maxf(layer.get("round", 0.02) * per_meter, 1.0)
	var is_cracks: bool = layer.shape == "cracks"
	var soft: float = maxf(layer.get("soft", 0.0) * per_meter, 0.7)
	var bent := _bent(layer)
	_shade.resize(_n * _n)
	_there.resize(_n * _n)
	var i := 0
	for y in _n:
		for x in _n:
			var here := Vector2(x, y) if bent.is_empty() else Vector2(x + bent[0][i], y + bent[1][i])
			var cell := Vector2i((here / size).floor())
			var first := INF
			var second := INF
			var nearest := 0
			var near := Vector2.ZERO
			var next := Vector2.ZERO
			for cy in range(cell.y - 1, cell.y + 2):
				for cx in range(cell.x - 1, cell.x + 2):
					var k := posmod(cy, cells.y) * cells.x + posmod(cx, cells.x)
					var middle := middles[k] + Vector2(floorf(float(cx) / cells.x), floorf(float(cy) / cells.y)) * _n
					var far := here.distance_squared_to(middle)
					if far < first:
						second = first
						next = near
						first = far
						near = middle
						nearest = k
					elif far < second:
						second = far
						next = middle
			# How far it is to the line in the middle between the two.
			var edge := (second - first) / maxf(2.0 * near.distance_to(next), 0.001) - gap * 0.5
			if is_cracks:
				_there[i] = 1.0 - smoothstep(-soft, soft, edge)
				_shade[i] = _there[i]
			else:
				_there[i] = smoothstep(-0.7, 0.7, edge)
				var t := clampf(edge / curve, 0.0, 1.0)
				_shade[i] = sqrt(1.0 - (1.0 - t) * (1.0 - t))
				_pieces[i] = numbers[nearest]
				_rim[i] = edge / per_meter
			i += 1


## Bricks, tiles, planks: rectangles in rows.
func _bricks(layer: Dictionary) -> void:
	var cells := _two(layer.get("cells", [4, 8]))
	var shift: float = layer.get("shift", 0.5)
	var uneven: float = layer.get("uneven", 0.0)
	var per_meter := _n / _meters
	var gap: float = layer.get("gap", 0.01) * per_meter
	var curve: float = maxf(layer.get("round", 0.005) * per_meter, 1.0)
	var tilt: float = layer.get("tilt", 0.0)
	var size := Vector2(_n, _n) / Vector2(cells)
	var is_upright: bool = layer.get("upright", false)
	# Where each piece of a row begins, and its number. One more, for where the last one ends.
	var begins: Array[PackedFloat32Array] = []
	var numbers: Array[PackedFloat32Array] = []
	for row in cells.y:
		var line := PackedFloat32Array()
		var own := PackedFloat32Array()
		var move := fposmod(row * shift, 1.0) + _random.randf_range(-0.5, 0.5) * uneven
		for k in cells.x:
			line.append((k + move + _random.randf_range(-0.45, 0.45) * uneven) * size.x)
			own.append(_random.randf())
		line.append(line[0] + _n)
		begins.append(line)
		numbers.append(own)
	var bent := _bent(layer)
	_shade.resize(_n * _n)
	_there.resize(_n * _n)
	for y in _n:
		for x in _n:
			var i := x * _n + y if is_upright else y * _n + x
			var here := Vector2(x, y) if bent.is_empty() else Vector2(x + bent[0][i], y + bent[1][i])
			var row := posmod(int(floorf(here.y / size.y)), cells.y)
			var line := begins[row]
			var along := fposmod(here.x - line[0], _n) + line[0]
			var k := 0
			while along >= line[k + 1]:
				k += 1
			var half := Vector2(line[k + 1] - line[k], size.y) * 0.5
			var place := Vector2(along - line[k], fposmod(here.y, size.y)) - half
			var corner := place.abs() - half + Vector2(gap, gap) * 0.5 + Vector2(curve, curve)
			var edge := curve - corner.max(Vector2.ZERO).length() - minf(maxf(corner.x, corner.y), 0.0)
			_there[i] = smoothstep(-0.7, 0.7, edge)
			var t := clampf(edge / curve, 0.0, 1.0)
			var number := numbers[row][k]
			_shade[i] = sqrt(1.0 - (1.0 - t) * (1.0 - t)) * (1.0 + tilt * ((fposmod(number * 31.7, 1.0) - 0.5) * place.x / half.x + (fposmod(number * 57.3, 1.0) - 0.5) * place.y / half.y + number - 0.5))
			_pieces[i] = number
			_rim[i] = edge / per_meter


## Pebbles, rivets, drops: round things that lie on each other.
func _spots(layer: Dictionary) -> void:
	var per_meter := _n / _meters
	var wide := _two_floats(layer.get("width", [0.02, 0.05])) * per_meter * 0.5
	var bumpy: float = layer.get("bumpy", 0.2)
	var flat: float = layer.get("flat", 0.0)
	var places := PackedVector2Array()
	if "cells" in layer: # In rows.
		var cells := _two(layer.cells)
		var jitter: float = layer.get("jitter", 0.0)
		for y in cells.y:
			for x in cells.x:
				places.append(Vector2(x + 0.5 + _random.randf_range(-0.5, 0.5) * jitter, y + 0.5 + _random.randf_range(-0.5, 0.5) * jitter) * _n / Vector2(cells))
	else:
		for k in int(layer.get("count", 100)):
			places.append(Vector2(_random.randf(), _random.randf()) * _n)
	_empty()
	var mask := _n - 1
	for place in places:
		var number := _random.randf()
		var radius := lerpf(wide.x, wide.y, pow(_random.randf(), 1.5))
		var long := 1.0 - _random.randf() * bumpy
		var turn := _random.randf() * TAU
		var side := Vector2.from_angle(turn)
		var waves := Vector2(_random.randf(), _random.randf()) * TAU
		var most := ceili(radius * (1.0 + bumpy * 0.5)) + 1
		var on_top := _random.randf() * 0.35 # Some lie higher than others.
		for dy in range(-most, most + 1):
			for dx in range(-most, most + 1):
				var from := Vector2(dx, dy)
				var turned := Vector2(from.dot(side), from.dot(side.orthogonal()) / long)
				var angle := turned.angle()
				var edge := radius * (1.0 + bumpy * 0.25 * (sin(angle * 2.0 + waves.x) + 0.6 * sin(angle * 3.0 + waves.y)))
				var far := turned.length() / edge
				if far >= 1.0:
					continue
				var i := ((int(place.y) + dy) & mask) * _n + ((int(place.x) + dx) & mask)
				var dome := lerpf(sqrt(1.0 - far * far), minf((1.0 - far) * 4.0, 1.0), flat)
				var height := dome * 0.65 + on_top
				if height > _shade[i]:
					_shade[i] = height
					_there[i] = minf((1.0 - far) * edge, 1.0)
					_pieces[i] = number


## Grass, straw, scratches, needles: thin things in some direction, the later ones over the earlier ones.
func _blades(layer: Dictionary) -> void:
	var per_meter := _n / _meters
	var long := _two_floats(layer.get("length", [0.05, 0.1])) * per_meter
	var wide := maxf(layer.get("width", 0.005) * per_meter, 1.0)
	var bend: float = layer.get("curl", 0.5)
	var turns := _two_floats(layer.get("angles", [0.0, 360.0]))
	var count := int(layer.get("count", 1000))
	_empty()
	var mask := _n - 1
	for k in count:
		var place := Vector2(_random.randf(), _random.randf()) * _n
		var angle := deg_to_rad(_random.randf_range(turns.x, turns.y))
		var turn := _random.randf_range(-bend, bend)
		var length := _random.randf_range(long.x, long.y)
		var number := _random.randf()
		var on_top := float(k) / count * 0.5
		var steps := ceili(length)
		for step in steps:
			var t := float(step) / steps
			var way := Vector2.from_angle(angle + turn * t)
			place += way
			var half := wide * 0.5 * minf((1.0 - t) * 2.5, 1.0)
			var side := way.orthogonal()
			for w in range(-ceili(half), ceili(half) + 1):
				var across := absf(w) / maxf(half, 0.5)
				if across > 1.0:
					continue
				var at := place + side * w
				var i := (int(at.y) & mask) * _n + (int(at.x) & mask)
				var height := on_top + 0.5 * t * (1.0 - 0.4 * across * across)
				_shade[i] = height
				_there[i] = 1.0
				_pieces[i] = number


func _waves(layer: Dictionary) -> void:
	var count := int(layer.get("count", 8))
	var is_upright: bool = layer.get("upright", false)
	var sharp: float = layer.get("sharp", 1.0)
	var bent := _bent(layer)
	_shade.resize(_n * _n)
	var i := 0
	for y in _n:
		for x in _n:
			var at := float(x if is_upright else y)
			if not bent.is_empty():
				at += bent[0][i]
			_shade[i] = pow(0.5 + 0.5 * sin(at / _n * count * TAU), sharp)
			i += 1


## Rows that each lie over the next one, as on a roof.
func _steps(layer: Dictionary) -> void:
	var count := int(layer.get("count", 8))
	_shade.resize(_n * _n)
	for y in _n:
		var v := fposmod(float(y) / _n * count, 1.0)
		for x in _n:
			_shade[y * _n + x] = v


## Cloth: threads that go over and under each other.
func _weave(layer: Dictionary) -> void:
	var cells := _two(layer.get("cells", 32)) / 2 * 2
	var size := Vector2(_n, _n) / Vector2(cells)
	var numbers := PackedFloat32Array()
	for k in cells.x + cells.y:
		numbers.append(_random.randf())
	_shade.resize(_n * _n)
	var i := 0
	for y in _n:
		for x in _n:
			var cell := Vector2i(int(x / size.x), int(y / size.y))
			var inside := Vector2(x / size.x - cell.x, y / size.y - cell.y) * 2.0 - Vector2.ONE
			var is_across := (cell.x + cell.y) % 2 == 0
			var over := inside.x if is_across else inside.y
			var aside := inside.y if is_across else inside.x
			_shade[i] = sqrt(maxf(1.0 - aside * aside, 0.0)) * (0.45 + 0.55 * sqrt(maxf(1.0 - over * over, 0.0)))
			_pieces[i] = numbers[cell.y if is_across else cells.y + cell.x]
			i += 1


func _empty() -> void:
	_shade.resize(_n * _n)
	_shade.fill(0.0)
	_there.resize(_n * _n)
	_there.fill(0.0)


func _two(value: Variant) -> Vector2i:
	return Vector2i(int(value[0]), int(value[1])) if value is Array else Vector2i(int(value), int(value))


func _two_floats(value: Variant) -> Vector2:
	return Vector2(value[0], value[1]) if value is Array else Vector2(value, value)


# ----------------------------------------------------------------------------------------------------------------------
# Pictures


func _finish(job: Dictionary) -> Dictionary:
	var images := _images()
	var answer := {"glows": _glows, "color": "#" + _mean(images.color).to_html(false)}
	if "pixels" in job:
		var tile := _in_pixels(_lit(images), int(job.pixels), int(job.colors))
		answer.color = "#" + _mean(tile).to_html(false)
		images = {"color": tile}
		_side_by_side(tile, 4, maxi(512 / (tile.get_width() * 4), 1)).save_png(job.files.preview)
	else:
		_side_by_side(_lit(images), 2, 1).save_png(job.files.preview)
	for name: String in images:
		images[name].save_png(job.files[name])
	return answer


func _images() -> Dictionary:
	var count := _n * _n
	var per_meter := _n / _meters
	# What lies deeper than what is around it gets less light.
	var small := _smaller(_high, _n / 32)
	var around := _larger(small, Vector2i(32, 32))
	var reach := _meters / 32.0
	var normals := PackedByteArray()
	var surface := PackedByteArray()
	var picture := PackedByteArray()
	normals.resize(count * 3)
	surface.resize(count * 3)
	picture.resize(count * 3)
	var mask := _n - 1
	var i := 0
	for y in _n:
		var above := ((y - 1) & mask) * _n
		var below := ((y + 1) & mask) * _n
		var row := y * _n
		for x in _n:
			var right := _high[row + ((x + 1) & mask)] - _high[row + ((x - 1) & mask)]
			var down := _high[below + x] - _high[above + x]
			var normal := Vector3(-right * per_meter * 0.5, down * per_meter * 0.5, 1.0).normalized()
			var open := clampf(1.0 - (around[i] - _high[i]) / reach * 2.5, 0.25, 1.0)
			var c := _colors[i]
			var dark := lerpf(1.0, open, 0.4)
			var at := i * 3
			normals[at] = int(normal.x * 127.0 + 128.0)
			normals[at + 1] = int(normal.y * 127.0 + 128.0)
			normals[at + 2] = int(normal.z * 127.0 + 128.0)
			surface[at] = int(open * 255.0)
			surface[at + 1] = int(clampf(_rough[i], 0.04, 1.0) * 255.0)
			surface[at + 2] = int(clampf(_metal[i], 0.0, 1.0) * 255.0)
			picture[at] = int(clampf(c.r * dark, 0.0, 1.0) * 255.0)
			picture[at + 1] = int(clampf(c.g * dark, 0.0, 1.0) * 255.0)
			picture[at + 2] = int(clampf(c.b * dark, 0.0, 1.0) * 255.0)
			i += 1
	var images := {"color": Image.create_from_data(_n, _n, false, Image.FORMAT_RGB8, picture), "normal": Image.create_from_data(_n, _n, false, Image.FORMAT_RGB8, normals), "surface": Image.create_from_data(_n, _n, false, Image.FORMAT_RGB8, surface)}
	if _glows:
		var glow := Image.create_empty(_n, _n, false, Image.FORMAT_RGB8)
		for y in _n:
			for x in _n:
				glow.set_pixel(x, y, _glow[y * _n + x])
		images.glow = glow
	return images


func _mean(image: Image) -> Color:
	var sum := Vector3.ZERO
	var bytes := image.get_data()
	for i in range(0, bytes.size(), 3):
		sum += Vector3(bytes[i], bytes[i + 1], bytes[i + 2])
	sum /= bytes.size() / 3.0 * 255.0
	return Color(sum.x, sum.y, sum.z)


## A tile for a game with large points: small, and with only a few colors.
func _in_pixels(image: Image, size: int, count: int) -> Image:
	while image.get_width() > size: # Halves are the mean of four points, so nothing is lost.
		image.resize(image.get_width() / 2, image.get_height() / 2, Image.INTERPOLATE_BILINEAR)
	var points: Array[Vector3] = []
	for y in size:
		for x in size:
			var c := image.get_pixel(x, y)
			points.append(Vector3(c.r, c.g, c.b))
	var middle := Vector3.ZERO
	for point in points:
		middle += point / points.size()
	for i in points.size(): # What was averaged is flat, so the colors go further apart.
		points[i] = (middle + (points[i] - middle) * 1.35).clampf(0.0, 1.0)
	# Colors from dark to light that each stand for as many points, and then move to the middle of what is nearest to them.
	var sorted := points.duplicate()
	sorted.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.x * 0.3 + a.y * 0.6 + a.z * 0.1 < b.x * 0.3 + b.y * 0.6 + b.z * 0.1)
	var colors: Array[Vector3] = []
	for k in count:
		colors.append(sorted[int((k + 0.5) / count * sorted.size())])
	var chosen := PackedInt32Array()
	chosen.resize(points.size())
	for step in 8:
		var sums: Array[Vector4] = []
		sums.resize(count)
		for i in points.size():
			var best := 0
			for k in range(1, count):
				if points[i].distance_squared_to(colors[k]) < points[i].distance_squared_to(colors[best]):
					best = k
			chosen[i] = best
			sums[best] += Vector4(points[i].x, points[i].y, points[i].z, 1.0)
		for k in count:
			if sums[k].w > 0.0:
				colors[k] = Vector3(sums[k].x, sums[k].y, sums[k].z) / sums[k].w
	for i in points.size():
		var c := colors[chosen[i]]
		image.set_pixel(i % size, i / size, Color(c.x, c.y, c.z))
	return image


## The picture next to and below itself, so that a seam and what repeats can be seen.
func _side_by_side(one: Image, times: int, larger: int) -> Image:
	if larger > 1:
		one = one.duplicate()
		one.resize(one.get_width() * larger, one.get_height() * larger, Image.INTERPOLATE_NEAREST)
	var size := one.get_width()
	var all := Image.create_empty(size * times, size * times, false, Image.FORMAT_RGB8)
	for y in times:
		for x in times:
			all.blit_rect(one, Rect2i(0, 0, size, size), Vector2i(x, y) * size)
	return all


## The mean of squares of so many points.
func _smaller(field: PackedFloat32Array, square: int) -> PackedFloat32Array:
	var size := _n / square
	var sums := PackedFloat32Array()
	sums.resize(size * size)
	var i := 0
	for y in _n:
		var row := y / square * size
		for x in _n:
			sums[row + x / square] += field[i]
			i += 1
	for k in sums.size():
		sums[k] /= square * square
	return sums


## The material on something flat, with the sun low on the left above, as a game would light it.
func _lit(images: Dictionary) -> Image:
	var size := mini(_n, 256)
	var small := {}
	for name: String in images:
		small[name] = images[name].duplicate()
		small[name].resize(size, size, Image.INTERPOLATE_TRILINEAR if _n > size else Image.INTERPOLATE_NEAREST)
	var one := Image.create_empty(size, size, false, Image.FORMAT_RGB8)
	var sun := Vector3(-0.55, 0.55, 0.63).normalized()
	var middle := (sun + Vector3.BACK).normalized()
	for y in size:
		for x in size:
			var n: Color = small.normal.get_pixel(x, y)
			var s: Color = small.surface.get_pixel(x, y)
			var c: Color = small.color.get_pixel(x, y).srgb_to_linear()
			var normal := Vector3(n.r * 2.0 - 1.0, n.g * 2.0 - 1.0, n.b * 2.0 - 1.0).normalized()
			var power := 2.0 / maxf(pow(s.g, 4.0), 0.0005) - 2.0
			var shine := pow(maxf(normal.dot(middle), 0.0), power) * (power + 2.0) / 8.0
			var light := maxf(normal.dot(sun), 0.0)
			var mirror := Color(0.04, 0.04, 0.04).lerp(c, s.b)
			var sky := 0.35 * s.r
			var out := c * (1.0 - s.b) * (light * 1.25 + sky) + mirror * (minf(shine, 8.0) * light * 1.25 + sky * (1.6 - s.g) * (0.6 + 0.6 * normal.y))
			if "glow" in small:
				out += small.glow.get_pixel(x, y).srgb_to_linear() * 1.5
			one.set_pixel(x, y, Color(out.r, out.g, out.b).clamp().linear_to_srgb())
	return one
