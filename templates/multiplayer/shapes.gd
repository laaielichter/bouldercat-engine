class_name Shapes
extends RefCounted
## Makes one mesh of simple shapes with colors, so that a tile or the head of a cat is drawn in one go and needs no file.


## Each part is [mesh, where, color]. Instead of a color it can be a function that gives one for a point.
static func join(parts: Array, look: Material = null) -> ArrayMesh:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var colors := PackedColorArray()
	var indices := PackedInt32Array()
	for part: Array in parts:
		var arrays := (part[0] as Mesh).surface_get_arrays(0)
		var place: Transform3D = part[1]
		var straight := place.basis.inverse().transposed()
		for index: int in arrays[Mesh.ARRAY_INDEX]:
			indices.append(index + points.size())
		for point: Vector3 in arrays[Mesh.ARRAY_VERTEX]:
			points.append(place * point)
			colors.append(part[2].call(place * point) if part[2] is Callable else part[2])
		for normal: Vector3 in arrays[Mesh.ARRAY_NORMAL]:
			normals.append((straight * normal).normalized())
	var all := []
	all.resize(Mesh.ARRAY_MAX)
	all[Mesh.ARRAY_VERTEX] = points
	all[Mesh.ARRAY_NORMAL] = normals
	all[Mesh.ARRAY_COLOR] = colors
	all[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, all)
	mesh.surface_set_material(0, look if look else paint())
	return mesh


static func at(x: float, y: float, z: float, turned := Vector3.ZERO, size := Vector3.ONE) -> Transform3D:
	return Transform3D(Basis.from_euler(turned * PI / 180.0) * Basis.from_scale(size), Vector3(x, y, z))


static func ball(radius: float, sides := 20, rings := 10) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = radius * 2.0
	mesh.radial_segments = sides
	mesh.rings = rings
	return mesh


## A small flat piece that can be seen from both sides.
static func plate(x: float, z: float) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(x, 0.01, z)
	return mesh


static func cone(top: float, bottom: float, height: float, sides := 8) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.top_radius = top
	mesh.bottom_radius = bottom
	mesh.height = height
	mesh.radial_segments = sides
	mesh.rings = 0
	return mesh


static func ring(inner: float, outer: float) -> TorusMesh:
	var mesh := TorusMesh.new()
	mesh.inner_radius = inner
	mesh.outer_radius = outer
	mesh.rings = 32
	mesh.ring_segments = 12
	return mesh


## A column with six sides, from the bottom up. Each level is [height, distance to a corner]. The top is closed.
static func column(levels: Array) -> ArrayMesh:
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	var indices := PackedInt32Array()
	for side in 6:
		var a := corner(side)
		var b := corner(side + 1)
		for i in levels.size() - 1:
			var four := [a * levels[i][1] + Vector3.UP * levels[i][0], b * levels[i][1] + Vector3.UP * levels[i][0], b * levels[i + 1][1] + Vector3.UP * levels[i + 1][0], a * levels[i + 1][1] + Vector3.UP * levels[i + 1][0]]
			var out: Vector3 = (four[3] - four[0]).cross(four[1] - four[0]).normalized()
			if out.dot(a + b) < 0.0:
				out = -out
			_face(points, normals, indices, four, out)
		var top: float = levels[-1][0]
		_face(points, normals, indices, [Vector3.UP * top, a * levels[-1][1] + Vector3.UP * top, b * levels[-1][1] + Vector3.UP * top], Vector3.UP)
	var all := []
	all.resize(Mesh.ARRAY_MAX)
	all[Mesh.ARRAY_VERTEX] = points
	all[Mesh.ARRAY_NORMAL] = normals
	all[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, all)
	return mesh


## Of six sides, with one corner to the back.
static func corner(number: int) -> Vector3:
	return Vector3(sin(number * TAU / 6.0), 0.0, cos(number * TAU / 6.0))


static func _face(points: PackedVector3Array, normals: PackedVector3Array, indices: PackedInt32Array, corners: Array, out: Vector3) -> void:
	var first := points.size()
	for point: Vector3 in corners:
		points.append(point)
		normals.append(out)
	for i in range(1, corners.size() - 1):
		var way: Vector3 = (corners[i] - corners[0]).cross(corners[i + 1] - corners[0])
		# Seen from outside they go clockwise.
		indices.append_array(PackedInt32Array([first, first + i, first + i + 1] if way.dot(out) < 0.0 else [first, first + i + 1, first + i]))


## The material of everything with colors in its points.
static func paint(roughness := 0.9) -> StandardMaterial3D:
	var look := StandardMaterial3D.new()
	look.vertex_color_use_as_albedo = true
	look.vertex_color_is_srgb = true
	look.roughness = roughness
	return look
