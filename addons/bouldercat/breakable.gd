class_name BcBreakable
extends StaticBody3D
## A solid thing that breaks into pieces where it is hit. Pieces that lose their connection to the ground fall too, so a
## tower comes down when its foot is gone. What Unreal calls Chaos Destruction. See docs/gameplay.md.
##
## Works best with a convex mesh, such as a box or a cylinder. Another shape gets a rough shape around it, seen only once it
## is broken.

## Some pieces came loose. They are RigidBody3D nodes next to this one.
signal broken(pieces: Array[RigidBody3D])

@export var mesh: Mesh
## For the outside. Empty: the material of the mesh. Pieces have no texture coordinates, so with a texture use triplanar.
@export var material: Material
## For where it broke. Empty: the same as the outside.
@export var inside_material: Material
@export_range(2, 200) var pieces := 24
@export var break_seed := 1
## Stands on the ground: pieces at the bottom stay until they are hit themselves. Off: everything falls at the first hit.
@export var standing := true
## Kilograms for each cubic meter. Wood is about 600, stone 2500.
@export var density := 2000.0
## Loose pieces disappear after this many seconds. 0: never.
@export var pieces_stay := 20.0

var _parts: Array[Part] = []
var _task := -1
var _whole: MeshInstance3D
var _in_pieces := false


## One piece, still in place or not.
class Part:
	extends RefCounted
	var middle := Vector3.ZERO
	var mesh := ArrayMesh.new()
	var shape := ConvexPolygonShape3D.new()
	var volume := 0.0
	var neighbors: Array[int] = []
	var at_bottom := false
	var loose := false
	var collision: CollisionShape3D
	var drawn: MeshInstance3D


func _ready() -> void:
	if not mesh:
		push_error("BcBreakable '%s' needs a mesh." % name)
		return
	_whole = MeshInstance3D.new()
	_whole.mesh = mesh
	_whole.material_override = material
	add_child(_whole)
	var collision := CollisionShape3D.new()
	collision.name = "Whole"
	collision.shape = mesh.create_convex_shape()
	add_child(collision)
	# The pieces are made now, on another thread, so that breaking takes no time.
	_task = WorkerThreadPool.add_task(_make.bind(mesh.get_faces()), false, "BcBreakable")


## Breaks loose every piece that touches a ball around place, and whatever then hangs in the air. push is the speed in
## m/s of the pieces that were hit, away from place. Gives the number of pieces that came loose.
func hit(place: Vector3, radius: float, push := 2.0) -> int:
	if not mesh:
		return 0
	_wait()
	var near := to_local(place)
	var loose: Array[int] = []
	for i in _parts.size():
		if not _parts[i].loose and _touches(_parts[i], near, radius):
			loose.append(i)
	if loose.is_empty():
		return 0
	if not _in_pieces:
		_go_to_pieces()
	for i in loose:
		_parts[i].loose = true
	var pushed := loose.size()
	for i in _hanging():
		_parts[i].loose = true
		loose.append(i)
	var made: Array[RigidBody3D] = []
	for i in loose:
		made.append(_let_go(_parts[i], place, push if made.size() < pushed else 0.0))
	broken.emit(made)
	if left() == 0:
		queue_free()
	return made.size()


## For BcSave. Pieces that lie around are not kept.
func save_state() -> Dictionary:
	var loose := PackedInt32Array()
	for i in _parts.size() if _in_pieces else 0:
		if _parts[i].loose:
			loose.append(i)
	return {"loose": loose}


func load_state(state: Dictionary) -> void:
	var loose: PackedInt32Array = state.get("loose", PackedInt32Array())
	if loose.is_empty() or not mesh:
		return
	_wait()
	if not _in_pieces:
		_go_to_pieces()
	for i in loose:
		if i >= 0 and i < _parts.size() and not _parts[i].loose:
			_parts[i].loose = true
			_parts[i].drawn.queue_free()
			_parts[i].collision.queue_free()
			_parts[i].collision.disabled = true


## How many pieces are still in place.
func left() -> int:
	_wait()
	return _parts.reduce(func(sum: int, part: Part) -> int: return sum + int(not part.loose), 0)


static func _touches(part: Part, place: Vector3, radius: float) -> bool:
	var box := AABB(part.shape.points[0], Vector3.ZERO)
	for point in part.shape.points:
		box = box.expand(point)
	return (place - part.middle).clamp(box.position, box.end).distance_to(place - part.middle) <= radius


## The pieces without a way to the ground through their neighbors.
func _hanging() -> Array[int]:
	var held: Dictionary[int, bool] = {}
	var todo: Array[int] = []
	for i in _parts.size():
		if standing and _parts[i].at_bottom and not _parts[i].loose:
			todo.append(i)
			held[i] = true
	while not todo.is_empty():
		for other in _parts[todo.pop_back()].neighbors:
			if not held.has(other) and not _parts[other].loose:
				held[other] = true
				todo.append(other)
	var found: Array[int] = []
	for i in _parts.size():
		if not _parts[i].loose and not held.has(i):
			found.append(i)
	return found


func _go_to_pieces() -> void:
	_in_pieces = true
	_whole.queue_free()
	get_node(^"Whole").queue_free()
	(get_node(^"Whole") as CollisionShape3D).disabled = true
	for part in _parts:
		_dress(part)
		part.drawn = MeshInstance3D.new()
		part.drawn.mesh = part.mesh
		part.drawn.position = part.middle
		add_child(part.drawn)
		part.collision = CollisionShape3D.new()
		part.collision.shape = part.shape
		part.collision.position = part.middle
		add_child(part.collision)


func _dress(part: Part) -> void:
	var outside := material if material else mesh.surface_get_material(0) if mesh.get_surface_count() > 0 else null
	for i in part.mesh.get_surface_count():
		part.mesh.surface_set_material(i, inside_material if inside_material and part.mesh.surface_get_name(i) == "inside" else outside)


func _let_go(part: Part, from: Vector3, push: float) -> RigidBody3D:
	part.drawn.queue_free()
	part.collision.disabled = true
	part.collision.queue_free()
	var body := RigidBody3D.new()
	body.mass = maxf(part.volume * density, 0.01)
	var collision := CollisionShape3D.new()
	collision.shape = part.shape
	body.add_child(collision)
	var drawn := MeshInstance3D.new()
	drawn.mesh = part.mesh
	body.add_child(drawn)
	body.transform = transform * Transform3D(Basis.IDENTITY, part.middle)
	add_sibling(body)
	body.linear_velocity = from.direction_to(body.global_position) * push
	if pieces_stay > 0.0:
		get_tree().create_timer(pieces_stay, false, true).timeout.connect(body.queue_free)
	return body


func _wait() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1


func _exit_tree() -> void:
	_wait()


# Making the pieces, on another thread. Every piece is the part of the shape that is nearer to its own point than to those of
# the others (Voronoi). So all pieces are convex, which the physics likes, and they fit together without gaps.

func _make(faces: PackedVector3Array) -> void:
	var around := _planes_of(faces)
	var box := AABB(faces[0], Vector3.ZERO)
	for point in faces:
		box = box.expand(point)
	var random := RandomNumberGenerator.new()
	random.seed = break_seed
	var points: Array[Vector3] = []
	for attempt in pieces * 50:
		if points.size() == pieces:
			break
		var point := box.position + box.size * Vector3(random.randf(), random.randf(), random.randf())
		if around.all(func(plane: Plane) -> bool: return plane.distance_to(point) < 0.0):
			points.append(point)
	var index: Dictionary[int, int] = {} # From a point to its piece: a very thin piece is left out.
	var touching: Array[Array] = []
	for i in points.size():
		var planes := around.duplicate()
		var others: Array[int] = []
		for j in points.size():
			if j != i:
				planes.append(Plane(points[i].direction_to(points[j]), (points[i] + points[j]) * 0.5))
				others.append(j)
		var part := Part.new()
		var touches := _build(part, planes, around.size(), box)
		if part.volume > 0.0:
			part.at_bottom = part.middle.y + _lowest(part.shape.points) < box.position.y + box.size.y * 0.01
			index[i] = _parts.size()
			_parts.append(part)
			touching.append(touches.map(func(k: int) -> int: return others[k]))
	for i in _parts.size():
		for j: int in touching[i]:
			if index.has(j):
				_parts[i].neighbors.append(index[j])


static func _lowest(points: PackedVector3Array) -> float:
	var low := INF
	for point in points:
		low = minf(low, point.y)
	return low


## The flat sides of a convex mesh. For any other mesh: 26 flat sides that lie against it.
static func _planes_of(faces: PackedVector3Array) -> Array[Plane]:
	var found: Array[Plane] = []
	var different: Dictionary[Vector3, bool] = {}
	for point in faces:
		different[point.snappedf(0.0001)] = true
	var convex := true
	for i in range(0, faces.size(), 3):
		if (faces[i + 1] - faces[i]).cross(faces[i + 2] - faces[i]).length_squared() < 1e-12:
			continue
		var side := Plane(faces[i], faces[i + 1], faces[i + 2])
		if found.any(func(other: Plane) -> bool: return other.normal.dot(side.normal) > 0.9999 and absf(other.d - side.d) < 0.001):
			continue
		for point: Vector3 in different:
			if side.distance_to(point) > 0.002:
				convex = false
				break
		found.append(side)
		if not convex or found.size() > 80:
			convex = false
			break
	if convex:
		return found
	found.clear()
	for x in range(-1, 2):
		for y in range(-1, 2):
			for z in range(-1, 2):
				if x == 0 and y == 0 and z == 0:
					continue
				var way := Vector3(x, y, z).normalized()
				var most := -INF
				for point: Vector3 in different:
					most = maxf(most, way.dot(point))
				found.append(Plane(way, most))
	return found


## Fills the mesh, shape and volume of a piece from the planes around it. Gives which planes from first_inside on really
## touch it, counted from there.
static func _build(part: Part, planes: Array[Plane], first_inside: int, box: AABB) -> Array[int]:
	var touches: Array[int] = []
	var sides: Array[PackedVector3Array] = []
	var numbers: Array[int] = []
	var large := box.size.length() * 2.0
	for i in planes.size():
		var plane := planes[i]
		var across := plane.normal.cross(Vector3.UP if absf(plane.normal.y) < 0.9 else Vector3.RIGHT).normalized() * large
		var along := plane.normal.cross(across)
		var middle := plane.project(box.get_center())
		var side := PackedVector3Array([middle - across - along, middle + across - along, middle + across + along, middle - across + along])
		for j in planes.size():
			if j != i and side.size() >= 3:
				side = Geometry3D.clip_polygon(side, planes[j])
		if side.size() < 3 or _area(side) < 1e-6:
			continue
		sides.append(side)
		numbers.append(i)
		if i >= first_inside:
			touches.append(i - first_inside)
	var corners := PackedVector3Array()
	for side in sides:
		corners.append_array(side)
	if sides.size() < 4:
		return touches
	for corner in corners:
		part.middle += corner / corners.size()
	for inside: bool in [false, true]:
		var tool := SurfaceTool.new()
		tool.begin(Mesh.PRIMITIVE_TRIANGLES)
		var count := 0
		for i in sides.size():
			var normal := planes[numbers[i]].normal
			part.volume += absf(_area(sides[i]) * planes[numbers[i]].distance_to(part.middle)) / 3.0 * int(inside)
			if (numbers[i] >= first_inside) != inside:
				continue
			for k in range(1, sides[i].size() - 1):
				var triangle := [sides[i][0], sides[i][k], sides[i][k + 1]]
				if (triangle[1] - triangle[0]).cross(triangle[2] - triangle[0]).dot(normal) > 0.0:
					triangle.reverse() # Godot wants the front clockwise.
				for corner: Vector3 in triangle:
					tool.set_normal(normal)
					tool.add_vertex(corner - part.middle)
				count += 1
		if count > 0:
			tool.commit(part.mesh)
			part.mesh.surface_set_name(part.mesh.get_surface_count() - 1, "inside" if inside else "outside")
	var points := PackedVector3Array()
	for corner in corners:
		var point := corner - part.middle
		if not Array(points).any(func(other: Vector3) -> bool: return other.distance_squared_to(point) < 1e-8):
			points.append(point)
	part.shape.points = points
	return touches


static func _area(side: PackedVector3Array) -> float:
	var sum := Vector3.ZERO
	for k in range(1, side.size() - 1):
		sum += (side[k] - side[0]).cross(side[k + 1] - side[0])
	return sum.length() * 0.5
