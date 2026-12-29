class_name BcFlow
extends Node3D
## Water that flows: it runs down hills, fills hollows, and comes through when a dam breaks. The amount of water is kept. It is
## a map of columns, so no splashes and no water below other water. What Unreal does with Niagara Fluids and shallow water.
## See docs/open-worlds.md.
##
## Keep it at the origin, without rotation or scale.

const ROWS := 16 # In one band. Every band is a task.
const GRAVITY := 9.8
const FILM := 0.002 # Meters of water that stay behind on wet ground.
const DRY := 0.15 # So far under the ground the surface goes where there is no water.
const FASTEST := 12.0

## Where it can flow, in x and z.
@export var area := Rect2(-32, -32, 64, 64)
## The width of a column of water. Half as wide is four times the work.
@export_range(0.1, 10.0) var square := 1.0
@export var terrain: BcTerrain
## Whether water leaves the game at the sides of the area. Otherwise there is a wall.
@export var open_sides := true
## x, y and z is a place, and w how many cubic meters come out each second. Below 0 it goes away there.
@export var springs: Array[Vector4] = []
## Meters of water that fall each second, everywhere. Heavy rain is about 0.00001.
@export var rain := 0.0
## Meters that go into the ground or the air each second.
@export var drying := 0.0
## How much the ground slows it down. 0: not at all.
@export_range(0.0, 1.0) var friction := 0.1
## Empty: flow.gdshader. Its colors and foam are parameters of this material.
@export var material: ShaderMaterial

## The shape of the ground, in place of that of the terrain: func(x: float, z: float) -> float. Set it in _ready() of the
## scene, and call ground_changed() when it gives something else.
var ground := Callable()

var _size := Vector2i.ZERO
var _bands: Array[Band] = []
var _tick := 1.0 / 60.0
var _is_pushing := false # What the tasks do now: first the push from column to column, then the new heights.
var _task := -1
var _awake: Array[Band] = []
var _pours: Array[Vector4] = []
var _load := PackedFloat32Array()
var _changed: Array[Rect2] = []
var _surface: MeshInstance3D
var _texture: ImageTexture
var _time := 0.0


## Some rows of columns. Its arrays are written by one thread at a time.
class Band:
	extends RefCounted
	var first := 0
	var rows := 0
	var before: Band
	var after: Band
	var floors := PackedFloat32Array()
	var depths := PackedFloat32Array()
	# What goes out of each column to each side, in cubic meters per second.
	var left := PackedFloat32Array()
	var right := PackedFloat32Array()
	var back := PackedFloat32Array()
	var front := PackedFloat32Array()
	var shown := PackedFloat32Array() # For each column: height, depth, and the speed in x and z. Of the last step that is done.
	var next := PackedFloat32Array()
	var quiet := 0 # Steps in which nothing changed.
	var is_dry := true


func _init() -> void:
	process_physics_priority = -96 # Before what floats on it, after the ground.


func _ready() -> void:
	_tick = 1.0 / Engine.physics_ticks_per_second
	if terrain:
		terrain.caves_changed.connect(func(place: Vector3, radius: float) -> void: ground_changed(place, radius + 2.0))


## The height of the water at x and z, in the world. -INF where there is none.
func height_at(x: float, z: float) -> float:
	var here := _read(x, z)
	return here.x if here.y > FILM else -INF


## How fast it flows there, in m/s.
func flow_at(x: float, z: float) -> Vector3:
	var here := _read(x, z)
	return Vector3(here.z, 0.0, here.w) if here.y > FILM else Vector3.ZERO


## How deep a place is under water. Below 0: above it.
func depth_of(place: Vector3) -> float:
	return height_at(place.x, place.z) - place.y


## Puts cubic meters of water at a place, or takes them away when it is below 0.
func pour(place: Vector3, amount: float) -> void:
	_pours.append(Vector4(place.x, place.y, place.z, amount))


## All water together, in cubic meters.
func volume() -> float:
	_begin()
	var sum := 0.0
	for band in _bands:
		for i in range(1, band.shown.size(), 4):
			sum += band.shown[i]
	return sum * square * square


## Tells that the ground is different within a radius. For BcCaves this goes by itself.
func ground_changed(place: Vector3, radius: float) -> void:
	_changed.append(Rect2(place.x - radius, place.z - radius, radius * 2.0, radius * 2.0))


## How deep the water is in each column, for a saved game. put_depths() sets it again.
func get_depths() -> PackedFloat32Array:
	_begin()
	var all := PackedFloat32Array()
	for band in _bands:
		for i in range(1, band.shown.size(), 4):
			all.append(band.shown[i])
	return all


func put_depths(depths: PackedFloat32Array) -> void:
	_load = depths


## For BcSave.
func save_state() -> Dictionary:
	return {"depths": get_depths() if _load.is_empty() else _load}


func load_state(state: Dictionary) -> void:
	put_depths(state.get("depths", PackedFloat32Array()))


func _read(x: float, z: float) -> Vector4:
	_begin()
	var column := clampi(floori((x - area.position.x) / square), 0, _size.x - 1)
	var row := floori((z - area.position.y) / square)
	if not area.has_point(Vector2(x, z)) or row >= _size.y:
		return Vector4(-INF, 0, 0, 0)
	@warning_ignore("integer_division")
	var band := _bands[row / ROWS]
	var i := ((row - band.first) * _size.x + column) * 4
	return Vector4(band.shown[i], band.shown[i + 1], band.shown[i + 2], band.shown[i + 3])


func _begin() -> void:
	if not _bands.is_empty():
		return
	_size = Vector2i(maxi(2, roundi(area.size.x / square)), maxi(2, roundi(area.size.y / square)))
	area.size = Vector2(_size) * square
	for first in range(0, _size.y, ROWS):
		var band := Band.new()
		band.first = first
		band.rows = mini(ROWS, _size.y - first)
		for numbers: PackedFloat32Array in [band.floors, band.depths, band.left, band.right, band.back, band.front]:
			numbers.resize(band.rows * _size.x)
		if not _bands.is_empty():
			band.before = _bands[-1]
			_bands[-1].after = band
		_bands.append(band)
		_look_at_ground(band, area)
		if _load.size() == _size.x * _size.y:
			band.depths = _load.slice(band.first * _size.x, (band.first + band.rows) * _size.x)
		_publish(band)
		band.shown = band.next
	_load = PackedFloat32Array()


func _look_at_ground(band: Band, where: Rect2) -> void:
	for row in band.rows:
		var z := area.position.y + (band.first + row + 0.5) * square
		if z < where.position.y or z > where.end.y:
			continue
		for column in _size.x:
			var x := area.position.x + (column + 0.5) * square
			if x >= where.position.x and x <= where.end.x:
				band.floors[row * _size.x + column] = ground.call(x, z) if ground.is_valid() else terrain.surface_at(x, z) if terrain else 0.0
	band.quiet = 0


func _physics_process(_delta: float) -> void:
	_begin()
	_wait()
	if _is_pushing:
		# The push is known, so now the heights.
		_is_pushing = false
		_start(_fill)
		return
	for band in _bands:
		if not band.next.is_empty():
			band.shown = band.next
			band.next = PackedFloat32Array()
	_show()
	_time += _tick * 2.0
	# Nothing runs now, so this is the moment to change something.
	for where in _changed:
		for band in _bands:
			_look_at_ground(band, where)
	_changed.clear()
	if _load.size() == _size.x * _size.y:
		for band in _bands:
			band.depths = _load.slice(band.first * _size.x, (band.first + band.rows) * _size.x)
			band.quiet = 0
	_load = PackedFloat32Array() # Not clear(): it is the list of whoever gave it.
	for one in _pours:
		_pour(one, one.w)
	_pours.clear()
	for spring in springs:
		_pour(spring, spring.w * _tick * 2.0)
	if rain != drying:
		for band in _bands:
			band.quiet = 0
	_awake.clear()
	for band in _bands:
		# A band sleeps when nothing changes in it and beside it. It keeps its push, so a steady stream goes on.
		if band.quiet < 30 or band.before and band.before.quiet < 30 or band.after and band.after.quiet < 30:
			_awake.append(band)
	_is_pushing = true
	_start(_push)


func _start(what: Callable) -> void:
	if not _awake.is_empty():
		_task = WorkerThreadPool.add_group_task(func(i: int) -> void: what.call(_awake[i]), _awake.size(), -1, true, "BcFlow")


func _wait() -> void:
	if _task >= 0:
		WorkerThreadPool.wait_for_group_task_completion(_task)
		_task = -1


func _exit_tree() -> void:
	_wait()


## Over about a square meter, or over one column when those are larger.
func _pour(place: Vector4, amount: float) -> void:
	var middle := (Vector2(place.x, place.z) - area.position) / square
	var reach := maxf(0.6 / square, 0.5)
	var from := Vector2i((middle - Vector2(reach, reach)).round()).clamp(Vector2i.ZERO, _size - Vector2i.ONE)
	var to := Vector2i((middle + Vector2(reach, reach)).round()).clamp(from + Vector2i.ONE, _size)
	var each := amount / ((to.x - from.x) * (to.y - from.y) * square * square)
	for row in range(from.y, to.y):
		@warning_ignore("integer_division")
		var band := _bands[row / ROWS]
		band.quiet = 0
		for column in range(from.x, to.x):
			var i := (row - band.first) * _size.x + column
			band.depths[i] = maxf(band.depths[i] + each, 0.0)


func _show() -> void:
	if not _surface:
		if not material:
			material = ShaderMaterial.new()
			material.shader = preload("res://addons/bouldercat/flow.gdshader")
		_surface = MeshInstance3D.new()
		_surface.mesh = _sheet()
		_surface.material_override = material
		_surface.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_surface.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
		_surface.custom_aabb = AABB(Vector3(area.position.x, -5000, area.position.y), Vector3(area.size.x, 10000, area.size.y))
		add_child(_surface)
	elif _awake.is_empty():
		material.set_shader_parameter(&"bc_time", _time)
		return
	var all := PackedFloat32Array()
	for band in _bands:
		all.append_array(band.shown)
	var picture := Image.create_from_data(_size.x, _size.y, false, Image.FORMAT_RGBAF, all.to_byte_array())
	if _texture:
		_texture.update(picture)
	else:
		_texture = ImageTexture.create_from_image(picture)
		material.set_shader_parameter(&"bc_state", _texture)
		material.set_shader_parameter(&"bc_square", square)
	material.set_shader_parameter(&"bc_time", _time)


## One point in the middle of each column.
func _sheet() -> ArrayMesh:
	var points := PackedVector3Array()
	var indices := PackedInt32Array()
	for row in _size.y:
		for column in _size.x:
			points.append(Vector3(area.position.x + (column + 0.5) * square, 0.0, area.position.y + (row + 0.5) * square))
			if row > 0 and column > 0:
				var i := row * _size.x + column
				indices.append_array([i - _size.x - 1, i - _size.x, i, i - _size.x - 1, i, i - 1])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = points
	arrays[Mesh.ARRAY_INDEX] = indices
	var made := ArrayMesh.new()
	made.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return made


# On other threads. Columns are joined by pipes: the difference in height speeds up what goes through them ("virtual pipes").

## Reads the heights of this band and those beside it, and writes only what goes out of this one.
func _push(band: Band) -> void:
	var wide := _size.x
	var depths := band.depths
	var floors := band.floors
	var before := band.before
	var after := band.after
	band.is_dry = _is_empty(depths) and rain <= 0.0
	var dt := _tick * 2.0
	var speed_up := dt * GRAVITY * square
	var last := band.rows - 1
	var most := square * square / dt
	for row in band.rows:
		for column in wide:
			var i := row * wide + column
			var depth := depths[i]
			if depth <= FILM:
				band.left[i] = 0.0
				band.right[i] = 0.0
				band.back[i] = 0.0
				band.front[i] = 0.0
				continue
			var under := floors[i]
			var level := under + depth
			var outside := under if open_sides else INF # Past the sides it is as low as the ground here.
			var to_left := floors[i - 1] + depths[i - 1] if column > 0 else outside
			var to_right := floors[i + 1] + depths[i + 1] if column < wide - 1 else outside
			var to_back := outside
			if row > 0:
				to_back = floors[i - wide] + depths[i - wide]
			elif before:
				var k := (before.rows - 1) * wide + column
				to_back = before.floors[k] + before.depths[k]
			var to_front := outside
			if row < last:
				to_front = floors[i + wide] + depths[i + wide]
			elif after:
				to_front = after.floors[column] + after.depths[column]
			# Shallow water is slowed more by the ground.
			var keep := 1.0 / (1.0 + friction * dt * (1.5 + 1.0 / (depth + 0.02)))
			var a := maxf(0.0, (band.left[i] + speed_up * (level - to_left)) * keep)
			var b := maxf(0.0, (band.right[i] + speed_up * (level - to_right)) * keep)
			var c := maxf(0.0, (band.back[i] + speed_up * (level - to_back)) * keep)
			var d := maxf(0.0, (band.front[i] + speed_up * (level - to_front)) * keep)
			# No more than there is.
			var sum := a + b + c + d
			var there_is := (depth - FILM) * most
			if sum > there_is:
				var part := there_is / sum
				a *= part
				b *= part
				c *= part
				d *= part
			band.left[i] = a
			band.right[i] = b
			band.back[i] = c
			band.front[i] = d


static func _is_empty(depths: PackedFloat32Array) -> bool:
	for depth in depths:
		if depth > FILM:
			return false
	return true


## Reads what goes out of this band and those beside it, and writes only the heights of this one.
func _fill(band: Band) -> void:
	var wide := _size.x
	var before := band.before
	var after := band.after
	if band.is_dry and (not before or before.is_dry) and (not after or after.is_dry):
		band.quiet += 1
		_publish(band)
		return
	var last := band.rows - 1
	var dt := _tick * 2.0
	var to_height := dt / (square * square)
	var falls := (rain - drying) * dt
	var largest := 0.0
	var made := PackedFloat32Array()
	made.resize(band.rows * wide * 4)
	for row in band.rows:
		for column in wide:
			var i := row * wide + column
			var from_left := band.right[i - 1] if column > 0 else 0.0
			var from_right := band.left[i + 1] if column < wide - 1 else 0.0
			var from_back := 0.0
			if row > 0:
				from_back = band.front[i - wide]
			elif before:
				from_back = before.front[(before.rows - 1) * wide + column]
			var from_front := 0.0
			if row < last:
				from_front = band.back[i + wide]
			elif after:
				from_front = after.back[column]
			var a := band.left[i]
			var b := band.right[i]
			var c := band.back[i]
			var d := band.front[i]
			var depth := band.depths[i]
			var change := (from_left + from_right + from_back + from_front - a - b - c - d) * to_height
			var now := maxf(depth + change + falls, 0.0)
			largest = maxf(largest, absf(change))
			band.depths[i] = now
			var k := i * 4
			if now > FILM:
				var through := 0.5 / (square * maxf((depth + now) * 0.5, 0.02))
				made[k] = band.floors[i] + now
				made[k + 1] = now
				made[k + 2] = clampf((from_left - a + b - from_right) * through, -FASTEST, FASTEST)
				made[k + 3] = clampf((from_back - c + d - from_front) * through, -FASTEST, FASTEST)
			else:
				made[k] = band.floors[i] - DRY
				made[k + 1] = now
	band.next = made
	band.quiet = band.quiet + 1 if largest < 1e-6 else 0


## The picture of a band in which nothing flows.
func _publish(band: Band) -> void:
	var made := PackedFloat32Array()
	made.resize(band.depths.size() * 4)
	for i in band.depths.size():
		var depth := band.depths[i]
		made[i * 4] = band.floors[i] + (depth if depth > FILM else -DRY)
		made[i * 4 + 1] = depth
	band.next = made
