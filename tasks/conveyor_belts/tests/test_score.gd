extends RefCounted

const UP := Vector2i.UP
const DOWN := Vector2i.DOWN
const LEFT := Vector2i.LEFT
const RIGHT := Vector2i.RIGHT

var arrived := []


func _make(parts := []) -> Variant:
	arrived = []
	var belts: Variant = load("res://belts.gd").new()
	belts.connect("delivered", func(item: String, cell: Vector2i) -> void: arrived.append([item, cell]))
	for part: Array in parts:
		belts.place(part[0], part[1], part[2])
	return belts


func _row(belts: Variant, count: int) -> String:
	var text := ""
	for x in count:
		var item: String = belts.item_at(Vector2i(x, 0))
		text += item if item else "."
	return text


func test_placing(t) -> void:
	var belts: Variant = _make()
	var cell := Vector2i(2, 3)
	t.eq([belts.place(cell, "belt", RIGHT), belts.place(cell, "sink", UP), belts.place(Vector2i.ZERO, "crane", UP), belts.place(Vector2i.ZERO, "belt", Vector2i(1, 1))], [true, false, false, false])
	t.eq([belts.put(cell, "ore"), belts.put(cell, "coal"), belts.put(Vector2i.ZERO, "ore"), belts.item_at(cell), belts.item_at(Vector2i.ZERO)], [true, false, false, "ore", ""])
	belts.place(Vector2i(9, 9), "sink", UP)
	t.eq(belts.put(Vector2i(9, 9), "ore"), false, "nothing lies on a sink")
	t.eq([belts.remove(cell), belts.remove(cell), belts.item_at(cell), belts.place(cell, "belt", LEFT), belts.item_at(cell)], [true, false, "", true, ""])


func test_a_row_moves_as_one(t) -> void:
	for order: Array in [range(5), [4, 3, 2, 1, 0], [2, 0, 4, 1, 3]]:
		var belts: Variant = _make()
		for x: int in order:
			belts.place(Vector2i(x, 0), "belt", RIGHT)
		for x: int in order:
			if x < 3:
				belts.put(Vector2i(x, 0), "abc"[x])
		belts.tick()
		t.eq(_row(belts, 5), ".abc.")
		belts.tick()
		belts.tick()
		t.eq(_row(belts, 5), "..abc", "at the end they wait")
		belts.place(Vector2i(5, 0), "sink", UP)
		belts.tick()
		t.eq([_row(belts, 5), arrived], ["...ab", [["c", Vector2i(5, 0)]]])


func test_a_full_loop_turns(t) -> void:
	var loop := [[Vector2i(0, 0), DOWN], [Vector2i(0, 1), RIGHT], [Vector2i(1, 1), UP], [Vector2i(1, 0), LEFT]]
	for waits: bool in [true, false]:
		var belts: Variant = _make()
		for part: Array in loop:
			belts.place(part[0], "belt", part[1])
		# From the right it has to wait for the loop. From behind it goes first, and then the loop can't turn.
		var side := Vector2i(-1, 0) if waits else Vector2i(0, -1)
		belts.place(side, "belt", RIGHT if waits else DOWN)
		belts.put(side, "x")
		for i in 4:
			belts.put(loop[i][0], "abcd"[i])
		belts.tick()
		t.eq(loop.map(func(part: Array) -> String: return belts.item_at(part[0])), ["d", "a", "b", "c"] if waits else ["a", "b", "c", "d"])
		t.eq(belts.item_at(side), "x")
	var facing: Variant = _make([[Vector2i(0, 0), "belt", RIGHT], [Vector2i(1, 0), "belt", LEFT]])
	facing.put(Vector2i(0, 0), "a")
	facing.put(Vector2i(1, 0), "b")
	facing.tick()
	t.eq(_row(facing, 2), "ab", "belts that face each other")


func test_who_goes_first(t) -> void:
	for direction: Vector2i in [UP, DOWN, LEFT, RIGHT]:
		var left := Vector2i(direction.y, -direction.x)
		var belts: Variant = _make([[-left, "belt", left], [left, "belt", -left], [-direction, "belt", direction], [Vector2i.ZERO, "belt", direction], [direction, "sink", UP]])
		belts.put(-left, "right")
		belts.put(left, "left")
		belts.put(-direction, "behind")
		for i in 5:
			belts.tick()
		t.eq(arrived.map(func(one: Array) -> String: return one[0]), ["behind", "left", "right"], "towards %s" % direction)


func test_splitter(t) -> void:
	var belts: Variant = _make([[Vector2i(0, 0), "belt", RIGHT], [Vector2i(1, 0), "splitter", RIGHT], [Vector2i(2, 0), "sink", UP], [Vector2i(1, -1), "sink", UP], [Vector2i(1, 1), "belt", DOWN]])
	for i in 8:
		belts.put(Vector2i(0, 0), str(i))
		belts.tick()
	# The belt on the right has no end, so after one item it is left out.
	t.eq(arrived.map(func(one: Array) -> Vector2i: return one[1]), [Vector2i(2, 0), Vector2i(1, -1), Vector2i(2, 0), Vector2i(1, -1), Vector2i(2, 0), Vector2i(1, -1)])
	t.eq(belts.item_at(Vector2i(1, 1)), "2")
	belts = _make([[Vector2i(0, 0), "splitter", RIGHT], [Vector2i(0, 1), "belt", UP]])
	belts.put(Vector2i(0, 1), "a")
	belts.tick()
	t.eq(belts.item_at(Vector2i(0, 1)), "a", "a splitter takes nothing from its side")


func test_very_long(t) -> void:
	var belts: Variant = _make()
	var count := 20000
	for x in count:
		belts.place(Vector2i(x, 0), "belt", RIGHT)
		belts.put(Vector2i(x, 0), str(x))
	belts.place(Vector2i(count, 0), "sink", UP)
	belts.tick()
	belts.tick()
	t.eq([arrived.size(), belts.item_at(Vector2i(0, 0)), belts.item_at(Vector2i(1, 0)), belts.item_at(Vector2i(2, 0)), belts.item_at(Vector2i(count - 1, 0))], [2, "", "", "0", str(count - 3)])


# Random factories, next to a slow and simple version of the same rules.
func test_random_factories(t) -> void:
	var random := RandomNumberGenerator.new()
	for number in 150:
		random.seed = number
		var parts := []
		for y in 5:
			for x in 5:
				if random.randf() < 0.9:
					parts.append([Vector2i(x, y), ["belt", "belt", "belt", "belt", "splitter", "splitter", "sink"][random.randi() % 7], [UP, DOWN, LEFT, RIGHT][random.randi() % 4]])
		var simple := Simple.new()
		for part: Array in parts:
			simple.parts[part[0]] = part
		for i in range(parts.size() - 1, 0, -1): # Another order.
			var j := random.randi() % (i + 1)
			var part: Array = parts[i]
			parts[i] = parts[j]
			parts[j] = part
		var belts: Variant = _make(parts)
		var full := random.randf()
		for step in 12:
			for part: Array in parts:
				if part[1] != "sink" and random.randf() < (full if step == 0 else 0.1):
					var item := "%d_%s" % [step, part[0]]
					t.eq(belts.put(part[0], item), simple.put(part[0], item))
			arrived = []
			belts.tick()
			simple.tick()
			arrived.sort()
			simple.arrived.sort()
			var found := {}
			for y in 5:
				for x in 5:
					if belts.item_at(Vector2i(x, y)):
						found[Vector2i(x, y)] = belts.item_at(Vector2i(x, y))
			if found != simple.items or arrived != simple.arrived:
				t.fail("factory %d goes differently in tick %d: %s\nexpected %s and delivered %s\ngot %s and delivered %s" % [number, step + 1, parts, simple.items, simple.arrived, found, arrived])
				return


class Simple:
	var parts := {}
	var items := {}
	var last := {}
	var arrived := []

	func put(cell: Vector2i, item: String) -> bool:
		if items.has(cell):
			return false
		items[cell] = item
		return true

	func left(way: Vector2i) -> Vector2i:
		return Vector2i(way.y, -way.x)

	# 0 is the first to go, -1 may not enter.
	func rank(from: Vector2i, to: Vector2i) -> int:
		if not parts.has(to):
			return -1
		var ahead: Vector2i = parts[to][2]
		match parts[to][1]:
			"sink":
				return 0
			"splitter":
				return 0 if from == to - ahead else -1
		return [to - ahead, to + left(ahead), to - left(ahead)].find(from)

	func tick() -> void:
		arrived = []
		var wants := {}
		var used := {}
		for cell: Vector2i in items:
			var ahead: Vector2i = parts[cell][2]
			if parts[cell][1] == "belt":
				if rank(cell, cell + ahead) >= 0:
					wants[cell] = cell + ahead
				continue
			for i in range(1, 4):
				var output: int = (last.get(cell, 2) + i) % 3
				var to: Vector2i = cell + [ahead, left(ahead), -left(ahead)][output]
				if rank(cell, to) >= 0 and not items.has(to):
					wants[cell] = to
					used[cell] = output
					break
		for one: Vector2i in wants.keys():
			for other: Vector2i in items:
				if one != other and wants.has(one) and wants.get(other) == wants[one] and parts[wants[one]][1] != "sink" and rank(other, wants[one]) < rank(one, wants[one]):
					used.erase(one)
					wants[one] = null
					break
		# Everything moves, except what can't: go on until nothing changes.
		var changed := true
		while changed:
			changed = false
			for cell: Vector2i in wants.keys():
				var to: Variant = wants[cell]
				if to == null or items.has(to) and not wants.has(to):
					wants.erase(cell)
					changed = true
		var after := {}
		for cell: Vector2i in items:
			if not wants.has(cell):
				after[cell] = items[cell]
			elif parts[wants[cell]][1] == "sink":
				arrived.append([items[cell], wants[cell]])
			else:
				after[wants[cell]] = items[cell]
			if wants.has(cell) and used.has(cell):
				last[cell] = used[cell]
		items = after
