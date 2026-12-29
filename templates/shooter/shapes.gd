class_name Shapes
extends RefCounted
## Makes one mesh of simple shapes with colors, so that a tree or a house is drawn in one go and needs no file.


## Each part is [mesh, where, color].
static func join(parts: Array) -> ArrayMesh:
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
			colors.append(part[2])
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
	mesh.surface_set_material(0, paint())
	return mesh


static func at(x: float, y: float, z: float, turned := Vector3.ZERO, size := Vector3.ONE) -> Transform3D:
	return Transform3D(Basis.from_euler(turned * PI / 180.0) * Basis.from_scale(size), Vector3(x, y, z))


static func box(x: float, y: float, z: float) -> BoxMesh:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(x, y, z)
	return mesh


## A box with its edges taken off, as everything real has. The light runs over them, which makes it look solid.
static func plate(x: float, y: float, z: float, edge := 0.03) -> ArrayMesh:
	var half := Vector3(x, y, z) / 2.0
	var points := PackedVector3Array()
	var normals := PackedVector3Array()
	for corner in 8: # Three points at each: one for each side that meets there.
		var way := Vector3(1 if corner & 1 else -1, 1 if corner & 2 else -1, 1 if corner & 4 else -1)
		for side in 3:
			var point := way * (half - Vector3.ONE * edge)
			point[side] = way[side] * half[side]
			points.append(point)
			var normal := Vector3.ZERO
			normal[side] = way[side]
			normals.append(normal)
	var faces := []
	for a in 3:
		var b := (a + 1) % 3
		var c := (a + 2) % 3
		for corner in 8:
			if not corner & (1 << b) and not corner & (1 << c): # A side.
				faces.append([corner * 3 + a, (corner | 1 << b) * 3 + a, (corner | 1 << b | 1 << c) * 3 + a, (corner | 1 << c) * 3 + a])
			if not corner & (1 << c): # An edge between two sides.
				faces.append([corner * 3 + a, corner * 3 + b, (corner | 1 << c) * 3 + b, (corner | 1 << c) * 3 + a])
	for corner in 8:
		faces.append([corner * 3, corner * 3 + 1, corner * 3 + 2])
	var indices := PackedInt32Array()
	for face: Array in faces:
		for i in range(1, face.size() - 1):
			var three := [face[0], face[i], face[i + 1]]
			var way := (points[three[1]] - points[three[0]]).cross(points[three[2]] - points[three[0]])
			if way.dot(points[three[0]] + points[three[1]] + points[three[2]]) > 0.0: # Seen from outside they go clockwise.
				three.reverse()
			indices.append_array(PackedInt32Array(three))
	var all := []
	all.resize(Mesh.ARRAY_MAX)
	all[Mesh.ARRAY_VERTEX] = points
	all[Mesh.ARRAY_NORMAL] = normals
	all[Mesh.ARRAY_INDEX] = indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, all)
	return mesh


static func cone(top: float, bottom: float, height: float, sides := 8) -> CylinderMesh:
	var mesh := CylinderMesh.new()
	mesh.top_radius = top
	mesh.bottom_radius = bottom
	mesh.height = height
	mesh.radial_segments = sides
	mesh.rings = 0
	return mesh


static func ball(radius: float, height: float, sides := 8, rings := 4) -> SphereMesh:
	var mesh := SphereMesh.new()
	mesh.radius = radius
	mesh.height = height
	mesh.radial_segments = sides
	mesh.rings = rings
	return mesh


## The material of everything with colors in its points.
static func paint(roughness := 0.95) -> StandardMaterial3D:
	var look := StandardMaterial3D.new()
	look.vertex_color_use_as_albedo = true
	look.vertex_color_is_srgb = true
	look.roughness = roughness
	return look


## A color that gives light.
static func glow(color: Color, strength := 1.0) -> StandardMaterial3D:
	var look := StandardMaterial3D.new()
	look.albedo_color = color
	look.emission_enabled = true
	look.emission = color
	look.emission_energy_multiplier = strength
	look.roughness = 0.5
	return look
