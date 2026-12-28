extends RefCounted

var times := 0


func _make(slots: int, stack: int) -> Variant:
	var inventory: Variant = load("res://inventory.gd").new(slots, stack)
	inventory.connect("changed", func() -> void: times += 1)
	return inventory


func test_stacks(t) -> void:
	var bag: Variant = _make(3, 5)
	t.eq(bag.add("wood", 7), 0)
	t.eq([bag.slot(0), bag.slot(1), bag.slot(2)], [{"item": "wood", "count": 5}, {"item": "wood", "count": 2}, {}])
	t.eq(bag.count("wood"), 7)
	t.eq(bag.count("stone"), 0)


func test_fills_stacks_first(t) -> void:
	var bag: Variant = _make(3, 5)
	bag.add("wood", 5)
	bag.add("stone", 2)
	bag.add("wood", 1)
	bag.remove("wood", 3)
	bag.add("stone", 4)
	t.eq([bag.slot(0), bag.slot(1), bag.slot(2)], [{"item": "wood", "count": 3}, {"item": "stone", "count": 5}, {"item": "stone", "count": 1}])


func test_full(t) -> void:
	var bag: Variant = _make(2, 3)
	t.eq(bag.add("wood", 8), 2, "what didn't fit")
	t.eq(bag.add("stone", 1), 1, "no slot left")
	t.eq(bag.count("wood"), 6)


func test_remove(t) -> void:
	var bag: Variant = _make(3, 3)
	bag.add("wood", 8)
	t.eq(bag.remove("wood", 9), false, "too many")
	t.eq(bag.count("wood"), 8, "nothing changed")
	t.eq(bag.remove("wood", 3), true)
	t.eq([bag.slot(0), bag.slot(1), bag.slot(2)], [{"item": "wood", "count": 3}, {"item": "wood", "count": 2}, {}])


func test_changed(t) -> void:
	var bag: Variant = _make(1, 4)
	bag.add("wood", 3)
	bag.remove("wood", 1)
	t.eq(times, 2, "after two changes")
	bag.add("stone", 1)
	bag.remove("wood", 5)
	bag.remove("stone", 1)
	t.eq(times, 2, "after three calls that change nothing")


func test_zero_and_less(t) -> void:
	var bag: Variant = _make(2, 4)
	bag.add("wood", 2)
	times = 0
	t.eq([bag.add("wood", 0), bag.add("wood", -3)], [0, 0])
	t.eq([bag.remove("wood", 0), bag.remove("wood", -1)], [false, false])
	t.eq([bag.count("wood"), times], [2, 0])
