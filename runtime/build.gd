extends SceneTree
## Builds the mesh of a model from its parts, with simpler versions for far away and with the shadows in its corners. Called by
## tools/bouldercat/model.py, which explains what a recipe can have.

const RAYS := 24
const DARKEST := 0.5 # What is left of a color in the deepest corner, 
const DARKEST_LEAVES := 0.72 # and between leaves, where light shines through.

var _random := RandomNumberGenerator.new()
var _moves := false
var _pieces: Array[_Piece] = []
var _outs := PackedVector3Array() # Where each triangle faces, those of things first,
var _firm_faces := 0 # and how many of those there are.
var _solids := [] # For the physics: {"kind", "at", and what that kind needs}.
var _face_bones := [] # Which bones each triangle follows, when there are bones,
var _next_to := [] # and for each bone the bones that it touches: itself, the one above and those below it.
var _bones := {} # {"at", "parent", "soles"} by name, for what moves by itself.


## One part, once. Points are shared by the triangles that touch, so that round things look round.
class _Piece:
	var part := ""
	var material := ""
	var points := PackedVector3Array()
	var corners := PackedInt32Array() # Three for each triangle.
	var colors := PackedColorArray() # Of each point. The alpha is how far the wind moves it.
	var outs := PackedVector3Array() # Where each point faces. Empty: found from the triangles.
	var soft := 50.0 # An edge sharper than this many degrees is seen as an edge.
	var levels: Array[_Piece] = [] # For leaves: what is drawn instead from further away.
	var is_thing := true # And no leaves, which may hang in the air.
	var bones: Array = [] # What it hangs on. With several, one after the other, it bends where the next one begins.
	var blend := 0.05 # Over how many meters it bends.


func _init() -> void:
	var words := OS.get_cmdline_user_args()
	var answers := []
	for job: Dictionary in JSON.parse_string(FileAccess.get_file_as_string(words[0])):
		answers.append(_make(job))
	var file := FileAccess.open(words[1], FileAccess.WRITE)
	file.store_string(JSON.stringify(answers))
	quit()


func _make(job: Dictionary) -> Dictionary:
	_random.seed = hash(int(job.seed))
	_moves = job.moves
	_pieces.clear()
	_solids = []
	_bones = job.recipe.get("bones", {})
	_add_all(job.recipe.parts, Transform3D.IDENTITY, "", [])
	var all := AABB()
	var is_first := true
	for piece in _pieces:
		var box := _box_of(piece.points)
		all = box if is_first else all.merge(box)
		is_first = false
	if _pieces.is_empty():
		return {"wrong": "Nothing in this recipe can be seen."}
	var longest := all.get_longest_axis_size()
	var triangles := 0
	for piece in _pieces:
		if piece.outs.is_empty():
			_split(piece, clampf(longest / 4.0, 0.04, 1.1))
		triangles += piece.corners.size() / 3
	if triangles > 200000:
		return {"wrong": "This model has %d triangles. 200000 is the most, and a few thousand is usual for one thing." % triangles}
	var mesh := _mesh(job, all)
	var error := ResourceSaver.save(mesh, job.file, ResourceSaver.FLAG_COMPRESS)
	if error:
		return {"wrong": "The mesh can't be saved: " + error_string(error)}
	var clips := {}
	if not _bones.is_empty():
		mesh.take_over_path(job.mesh_path) # So that the scene names the file, and doesn't hold it.
		clips = _living(job, mesh)
	var names := []
	triangles = 0
	for surface in mesh.get_surface_count():
		names.append(mesh.surface_get_name(surface))
		triangles += mesh.surface_get_array_index_len(surface) / 3
	return {"size": _list(all.size), "lowest": all.position.y, "middle": _list(all.get_center()), "triangles": triangles, "materials": names, "solids": _solids, "floats": _floating() if _bones.is_empty() else [], "clips": clips}


static func _list(v: Vector3) -> Array:
	return [snappedf(v.x, 0.001), snappedf(v.y, 0.001), snappedf(v.z, 0.001)]


static func _vector(value: Variant, usual := Vector3.ZERO) -> Vector3:
	if value == null:
		return usual
	return Vector3(value[0], value[1], value[2]) if value is Array else Vector3.ONE * float(value)


static func _box_of(points: PackedVector3Array) -> AABB:
	var box := AABB(points[0], Vector3.ZERO)
	for point in points:
		box = box.expand(point)
	return box


# ----------------------------------------------------------------------------------------------------------------------
# Parts


func _add_all(parts: Array, where: Transform3D, above: String, bones: Array) -> void:
	var number := 0
	for part: Dictionary in parts:
		number += 1
		var turn := _vector(part.get("turn")) * PI / 180.0
		var places: Array[Transform3D] = [Transform3D(Basis.from_euler(turn) * Basis.from_scale(_vector(part.get("scale"), Vector3.ONE)), _vector(part.get("at")))]
		var repeats: Variant = part.get("repeat", [])
		for repeat: Dictionary in repeats if repeats is Array else [repeats]:
			var more: Array[Transform3D] = []
			for i in int(repeat.count):
				var step := Transform3D(Basis.IDENTITY, _vector(repeat.get("step")) * i)
				if "step" not in repeat or "turn" in repeat: # Around the middle of the model.
					step = Transform3D(Basis(Vector3.UP, deg_to_rad(float(repeat.get("turn", 360.0 / float(repeat.count)))) * i), step.origin)
				for place in places:
					more.append(step * place)
			places = more
		for axis: String in part.get("mirror", ""):
			var flip := Transform3D(Basis.from_scale(Vector3(-1, 1, 1) if axis == "x" else Vector3(1, 1, -1)), Vector3.ZERO)
			for place: Transform3D in places.duplicate():
				places.append(flip * place)
		var own: Array = bones if "bone" not in part else part.bone if part.bone is Array else [part.bone]
		for place in places:
			if "parts" in part:
				_add_all(part.parts, where * place, above + "%d." % number, own)
			else:
				_add(part, where * place, above + str(number), own)


func _add(part: Dictionary, where: Transform3D, name: String, bones: Array) -> void:
	var piece: _Piece = call("_" + part.shape, part)
	piece.bones = bones if not bones.is_empty() else [_bones.keys()[0]] if not _bones.is_empty() else []
	piece.blend = float(part.get("blend", 0.05))
	if _bones.is_empty() and part.get("solid", piece.is_thing):
		_solid(part, piece, where)
	if not part.get("shown", true):
		return
	piece.part = "%s (%s)" % [name, part.shape]
	piece.material = part.get("material", "" if piece.is_thing else "leaves")
	piece.soft = 0.0 if part.get("flat", false) else 24.0 if "cuts" in part else 50.0
	var light := 1.0 + _random.randf_range(-1, 1) * float(part.get("vary", 0.0))
	for one: _Piece in [piece] + piece.levels:
		one.material = piece.material
		if one.colors.is_empty():
			_color(one, part.get("color", "#a0a0a0"))
		for i in one.points.size():
			one.points[i] = where * one.points[i]
			var color := one.colors[i]
			one.colors[i] = Color(clampf(color.r * light, 0, 1), clampf(color.g * light, 0, 1), clampf(color.b * light, 0, 1), color.a)
		for i in one.outs.size():
			one.outs[i] = (where.basis * one.outs[i]).normalized()
		if one.outs.is_empty():
			_face_out(one)
	_pieces.append(piece)


## The same shape turned inside out would be invisible from outside.
func _face_out(piece: _Piece) -> void:
	var volume := 0.0
	var middle := piece.points[0]
	for i in range(0, piece.corners.size(), 3):
		volume += (piece.points[piece.corners[i]] - middle).dot((piece.points[piece.corners[i + 1]] - middle).cross(piece.points[piece.corners[i + 2]] - middle))
	if volume > 0.0: # Seen from outside, the corners go clockwise.
		for i in range(0, piece.corners.size(), 3):
			var last := piece.corners[i + 2]
			piece.corners[i + 2] = piece.corners[i + 1]
			piece.corners[i + 1] = last


static func _ramp(color: Variant) -> Array[Color]:
	var ramp: Array[Color] = []
	for one: String in color if color is Array else [color]:
		ramp.append(Color(one))
	return ramp


static func _along(ramp: Array[Color], share: float) -> Color:
	var place := clampf(share, 0.0, 1.0) * (ramp.size() - 1)
	return ramp[int(place)].lerp(ramp[mini(int(place) + 1, ramp.size() - 1)], place - int(place))


## From its lowest point to its highest.
func _color(piece: _Piece, color: Variant) -> void:
	var ramp := _ramp(color)
	var box := _box_of(piece.points)
	for point in piece.points:
		piece.colors.append(Color(_along(ramp, (point.y - box.position.y) / maxf(box.size.y, 0.0001)), 0.0))


# ----------------------------------------------------------------------------------------------------------------------
# Shapes. All have their middle in the origin, as those of Godot have.


func _box(part: Dictionary) -> _Piece:
	var piece := _Piece.new()
	var half := _vector(part.size) / 2.0
	var round_ := minf(float(part.get("round", 0.0)), half[half.min_axis_index()] * 0.98)
	var narrower: Variant = part.get("taper", 1.0)
	var top := Vector2(narrower[0], narrower[1]) if narrower is Array else Vector2.ONE * float(narrower)
	var numbers := {}
	var number := func(side: int, signs: Vector3) -> int: # A corner has a point on each of its three sides.
		var key := Vector4i(side if round_ > 0.0 else 0, int(signs.x), int(signs.y), int(signs.z))
		if key not in numbers:
			numbers[key] = piece.points.size()
			var point := (half - Vector3.ONE * round_) * signs
			point[side] = half[side] * signs[side]
			var up := (point.y + half.y) / (2.0 * half.y)
			piece.points.append(Vector3(point.x * lerpf(1.0, top.x, up), point.y, point.z * lerpf(1.0, top.y, up)))
		return numbers[key]
	for side in 3:
		var a := (side + 1) % 3
		var b := (side + 2) % 3
		for s: float in [-1.0, 1.0]:
			var around: Array[Vector3] = []
			for pair: Vector2 in [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]:
				var signs := Vector3.ZERO
				signs[side] = s
				signs[a] = pair.x
				signs[b] = pair.y
				around.append(signs)
			_outward(piece, around.map(func(signs: Vector3) -> int: return number.call(side, signs)))
			if round_ <= 0.0:
				continue
			for t: float in [-1.0, 1.0]: # The edge between this side and the next one.
				var from := Vector3.ZERO
				from[side] = s
				from[a] = t
				from[b] = -1.0
				var to := from
				to[b] = 1.0
				_outward(piece, [number.call(side, from), number.call(side, to), number.call(a, to), number.call(a, from)])
	if round_ > 0.0:
		for i in 8:
			var signs := Vector3(1 if i & 1 else -1, 1 if i & 2 else -1, 1 if i & 4 else -1)
			_outward(piece, [number.call(0, signs), number.call(1, signs), number.call(2, signs)])
	return piece


## A flat piece with three or more corners of something that has its middle in the origin and no dents.
func _outward(piece: _Piece, around: Array) -> void:
	var middle := Vector3.ZERO
	for i: int in around:
		middle += piece.points[i]
	var normal := Plane(piece.points[around[0]], piece.points[around[1]], piece.points[around[2]]).normal
	if normal.dot(middle) < 0.0:
		around.reverse()
	for i in range(1, around.size() - 1):
		piece.corners.append_array([around[0], around[i], around[i + 1]])


func _cylinder(part: Dictionary) -> _Piece:
	var radius: Variant = part.radius
	var low := float(radius[0] if radius is Array else radius)
	var high := float(radius[1] if radius is Array else radius)
	var half := float(part.height) / 2.0
	var round_ := minf(float(part.get("round", 0.0)), minf(maxf(low, high), half) * 0.98)
	var line := [[0.0, -half], [low, -half], [high, half], [0.0, half]]
	if round_ > 0.0:
		line = [[0.0, -half], [maxf(low - round_, 0.0), -half], [low, minf(round_ - half, 0.0)], [high, maxf(half - round_, 0.0)], [maxf(high - round_, 0.0), half], [0.0, half]]
	return _turned({"line": line, "sides": part.get("sides", 16)})


## A line of [distance from the middle, height] that goes around, as on a potter's wheel.
func _turned(part: Dictionary) -> _Piece:
	var piece := _Piece.new()
	var line: Array = part.line.duplicate()
	var sides := int(part.get("sides", 16))
	if part.get("ring", false):
		line.append(line[0])
	else:
		if line[0][0] > 0.0:
			line.push_front([0.0, line[0][1]])
		if line[-1][0] > 0.0:
			line.append([0.0, line[-1][1]])
	var finer := [line[0]] # So that the triangles don't become much higher than wide, which would show in the shadows.
	for i in range(1, line.size()):
		var from := Vector2(line[i - 1][0], line[i - 1][1])
		var to := Vector2(line[i][0], line[i][1])
		var pieces := ceili(from.distance_to(to) / maxf(TAU * maxf(from.x, to.x) / sides * 2.5, 0.02)) if from.x > 0.0 and to.x > 0.0 else 1
		for k in range(1, mini(pieces, 12) + 1):
			var between := from.lerp(to, float(k) / mini(pieces, 12))
			finer.append([between.x, between.y])
	line = finer
	var rows: Array[PackedInt32Array] = []
	for i in line.size():
		var row := PackedInt32Array()
		if i == line.size() - 1 and part.get("ring", false):
			row = rows[0]
		elif line[i][0] <= 0.00001:
			row.append(piece.points.size())
			piece.points.append(Vector3(0, line[i][1], 0))
		else:
			for k in sides:
				row.append(piece.points.size())
				piece.points.append(Vector3(0, line[i][1], line[i][0]).rotated(Vector3.UP, TAU * k / sides))
		rows.append(row)
	_skin(piece, rows)
	return piece


## Something with a different size at every height: a body, a head, a shoe. A line of [height, width, depth, how far to the front].
func _loft(part: Dictionary) -> _Piece:
	var piece := _Piece.new()
	var line: Array[Vector4] = []
	for row: Array in part.line:
		line.append(Vector4(row[0], row[1], row[2], row[3] if row.size() > 3 else 0.0))
	var steps := int(part.get("steps", 1)) if line.size() > 2 else 1
	var finer: Array[Vector4] = [line[0]]
	for i in line.size() - 1:
		for k in range(1, steps + 1):
			if steps == 1:
				finer.append(line[i + 1])
			else:
				var before := line[maxi(i - 1, 0)]
				var after := line[mini(i + 2, line.size() - 1)]
				var row := Vector4.ZERO
				for axis in 4:
					row[axis] = cubic_interpolate(line[i][axis], line[i + 1][axis], before[axis], after[axis], float(k) / steps)
				finer.append(Vector4(row.x, maxf(row.y, 0.0), maxf(row.z, 0.0), row.w))
	var sides := int(part.get("sides", 12))
	var square := 2.0 / lerpf(2.0, 8.0, float(part.get("square", 0.0)))
	var rows: Array[PackedInt32Array] = []
	for i in finer.size():
		var row := finer[i]
		var ring := PackedInt32Array()
		var is_tip := row.y < 0.0001 and row.z < 0.0001
		if (i == 0 or i == finer.size() - 1) and not is_tip:
			var middle := PackedInt32Array([piece.points.size()])
			piece.points.append(Vector3(0, row.x, row.w))
			if i == 0:
				rows.append(middle)
		for k in 1 if is_tip else sides:
			var angle := TAU * (k + 0.5) / sides
			ring.append(piece.points.size())
			piece.points.append(Vector3(signf(sin(angle)) * pow(absf(sin(angle)), square) * row.y / 2.0, row.x, signf(cos(angle)) * pow(absf(cos(angle)), square) * row.z / 2.0 + row.w))
		rows.append(ring)
		if i == finer.size() - 1 and not is_tip:
			rows.append(PackedInt32Array([ring[0] - 1]))
	_skin(piece, rows)
	return piece


## Triangles between rings of points. A ring of one point is a tip.
func _skin(piece: _Piece, rows: Array[PackedInt32Array]) -> void:
	for i in rows.size() - 1:
		var low := rows[i]
		var high := rows[i + 1]
		var sides := maxi(low.size(), high.size())
		if sides == 1:
			continue
		for k in sides:
			var next := (k + 1) % sides
			if low.size() > 1:
				piece.corners.append_array([low[k], low[next], high[k % high.size()]])
			if high.size() > 1:
				piece.corners.append_array([low[next % low.size()], high[next], high[k]])


func _ball(part: Dictionary) -> _Piece:
	var piece := _Piece.new()
	var sphere := _sphere(int(part.get("detail", 2)))
	piece.points = sphere[0]
	piece.corners = sphere[1]
	var bumpy := float(part.get("bumpy", 0.0))
	var noise := FastNoiseLite.new()
	noise.seed = _random.randi()
	noise.frequency = float(part.get("bumps", 1.0)) * 0.7
	var cuts: Array[Plane] = []
	for i in int(part.get("cuts", 0)):
		cuts.append(Plane(Vector3(_random.randfn(), _random.randfn(), _random.randfn()).normalized(), _random.randf_range(0.55, 0.92)))
	var size := _vector(part.radius)
	for i in piece.points.size():
		var point := piece.points[i]
		for cut in cuts:
			var over := cut.distance_to(point)
			if over > 0.0:
				point -= cut.normal * over
		if bumpy > 0.0:
			point *= 1.0 + bumpy * noise.get_noise_3dv(piece.points[i] * 1.0)
		piece.points[i] = point * size
	return piece


func _sphere(detail: int) -> Array:
	var t := (1.0 + sqrt(5.0)) / 2.0
	var points := PackedVector3Array()
	for v: Vector3 in [Vector3(-1, t, 0), Vector3(1, t, 0), Vector3(-1, -t, 0), Vector3(1, -t, 0), Vector3(0, -1, t), Vector3(0, 1, t), Vector3(0, -1, -t), Vector3(0, 1, -t), Vector3(t, 0, -1), Vector3(t, 0, 1), Vector3(-t, 0, -1), Vector3(-t, 0, 1)]:
		points.append(v.normalized())
	var corners := PackedInt32Array([0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11, 1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8, 3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9, 4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1])
	for i in detail:
		var between := {}
		var finer := PackedInt32Array()
		for k in range(0, corners.size(), 3):
			var middles: Array[int] = []
			for side in 3:
				var a := corners[k + side]
				var b := corners[k + (side + 1) % 3]
				var key := Vector2i(mini(a, b), maxi(a, b))
				if key not in between:
					between[key] = points.size()
					points.append((points[a] + points[b]).normalized())
				middles.append(between[key])
			finer.append_array([corners[k], middles[0], middles[2], middles[0], corners[k + 1], middles[1], middles[2], middles[1], corners[k + 2], middles[0], middles[1], middles[2]])
		corners = finer
	return [points, corners]


## A branch, pipe or rope along a line of points.
func _tube(part: Dictionary) -> _Piece:
	var piece := _Piece.new()
	var line := PackedVector3Array()
	for point: Array in part.line:
		line.append(_vector(point))
	var radius: Variant = part.radius
	var wide := PackedFloat32Array()
	for i in line.size():
		var place := float(i) / (line.size() - 1)
		if radius is Array:
			var at: float = place * (radius.size() - 1)
			wide.append(lerpf(radius[int(at)], radius[mini(int(at) + 1, radius.size() - 1)], at - int(at)))
		else:
			wide.append(radius)
	var steps := int(part.get("steps", 1)) if line.size() > 2 else 1
	if steps > 1: # Bent instead of with corners.
		var bent := PackedVector3Array()
		var widths := PackedFloat32Array()
		for i in line.size() - 1:
			for k in steps:
				bent.append(line[i].cubic_interpolate(line[i + 1], line[maxi(i - 1, 0)], line[mini(i + 2, line.size() - 1)], float(k) / steps))
				widths.append(lerpf(wide[i], wide[i + 1], float(k) / steps))
		bent.append(line[-1])
		widths.append(wide[-1])
		line = bent
		wide = widths
	var sides := int(part.get("sides", 8))
	var ahead := (line[1] - line[0]).normalized()
	var side := ahead.cross(Vector3.UP if absf(ahead.y) < 0.9 else Vector3.RIGHT).normalized()
	var rows: Array[PackedInt32Array] = []
	for i in line.size():
		var next := (line[mini(i + 1, line.size() - 1)] - line[maxi(i - 1, 0)]).normalized()
		if not next.is_zero_approx():
			side = (side - next * side.dot(next)).normalized() # Doesn't twist.
			ahead = next
		if i == 0 and wide[i] > 0.0:
			rows.append(PackedInt32Array([piece.points.size()]))
			piece.points.append(line[i])
		var row := PackedInt32Array()
		for k in sides if wide[i] > 0.0 else 1:
			row.append(piece.points.size())
			piece.points.append(line[i] + side.rotated(ahead, TAU * k / sides) * wide[i])
		rows.append(row)
		if i == line.size() - 1 and wide[i] > 0.0:
			rows.append(PackedInt32Array([piece.points.size()]))
			piece.points.append(line[i])
	_skin(piece, rows)
	return piece


## A flat shape cut out of a board: an outline of [x, y], and how thick it is.
func _plate(part: Dictionary) -> _Piece:
	var piece := _Piece.new()
	var outline := _outline(part)
	var half := float(part.depth) / 2.0
	for z: float in [half, -half]:
		for point in outline:
			piece.points.append(Vector3(point.x, point.y, z))
	var count := outline.size()
	var inside := Geometry2D.triangulate_polygon(outline)
	for i in range(0, inside.size(), 3):
		_facing(piece, inside[i], inside[i + 1], inside[i + 2], Vector3.BACK)
		_facing(piece, inside[i] + count, inside[i + 1] + count, inside[i + 2] + count, Vector3.FORWARD)
	var turn := -1.0 if Geometry2D.is_polygon_clockwise(outline) else 1.0
	for i in count:
		var next := (i + 1) % count
		var out := Vector3(outline[next].y - outline[i].y, outline[i].x - outline[next].x, 0) * turn
		_facing(piece, i, next, next + count, out)
		_facing(piece, i, next + count, i + count, out)
	return piece


## A triangle that is seen from where `out` points to.
func _facing(piece: _Piece, a: int, b: int, c: int, out: Vector3) -> void:
	if Plane(piece.points[a], piece.points[b], piece.points[c]).normal.dot(out) < 0.0:
		piece.corners.append_array([a, c, b])
	else:
		piece.corners.append_array([a, b, c])


static func _outline(part: Dictionary) -> PackedVector2Array:
	var outline := PackedVector2Array()
	for point: Array in part.line:
		outline.append(Vector2(point[0], point[1]))
	return outline


## Many small leaves around a middle. They face away from it, so that light falls on them as on something round.
func _leaves(part: Dictionary) -> _Piece:
	var size := _vector(part.radius)
	var ramp := _ramp(part.get("color", ["#2f5a24", "#6f9c3a"]))
	var leaf: Array = part.get("leaf", [size.x * 0.35, size.x * 0.2])
	var count := int(part.get("count", 200))
	var piece := _tuft(size, count, leaf[0], leaf[1], ramp, float(part.get("sway", 0.03)))
	var middle := _tuft(size, ceili(count / 4.0), leaf[0] * 1.8, leaf[1] * 1.9, ramp, float(part.get("sway", 0.03)))
	var far := _lump(size * 1.0, 1, ramp, 0.35)
	piece.levels = [middle, far]
	return piece


func _tuft(size: Vector3, count: int, length: float, width: float, ramp: Array[Color], sway: float) -> _Piece:
	var piece := _lump(size * 0.72, 1, ramp, 0.05) # So that nobody looks through it.
	piece.is_thing = false
	for i in count:
		# Evenly over a ball, with some left over to chance.
		var y := 1.0 - 2.0 * (i + 0.5) / count
		var angle := i * 2.39996 + _random.randf_range(-0.3, 0.3)
		var out := Vector3(cos(angle) * sqrt(1.0 - y * y), y, sin(angle) * sqrt(1.0 - y * y))
		var depth := _random.randf_range(0.8, 1.0)
		var along := out.cross(Vector3(_random.randfn(), _random.randfn(), _random.randfn())).normalized()
		along = (along + out * _random.randf_range(0.1, 0.8) + Vector3.DOWN * 0.25).normalized()
		var side := along.cross(out).normalized().rotated(along, _random.randf_range(-0.6, 0.6))
		var from := out * size * depth - along * length * 0.4
		var long := length * _random.randf_range(0.75, 1.2)
		var color := _along(ramp, (y * 0.5 + 0.5) * 0.55 + (depth - 0.8) * 1.2 + _random.randf_range(0.0, 0.25))
		var first := piece.points.size()
		piece.points.append_array([from, from + along * long * 0.45 + side * width * 0.5, from + along * long, from + along * long * 0.45 - side * width * 0.5])
		piece.corners.append_array([first, first + 1, first + 2, first, first + 2, first + 3])
		for k in 4:
			piece.outs.append((out / size.normalized() + side * [0.0, 0.35, 0.0, -0.35][k]).normalized())
			piece.colors.append(Color(color.darkened(0.18 if k == 0 else 0.0), sway * [0.3, 0.8, 1.0, 0.8][k]))
	return piece


func _lump(size: Vector3, detail: int, ramp: Array[Color], at_least: float) -> _Piece:
	var piece := _Piece.new()
	var sphere := _sphere(detail)
	piece.points = sphere[0]
	piece.corners = sphere[1]
	for i in piece.points.size():
		var out := piece.points[i]
		piece.points[i] = out * size
		piece.outs.append((out / size.normalized()).normalized())
		piece.colors.append(Color(_along(ramp, at_least + (out.y * 0.5 + 0.5) * 0.55), 0.0))
	for i in range(0, piece.corners.size(), 3): # Clockwise from outside.
		if Plane(piece.points[piece.corners[i]], piece.points[piece.corners[i + 1]], piece.points[piece.corners[i + 2]]).normal.dot(piece.points[piece.corners[i]]) < 0.0:
			var last := piece.corners[i + 2]
			piece.corners[i + 2] = piece.corners[i + 1]
			piece.corners[i + 1] = last
	return piece


## Long leaves that begin at a stem and bend down: palms, ferns, grass, petals, the branches of a pine.
func _fronds(part: Dictionary) -> _Piece:
	var piece := _blades(part, 1, 1.0)
	piece.levels = [_blades(part, 2, 1.7), _blades(part, 4, 2.6)]
	return piece


func _blades(part: Dictionary, each: int, wider: float) -> _Piece:
	var piece := _Piece.new()
	piece.is_thing = false
	var ramp := _ramp(part.get("color", ["#2f5a24", "#6f9c3a"]))
	var rows := int(part.get("rows", 1))
	var count := int(part.count)
	var height := float(part.get("height", 0.0))
	var lengths := _pair(part.length)
	var ups := _pair(part.get("up", 45.0))
	var droop := deg_to_rad(float(part.get("droop", 40.0)))
	var spread := float(part.get("spread", 0.0))
	var uneven := float(part.get("uneven", 0.15))
	var width := float(part.width) * wider
	var fold := float(part.get("fold", 0.3))
	var bends := int(part.get("bends", 3))
	var jagged := float(part.get("jagged", 0.0)) if each == 1 else 0.0
	if each > 1:
		bends = mini(maxi(bends - 1, 1), 3)
	var sway := float(part.get("sway", 0.05))
	for row in rows:
		var share := float(row) / maxi(rows - 1, 1)
		var many := maxi(roundi(count * lerpf(1.0, 0.6, share if rows > 1 else 0.0)), 1)
		var begin := _random.randf() * TAU
		for i in range(0, many, each):
			var angle := begin + TAU * i / many + _random.randf_range(-1, 1) * uneven * 3.0 / sqrt(many)
			var out := Vector3(cos(angle), 0, sin(angle))
			var side := Vector3(-out.z, 0, out.x)
			var length := lerpf(lengths.x, lengths.y, share) * (1.0 + _random.randf_range(-1, 1) * uneven)
			var up := deg_to_rad(lerpf(ups.x, ups.y, share)) + _random.randf_range(-1, 1) * uneven * 0.6
			var place := Vector3(0, share * height - height / 2.0 + _random.randf_range(-1, 1) * uneven * height / rows, 0)
			if spread > 0.0:
				var middle := _random.randf() * TAU
				place += Vector3(cos(middle), 0, sin(middle)) * sqrt(_random.randf()) * spread
			var light := 1.0 + _random.randf_range(-1, 1) * uneven * 0.8
			var before := -1
			for k in bends + 1:
				var t := float(k) / bends
				var bend := up - droop * t
				var direction := out * cos(bend) + Vector3.UP * sin(bend)
				var normal := side.cross(direction)
				if normal.y < 0.0 and up < 1.3:
					normal = -normal
				var wide := width * 0.5 * (lerpf(float(part.get("begins", 0.3)), 1.0, minf(t * 2.5, 1.0)) if t < 0.5 else sqrt(maxf(1.0 - pow(t * 2.0 - 1.0, 2.0), 0.0)))
				if k % 2 == 0 and k > 0:
					wide *= 1.0 - jagged
				var color := _along(ramp, t * 0.75 + share * 0.25 if rows > 1 else t)
				color = Color(clampf(color.r * light, 0, 1), clampf(color.g * light, 0, 1), clampf(color.b * light, 0, 1), sway * t * t * length)
				var now := piece.points.size()
				var down := normal * -wide * fold
				piece.points.append_array([place + side * wide + down, place, place - side * wide + down])
				# Towards the outside as well, so that a tree looks round.
				var facing := (normal + out * 0.6 + Vector3.UP * 0.3).normalized()
				piece.outs.append_array([(facing + side * fold).normalized(), facing, (facing - side * fold).normalized()])
				piece.colors.append_array([color, Color(color.darkened(0.12), color.a), color])
				if before >= 0:
					for j in 2:
						piece.corners.append_array([before + j, before + j + 1, now + j])
						if k < bends:
							piece.corners.append_array([before + j + 1, now + j + 1, now + j])
				before = now
				place += direction * length / bends
	return piece


static func _pair(value: Variant) -> Vector2:
	return Vector2(value[0], value[1]) if value is Array else Vector2.ONE * float(value)


# ----------------------------------------------------------------------------------------------------------------------
# For the physics


func _solid(part: Dictionary, piece: _Piece, where: Transform3D) -> void:
	var stretched := where.basis.get_scale()
	var straight := Transform3D(where.basis.orthonormalized(), where.origin)
	if where.basis.determinant() < 0.0: # A mirrored box is the same box. Of anything else the points are mirrored.
		straight.basis = Basis(-straight.basis.x, straight.basis.y, straight.basis.z)
	if part.shape == "box" and part.get("taper", 1.0) is float and is_equal_approx(part.get("taper", 1.0), 1.0):
		_solids.append({"kind": "box", "at": _transform(straight), "size": _list(_vector(part.size) * stretched.abs())})
	elif part.shape == "cylinder" and not part.radius is Array:
		_solids.append({"kind": "cylinder", "at": _transform(straight), "radius": part.radius, "height": part.height})
	elif part.shape == "ball" and not part.radius is Array and "cuts" not in part and "bumpy" not in part:
		_solids.append({"kind": "ball", "at": _transform(straight), "radius": part.radius})
	elif part.shape == "plate":
		for convex in Geometry2D.decompose_polygon_in_convex(_outline(part)):
			var points := PackedVector3Array()
			for point in convex:
				for side: float in [-0.5, 0.5]:
					points.append(where * Vector3(point.x, point.y, side * float(part.depth)))
			_solids.append({"kind": "points", "points": _numbers(points)})
	else:
		# Only the points that stick out, seen from many sides.
		var chosen := {}
		for ray in _directions(48):
			var best := 0
			for i in piece.points.size():
				if ray.dot(piece.points[i]) > ray.dot(piece.points[best]):
					best = i
			chosen[best] = true
		var points := PackedVector3Array()
		for i: int in chosen:
			points.append(where * piece.points[i])
		_solids.append({"kind": "points", "points": _numbers(points)})


static func _transform(t: Transform3D) -> Array:
	var numbers := []
	for row in 3:
		numbers.append_array([t.basis.x[row], t.basis.y[row], t.basis.z[row]])
	numbers.append_array([t.origin.x, t.origin.y, t.origin.z])
	return numbers.map(func(v: float) -> float: return snappedf(v, 0.00001))


static func _numbers(points: PackedVector3Array) -> Array:
	var numbers := []
	for point in points:
		numbers.append_array(_list(point))
	return numbers


static func _directions(count: int) -> PackedVector3Array:
	var rays := PackedVector3Array()
	for i in count:
		var y := 1.0 - 2.0 * (i + 0.5) / count
		rays.append(Vector3(cos(i * 2.39996) * sqrt(1.0 - y * y), y, sin(i * 2.39996) * sqrt(1.0 - y * y)))
	return rays


## Parts that nothing holds up. Two parts whose boxes don't touch can't touch each other.
func _floating() -> Array:
	var boxes: Array[AABB] = []
	for piece in _pieces:
		boxes.append(_box_of(piece.points).grow(0.005))
	var held := {}
	var next: Array[int] = []
	var lowest := INF
	for box in boxes:
		lowest = minf(lowest, box.position.y)
	for i in boxes.size():
		if boxes[i].position.y < (lowest + 0.02 if _moves else maxf(lowest + 0.02, 0.02)):
			held[i] = true
			next.append(i)
	while not next.is_empty():
		var one: int = next.pop_back()
		for i in boxes.size():
			if i not in held and boxes[i].intersects(boxes[one]):
				held[i] = true
				next.append(i)
	var names := {}
	for i in boxes.size():
		if i not in held:
			names[_pieces[i].part] = true
	return names.keys()


# ----------------------------------------------------------------------------------------------------------------------
# The mesh


## The shadows are in the points, so a large wall needs points in between.
func _split(piece: _Piece, longest: float) -> void:
	for again in 4:
		var between := {}
		for i in range(0, piece.corners.size(), 3):
			for side in 3:
				var a := piece.corners[i + side]
				var b := piece.corners[i + (side + 1) % 3]
				var key := Vector2i(mini(a, b), maxi(a, b))
				if key not in between and piece.points[a].distance_to(piece.points[b]) > longest:
					between[key] = piece.points.size()
					piece.points.append((piece.points[a] + piece.points[b]) / 2.0)
					piece.colors.append(piece.colors[a].lerp(piece.colors[b], 0.5))
		if between.is_empty():
			return
		var finer := PackedInt32Array()
		for i in range(0, piece.corners.size(), 3):
			var c := [piece.corners[i], piece.corners[i + 1], piece.corners[i + 2]]
			var m := [0, 1, 2].map(func(side: int) -> int: return between.get(Vector2i(mini(c[side], c[(side + 1) % 3]), maxi(c[side], c[(side + 1) % 3])), -1))
			var cut := m.filter(func(v: int) -> bool: return v >= 0).size()
			if cut == 0:
				finer.append_array(c)
			elif cut == 3:
				finer.append_array([c[0], m[0], m[2], m[0], c[1], m[1], m[2], m[1], c[2], m[0], m[1], m[2]])
			else:
				while m[0] < 0 or cut == 2 and m[1] < 0: # Turned, until the first side is cut, and with two the second as well.
					c.push_back(c.pop_front())
					m.push_back(m.pop_front())
				if cut == 1:
					finer.append_array([c[0], m[0], c[2], m[0], c[1], c[2]])
				else:
					finer.append_array([m[0], c[1], m[1], c[0], m[0], m[1], c[0], m[1], c[2]])
		piece.corners = finer


func _mesh(job: Dictionary, all: AABB) -> ArrayMesh:
	var hindering := PackedVector3Array()
	_outs.clear()
	_face_bones.clear()
	_next_to = _bones.keys().map(func(name: String) -> Array: return _bones.keys().filter(func(other: String) -> bool: return other == name or _bones[other].get("parent", "") == name or _bones[name].get("parent", "") == other))
	for with_leaves: bool in [false, true]:
		for piece in _pieces:
			if piece.outs.is_empty() == with_leaves:
				continue
			for i in range(0, piece.corners.size(), 3):
				var face := Plane(piece.points[piece.corners[i]], piece.points[piece.corners[i + 1]], piece.points[piece.corners[i + 2]])
				hindering.append_array([piece.points[piece.corners[i]], piece.points[piece.corners[i + 1]], piece.points[piece.corners[i + 2]]])
				_outs.append(face.normal)
				if not _bones.is_empty():
					_face_bones.append(piece.bones)
		if not with_leaves:
			_firm_faces = _outs.size()
	var shape := TriangleMesh.new()
	shape.create_from_faces(hindering)
	var far := clampf(all.get_longest_axis_size() * (0.3 if _bones.is_empty() else 0.1), 0.05, 1.2)
	var by_material := {}
	for piece in _pieces:
		by_material.get_or_add(piece.material, []).append(piece)
	var names := by_material.keys()
	names.sort()
	var mesh := ArrayMesh.new()
	for name: String in names:
		var about: Dictionary = job.materials.get(name, {})
		var arrays := []
		var ways := {} # From which size on the screen which triangles are drawn.
		if by_material[name].any(func(piece: _Piece) -> bool: return not piece.levels.is_empty()):
			arrays = _leafy(by_material[name], ways)
		else:
			arrays = _firm(by_material[name])
		_shadows(arrays, shape, far, DARKEST if ways.is_empty() else DARKEST_LEAVES, ways.is_empty() and _bones.is_empty())
		if ways.is_empty():
			var simpler := ImporterMesh.new()
			simpler.add_surface(Mesh.PRIMITIVE_TRIANGLES, arrays)
			simpler.generate_lods(20.0, 60.0, [])
			arrays = simpler.get_surface_arrays(0)
			for i in simpler.get_surface_lod_count(0):
				ways[simpler.get_surface_lod_size(0, i)] = simpler.get_surface_lod_indices(0, i)
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], ways)
		mesh.surface_set_name(mesh.get_surface_count() - 1, name)
		mesh.surface_set_material(mesh.get_surface_count() - 1, _material(about, job.get("leaves", "")))
	return mesh


static func _empty() -> Array:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array()
	arrays[Mesh.ARRAY_NORMAL] = PackedVector3Array()
	arrays[Mesh.ARRAY_COLOR] = PackedColorArray()
	arrays[Mesh.ARRAY_INDEX] = PackedInt32Array()
	return arrays


## Things. An edge between two flat sides stays an edge; what bends a little becomes round.
func _firm(pieces: Array) -> Array:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	var ends := PackedInt32Array() # Where the points of each piece end.
	for piece: _Piece in pieces:
		ends.append(points.size())
		if not piece.outs.is_empty():
			var first := points.size()
			points.append_array(piece.points)
			normals.append_array(piece.outs)
			colors.append_array(piece.colors)
			for i in piece.corners:
				indices.append(first + i)
			continue
		var faces := PackedVector3Array() # The length is the size, so that large sides count for more.
		var touching: Array[PackedInt32Array] = []
		touching.resize(piece.points.size())
		for i in range(0, piece.corners.size(), 3):
			var a := piece.points[piece.corners[i]]
			faces.append((a - piece.points[piece.corners[i + 2]]).cross(a - piece.points[piece.corners[i + 1]]))
			for k in 3:
				touching[piece.corners[i + k]].append(faces.size() - 1)
		var least := cos(deg_to_rad(piece.soft))
		var known := {}
		for i in piece.corners.size():
			var point := piece.corners[i]
			var own := faces[i / 3].normalized()
			if own.is_zero_approx():
				continue
			var normal := Vector3.ZERO
			for face in touching[point]:
				if piece.soft > 0.0 and own.dot(faces[face].normalized()) >= least:
					normal += faces[face]
			normal = own if normal.is_zero_approx() else normal.normalized()
			var key := [point, Vector3i((normal * 200.0).round())]
			if key not in known:
				known[key] = points.size()
				points.append(piece.points[point])
				normals.append(normal)
				colors.append(piece.colors[point])
			indices.append(known[key])
		indices.resize(indices.size() - indices.size() % 3)
	ends.append(points.size())
	var arrays := _empty()
	if not _bones.is_empty():
		var numbers := PackedInt32Array()
		var weights := PackedFloat32Array()
		for i in pieces.size():
			_hang(pieces[i], points.slice(ends[i], ends[i + 1]), numbers, weights)
		arrays[Mesh.ARRAY_BONES] = numbers
		arrays[Mesh.ARRAY_WEIGHTS] = weights
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


## Which bones each point follows, four at most, and how much.
func _hang(piece: _Piece, points: PackedVector3Array, numbers: PackedInt32Array, weights: PackedFloat32Array) -> void:
	var names := _bones.keys()
	var chain := piece.bones.map(func(name: String) -> int: return names.find(name))
	var places := piece.bones.map(func(name: String) -> Vector3: return _vector(_bones[name].at))
	for point in points:
		var shares: Array[float] = [1.0, 0.0, 0.0, 0.0]
		for i in range(1, chain.size()):
			var ahead: Vector3 = (places[i] - places[i - 1]).normalized()
			if i + 1 < chain.size():
				ahead = (ahead + (places[i + 1] - places[i]).normalized()).normalized()
			var share := smoothstep(-piece.blend, piece.blend, (point - places[i]).dot(ahead))
			shares[i] = shares[i - 1] * share
			shares[i - 1] *= 1.0 - share
		for i in 4:
			numbers.append(chain[i] if i < chain.size() else 0)
			weights.append(shares[i])


## Leaves can't be made simpler by leaving out points: nothing would be left. So they become fewer and larger, and then lumps.
func _leafy(pieces: Array, ways: Dictionary) -> Array:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var levels: Array[PackedInt32Array] = [PackedInt32Array(), PackedInt32Array(), PackedInt32Array()]
	var size := 0.0
	for piece: _Piece in pieces:
		size = maxf(size, _box_of(piece.points).get_longest_axis_size())
		for level in 3:
			var one: _Piece = piece if level == 0 or piece.levels.is_empty() else piece.levels[level - 1]
			var first := points.size()
			points.append_array(one.points)
			normals.append_array(one.outs)
			colors.append_array(one.colors)
			for i in one.corners:
				levels[level].append(first + i)
	ways[size * 0.022] = levels[1]
	ways[size * 0.06] = levels[2]
	var arrays := _empty()
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = levels[0]
	return arrays


## Corners and undersides get less light. It is found with rays, and stays in the colors, so it costs nothing in the game.
## What is inside of another part is left out of the mesh.
func _shadows(arrays: Array, shape: TriangleMesh, far: float, darkest: float, leave_out: bool) -> void:
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
	var colors: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
	var corners: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
	var numbers: PackedInt32Array = arrays[Mesh.ARRAY_BONES] if arrays[Mesh.ARRAY_BONES] else PackedInt32Array()
	var weights: PackedFloat32Array = arrays[Mesh.ARRAY_WEIGHTS] if arrays[Mesh.ARRAY_WEIGHTS] else PackedFloat32Array()
	var rays := _directions(RAYS)
	var lights := PackedFloat32Array()
	var chunks := []
	chunks.resize(ceili(points.size() / 200.0))
	var work := func(chunk: int) -> void:
		var own := PackedFloat32Array()
		for i in range(chunk * 200, mini((chunk + 1) * 200, points.size())):
			var bone := -1
			for k in range(i * 4, mini(i * 4 + 4, weights.size())):
				if bone < 0 or weights[k] > weights[bone]:
					bone = k
			own.append(_light(points[i], normals[i], rays, shape, far, [] if bone < 0 else _next_to[numbers[bone]]))
		chunks[chunk] = own
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(work, chunks.size()))
	for own: PackedFloat32Array in chunks:
		lights.append_array(own)
	if _firm_faces > 0:
		var seen := PackedInt32Array()
		var from_others := PackedVector2Array() # Points inside of something would make dark spots around it.
		from_others.resize(points.size())
		for i in range(0, corners.size(), 3):
			var out := normals[corners[i]] + normals[corners[i + 1]] + normals[corners[i + 2]]
			var hidden := 0
			for k in 3:
				hidden += int(lights[corners[i + k]] < 0.0)
			if hidden == 3 and leave_out:
				var is_seen := false
				for part: Vector3 in [Vector3.ONE / 3.0, Vector3(0.5, 0.5, 0), Vector3(0, 0.5, 0.5), Vector3(0.5, 0, 0.5), Vector3(0.7, 0.15, 0.15), Vector3(0.15, 0.7, 0.15), Vector3(0.15, 0.15, 0.7)]:
					is_seen = is_seen or _light(points[corners[i]] * part.x + points[corners[i + 1]] * part.y + points[corners[i + 2]] * part.z, out.normalized(), rays, shape, far) >= 0.0
				if not is_seen:
					continue
			seen.append_array([corners[i], corners[i + 1], corners[i + 2]])
			if hidden:
				for k in 3:
					for j in 3:
						if lights[corners[i + k]] < 0.0 and lights[corners[i + j]] >= 0.0:
							from_others[corners[i + k]] += Vector2(lights[corners[i + j]], 1.0)
		corners = seen
		for i in points.size():
			if from_others[i].y > 0.0:
				lights[i] = from_others[i].x / from_others[i].y
	for i in points.size():
		var light := lerpf(darkest, 1.0, maxf(lights[i], 0.0))
		colors[i] = Color(colors[i].r * light, colors[i].g * light, colors[i].b * light, colors[i].a)
	arrays[Mesh.ARRAY_COLOR] = colors
	arrays[Mesh.ARRAY_INDEX] = corners


## How much light comes to a point, from 0 to 1. Below 0: it is inside of something. With bones only what those carry takes light
## away: a hand next to a leg goes somewhere else.
func _light(point: Vector3, normal: Vector3, rays: PackedVector3Array, shape: TriangleMesh, far: float, bones := []) -> float:
	var from := point + normal * minf(far * 0.02, 0.004)
	var hidden := 0.0
	var most := 0.0
	var inside := 0
	var count := 0
	for ray in rays:
		var facing := ray.dot(normal)
		if facing < 0.0:
			ray -= 2.0 * facing * normal
			facing = -facing
		if facing < 0.1:
			continue
		most += facing
		count += 1
		var share := 1.0
		var hit := shape.intersect_segment(from, from + ray * far)
		if not hit.is_empty() and (bones.is_empty() or bones.any(func(bone: String) -> bool: return bone in _face_bones[hit.face_index])):
			share = from.distance_to(hit.position) / far
			if int(hit.face_index) < _firm_faces and _outs[hit.face_index].dot(ray) > 0.0:
				inside += 1
		if not _moves and ray.y < 0.0 and from.y >= 0.0: # The ground.
			share = minf(share, from.y / -ray.y / far)
		if share < 1.0:
			hidden += facing * (1.0 - share * share)
	return -1.0 if inside > count * 0.6 else 1.0 - hidden / maxf(most, 0.001)


func _material(about: Dictionary, leaves: String) -> Material:
	if about.get("sways", false) and leaves:
		var shader := Shader.new()
		shader.code = FileAccess.get_file_as_string(leaves)
		shader.take_over_path("res://addons/bouldercat/leaves.gdshader") # So that only the path is saved.
		var moving := ShaderMaterial.new()
		moving.shader = shader
		return moving
	var material := StandardMaterial3D.new()
	material.vertex_color_use_as_albedo = true
	material.vertex_color_is_srgb = true
	material.roughness = float(about.get("rough", 0.85))
	material.metallic = float(about.get("metal", 0.0))
	if about.get("sways", false):
		material.cull_mode = BaseMaterial3D.CULL_DISABLED
	if "glow" in about:
		material.emission_enabled = true
		material.emission = Color(about.glow)
		material.emission_energy_multiplier = 3.0
	if float(about.get("clear", 0.0)) > 0.0:
		material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		material.albedo_color.a = 1.0 - float(about.clear)
	return material


# ----------------------------------------------------------------------------------------------------------------------
# What moves by itself


## A scene with the skeleton, the mesh and an AnimationPlayer. Returns how long the clips are, and how fast they go.
func _living(job: Dictionary, mesh: ArrayMesh) -> Dictionary:
	var top := Node3D.new()
	top.name = job.title
	var skeleton := Skeleton3D.new()
	skeleton.name = "Skeleton"
	var names := _bones.keys()
	for name: String in names:
		var bone := skeleton.add_bone(name)
		var above := ""
		if _bones[name].get("parent"):
			above = _bones[name].parent
			skeleton.set_bone_parent(bone, names.find(above))
		var place := _vector(_bones[name].at) - (_vector(_bones[above].at) if above else Vector3.ZERO)
		skeleton.set_bone_rest(bone, Transform3D(Basis.IDENTITY, place))
		skeleton.set_bone_pose_position(bone, place)
	top.add_child(skeleton)
	var body := MeshInstance3D.new()
	body.name = "Mesh"
	body.mesh = mesh
	skeleton.add_child(body)
	body.skeleton = NodePath("..")
	var library := AnimationLibrary.new()
	var answer := {}
	var speeds := {}
	for name: String in job.recipe.get("clips", {}):
		var about: Dictionary = job.recipe.clips[name]
		var clip := _clip(about, skeleton)
		library.add_animation(name, clip[0])
		answer[name] = {"seconds": snappedf(clip[0].length, 0.01)}
		if clip[1] > 0.02 and about.get("loop", true):
			answer[name]["speed"] = snappedf(clip[1], 0.01)
			speeds[name] = snappedf(clip[1], 0.01)
	if not answer.is_empty():
		ResourceSaver.save(library, job.library)
		library.take_over_path(job.library_path)
		var player := AnimationPlayer.new()
		player.name = "Clips"
		player.add_animation_library("", library)
		player.playback_default_blend_time = 0.15
		if library.has_animation("idle"):
			player.autoplay = "idle"
		top.add_child(player)
		if not speeds.is_empty():
			top.set_meta("speeds", speeds) # Meters per second at which the feet stay in their place.
	if job.script:
		var script := GDScript.new()
		script.source_code = "extends Node3D"
		script.reload()
		script.take_over_path(job.script)
		top.set_script(script)
	for node: Node in [skeleton, body] + top.find_children("*", "AnimationPlayer", false, false):
		node.owner = top
	var packed := PackedScene.new()
	packed.pack(top)
	ResourceSaver.save(packed, job.scene)
	top.free()
	return answer


## Keys as [x, y, z] in degrees, or one number for around x, spread evenly over the clip.
func _clip(about: Dictionary, skeleton: Skeleton3D) -> Array:
	var clip := Animation.new()
	var loop: bool = about.get("loop", true)
	clip.length = about.seconds
	clip.loop_mode = Animation.LOOP_LINEAR if loop else Animation.LOOP_NONE
	for bone: String in about.get("turn", {}):
		var track := clip.add_track(Animation.TYPE_ROTATION_3D)
		clip.track_set_path(track, "Skeleton:" + bone)
		clip.track_set_interpolation_type(track, Animation.INTERPOLATION_CUBIC)
		var keys: Array = about.turn[bone]
		for i in keys.size() + int(loop):
			var key: Variant = keys[i % keys.size()]
			var degrees := _vector(key) if key is Array else Vector3(key, 0, 0)
			clip.rotation_track_insert_key(track, clip.length * i / maxi(keys.size() - int(not loop), 1), Quaternion.from_euler(degrees * PI / 180.0))
	for bone: String in about.get("scale", {}):
		var track := clip.add_track(Animation.TYPE_SCALE_3D)
		clip.track_set_path(track, "Skeleton:" + bone)
		clip.track_set_interpolation_type(track, Animation.INTERPOLATION_CUBIC)
		var keys: Array = about.scale[bone]
		for i in keys.size() + int(loop):
			clip.scale_track_insert_key(track, clip.length * i / maxi(keys.size() - int(not loop), 1), _vector(keys[i % keys.size()]))
	var soles := []
	for bone: String in _bones:
		for sole: Array in _bones[bone].get("soles", []):
			soles.append([skeleton.find_bone(bone), _vector(sole) - _vector(_bones[bone].at)])
	var moves: Dictionary = about.get("move", {})
	var first: String = _bones.keys()[0]
	var speed := 0.0
	for bone: String in moves:
		if bone != first or not about.get("ground", false):
			_moving(clip, skeleton, bone, moves[bone], loop, PackedFloat32Array())
	if about.get("ground", false) and not soles.is_empty():
		# The body goes up and down as the feet push it, so that they stand on the ground and not in it.
		var count := maxi(int(clip.length * 24.0), 24)
		var heights := PackedFloat32Array()
		var before := []
		var pace: Array[float] = []
		var gone := 0.0
		var back := 0.0
		for i in count + 1:
			var places := _soles(clip, skeleton, soles, clip.length * i / count)
			var lowest := 0
			for k in places.size():
				if places[k].y < places[lowest].y:
					lowest = k
			heights.append(-places[lowest].y)
			if i > 0:
				var step: float = before[lowest].z - places[lowest].z
				gone += step
				back += maxf(step, 0.0)
				if step > 0.0:
					pace.append(step * count / clip.length)
			before = places
		if gone > back * 0.5: # It goes somewhere, and doesn't just sway.
			pace.sort()
			speed = pace[pace.size() / 2]
		_moving(clip, skeleton, first, moves.get(first, [[0, 0, 0]]), loop, heights)
	return [clip, about.get("speed", speed)]


func _moving(clip: Animation, skeleton: Skeleton3D, bone: String, keys: Array, loop: bool, heights: PackedFloat32Array) -> void:
	var track := clip.add_track(Animation.TYPE_POSITION_3D)
	clip.track_set_path(track, "Skeleton:" + bone)
	clip.track_set_interpolation_type(track, Animation.INTERPOLATION_CUBIC)
	var rest := skeleton.get_bone_rest(skeleton.find_bone(bone)).origin
	var spans := maxi(keys.size() - int(not loop), 1)
	var count := heights.size() - 1 if not heights.is_empty() else spans
	for i in count + 1:
		var place := float(i) / count * spans
		var now := _vector(keys[int(place) % keys.size()])
		var next := _vector(keys[(int(place) + 1) % keys.size()] if loop else keys[mini(int(place) + 1, keys.size() - 1)])
		var offset := now.lerp(next, smoothstep(0.0, 1.0, place - int(place)))
		clip.position_track_insert_key(track, clip.length * i / count, rest + offset + Vector3(0, heights[i] if not heights.is_empty() else 0.0, 0))


func _soles(clip: Animation, skeleton: Skeleton3D, soles: Array, time: float) -> Array:
	var poses: Array[Transform3D] = []
	for bone in skeleton.get_bone_count():
		var pose := skeleton.get_bone_rest(bone)
		var track := clip.find_track("Skeleton:" + skeleton.get_bone_name(bone), Animation.TYPE_ROTATION_3D)
		if track >= 0:
			pose.basis = Basis(clip.rotation_track_interpolate(track, time))
		var above := skeleton.get_bone_parent(bone)
		poses.append(poses[above] * pose if above >= 0 else pose)
	return soles.map(func(sole: Array) -> Vector3: return poses[sole[0]] * sole[1])
