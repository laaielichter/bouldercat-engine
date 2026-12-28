class_name Belts
extends RefCounted

signal delivered(item: String, cell: Vector2i)

const DIRECTIONS: Array[Vector2i] = [Vector2i.UP, Vector2i.DOWN, Vector2i.LEFT, Vector2i.RIGHT]

var kinds := {}
var directions := {}
var items := {}
var next_output := {}


func place(cell: Vector2i, kind: String, direction: Vector2i) -> bool:
	if kinds.has(cell) or not kind in ["belt", "splitter", "sink"] or not direction in DIRECTIONS:
		return false
	kinds[cell] = kind
	directions[cell] = direction
	next_output[cell] = 0
	return true


func remove(cell: Vector2i) -> bool:
	directions.erase(cell)
	items.erase(cell)
	next_output.erase(cell)
	return kinds.erase(cell)


func put(cell: Vector2i, item: String) -> bool:
	if kinds.get(cell, "sink") == "sink" or items.has(cell):
		return false
	items[cell] = item
	return true


func item_at(cell: Vector2i) -> String:
	return items.get(cell, "")


# In the order of who goes first: behind, left, right.
func _sides(direction: Vector2i) -> Array[Vector2i]:
	return [-direction, Vector2i(direction.y, -direction.x), Vector2i(-direction.y, direction.x)]


func _takes(to: Vector2i, from: Vector2i) -> bool:
	match kinds.get(to, ""):
		"sink":
			return true
		"belt":
			return from - to != directions[to]
		"splitter":
			return from - to == -directions[to]
	return false


func tick() -> void:
	var wants := {}
	var used := {}
	for cell: Vector2i in items:
		var direction: Vector2i = directions[cell]
		if kinds[cell] == "belt":
			if _takes(cell + direction, cell):
				wants[cell] = cell + direction
			continue
		var sides := _sides(direction)
		var outputs: Array[Vector2i] = [direction, sides[1], sides[2]]
		for i in 3:
			var output: int = (next_output[cell] + i) % 3
			var to := cell + outputs[output]
			if _takes(to, cell) and not items.has(to):
				wants[cell] = to
				used[cell] = output
				break
	# Who may enter each part. From an empty place, or a loop, the moves go back along these.
	var enters := {}
	for from: Vector2i in wants:
		var to: Vector2i = wants[from]
		if kinds[to] == "sink" or enters.has(to):
			continue
		for side in _sides(directions[to]):
			if wants.get(to + side) == to:
				enters[to] = to + side
				break
	var moves := {}
	for from: Vector2i in wants:
		var to: Vector2i = wants[from]
		if kinds[to] == "sink":
			_follow(from, enters, moves)
		elif not items.has(to) and enters[to] == from:
			_follow(from, enters, moves)
	# What is left can only move in a circle.
	var seen := {}
	for start: Vector2i in wants:
		var cell := start
		var path := {}
		while not seen.has(cell) and not moves.has(cell) and wants.has(cell) and enters.get(wants[cell]) == cell:
			seen[cell] = true
			path[cell] = true
			cell = wants[cell]
		if path.has(cell):
			_follow(cell, enters, moves)
	var after := {}
	var arrived := []
	for cell: Vector2i in items:
		if not moves.has(cell):
			after[cell] = items[cell]
			continue
		if used.has(cell):
			next_output[cell] = (used[cell] + 1) % 3
		if kinds[wants[cell]] == "sink":
			arrived.append([items[cell], wants[cell]])
		else:
			after[wants[cell]] = items[cell]
	items = after
	for one: Array in arrived:
		delivered.emit(one[0], one[1])


# This item moves, so the one that enters its place does too, and so on.
func _follow(cell: Vector2i, enters: Dictionary, moves: Dictionary) -> void:
	while not moves.has(cell):
		moves[cell] = true
		if not enters.has(cell):
			return
		cell = enters[cell]
