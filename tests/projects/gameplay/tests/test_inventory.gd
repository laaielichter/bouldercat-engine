extends RefCounted

const ITEMS: Array[StringName] = [&"wood", &"stone", &"sword", &"feather"]

var told := []


func make(t: Variant, size: int, stack := 10) -> BcInventory:
	var bag := BcInventory.new()
	bag.size = size
	bag.stack = stack
	bag.stacks = {&"sword": 1}
	t.tree.root.add_child(bag)
	t.opened.append(bag) # Freed after the test.
	bag.changed.connect(func(slots: PackedInt32Array) -> void: told.append(Array(slots)))
	return bag


func test_adding_and_removing(t: Variant) -> void:
	var bag := make(t, 3)
	t.eq(bag.add(&"wood", 4), 0)
	t.eq(bag.add(&"stone", 2), 0)
	t.eq(bag.add(&"wood", 14), 0) # Six on the first stack, the rest in the last slot.
	t.eq([bag.slot(0), bag.slot(1), bag.slot(2)], [{"item": &"wood", "count": 10}, {"item": &"stone", "count": 2}, {"item": &"wood", "count": 8}])
	t.eq(told, [[0], [1], [0, 2]])
	t.eq([bag.room_for(&"wood"), bag.room_for(&"stone"), bag.room_for(&"sword")], [2, 8, 0])
	t.eq(bag.add(&"wood", 5), 3)
	t.eq(bag.remove(&"wood", 21), false)
	t.eq(bag.count(&"wood"), 20)
	t.eq(bag.remove(&"wood", 12), true)
	t.eq([bag.slot(0).count, bag.slot(2)], [8, {}])
	told.clear()
	t.eq([bag.add(&"wood", 0), bag.add(&"wood", -3), bag.remove(&"wood", 0), bag.remove(&"gold"), bag.take(9), bag.take(2), bag.move(2, 1), bag.move(0, 0), bag.move(0, 7)], [0, 0, false, false, {}, {}, 0, 0, 0])
	t.eq(told, [])
	t.eq(bag.slot(-1), {})


func test_moving(t: Variant) -> void:
	var bag := make(t, 3)
	var chest := make(t, 2, 5)
	bag.add(&"wood", 8)
	bag.add(&"sword")
	t.eq(bag.move(0, 2, 3), 3) # Splits.
	t.eq([bag.slot(0).count, bag.slot(2).count], [5, 3])
	t.eq(bag.move(0, 1), 5) # Changes places with the sword.
	t.eq([bag.slot(0).item, bag.slot(1).item], [&"sword", &"wood"])
	t.eq(bag.move(1, 0, 2), 0) # Part of a stack can't change places.
	t.eq(bag.move(1, 2), 5)
	t.eq([bag.slot(1), bag.slot(2).count], [{}, 8])
	told.clear()
	t.eq(bag.move(2, 0, -1, chest), 5) # No more fit on a stack there.
	t.eq(told, [[2], [0]])
	t.eq(bag.move(0, 0, -1, chest), 1) # The sword against five wood.
	t.eq([bag.slot(0), chest.slot(0).item], [{"item": &"wood", "count": 5}, &"sword"])
	t.eq([bag.send(0, chest), bag.send(2, chest)], [5, 0])
	t.eq([bag.count(&"wood"), chest.count(&"wood")], [3, 5])


func test_trading(t: Variant) -> void:
	var bag := make(t, 2)
	bag.add(&"wood", 10)
	bag.add(&"stone", 3)
	told.clear()
	t.eq(bag.trade({&"wood": 2, &"stone": 4}, {&"sword": 1}), false)
	t.eq(bag.trade({&"wood": 2}, {&"sword": 1}), false) # No slot comes free.
	t.eq([told, bag.count(&"wood")], [[], 10])
	t.eq(bag.trade({&"wood": 2, &"stone": 3}, {&"sword": 1}), true)
	t.eq([told, bag.slot(1), bag.slot(0).count], [[[0, 1]], {"item": &"sword", "count": 1}, 8])


func test_items_that_are_not_alike(t: Variant) -> void:
	var bag := make(t, 4)
	var data := {"wear": 0.5, "runes": ["fire"]}
	bag.add(&"feather", 2, data)
	bag.add(&"feather", 2)
	bag.add(&"feather", 1, {"wear": 0.5, "runes": ["fire"]})
	t.eq([bag.slot(0).count, bag.slot(1).count, bag.count(&"feather")], [3, 2, 5])
	(data.runes as Array).append("ice")
	(bag.slot(0).data.runes as Array).append("ice")
	t.eq(bag.slot(0).data.runes, ["fire"])
	t.eq(bag.move(0, 1), 3) # They change places.
	t.eq(bag.slot(1).data.wear, 0.5)
	bag.sort()
	t.eq([bag.slot(0).count + bag.slot(1).count, bag.slot(2)], [5, {}])


func test_limits(t: Variant) -> void:
	var bag := make(t, 5)
	bag.weights = {&"stone": 0.1}
	bag.most_weight = 1.0
	t.eq([bag.room_for(&"stone"), bag.add(&"stone", 12), bag.count(&"stone")], [10, 2, 10])
	t.near(bag.weight(), 1.0, 0.0001)
	bag.allows = func(slot: int, item: StringName) -> bool: return slot > 0 or item == &"sword"
	t.eq([bag.move(1, 0), bag.add(&"wood", 3), bag.slot(1).item], [0, 0, &"wood"])
	bag.size = 1
	t.eq([bag.size, bag.count(&"wood"), bag.count(&"stone")], [2, 3, 10])


func test_saving(t: Variant) -> void:
	var bag := make(t, 6)
	bag.add(&"wood", 13)
	bag.add(&"sword", 1, {"name": "Bite", "at": Vector2(1, 2)})
	var kept: Dictionary = JSON.to_native(JSON.parse_string(JSON.stringify(JSON.from_native(bag.save_state()))))
	var other := make(t, 2)
	other.add(&"stone", 4)
	other.load_state(kept)
	t.eq(range(6).map(other.slot), range(6).map(bag.slot))
	t.eq([other.size, other.count(&"stone"), other.add(&"wood", 7), other.slot(1).count], [6, 0, 0, 10])


## Whatever is done in whatever order: all that went in is somewhere, and nothing more.
func test_nothing_is_lost(t: Variant) -> void:
	var dice := RandomNumberGenerator.new()
	dice.seed = 7
	var bags: Array[BcInventory] = [make(t, 4), make(t, 7, 3), make(t, 2, 25)]
	bags[1].weights = {&"stone": 1.5, &"wood": 0.5}
	bags[1].most_weight = 9.0
	bags[2].allows = func(slot: int, item: StringName) -> bool: return slot > 0 or item != &"stone"
	var there := {}
	var seen := {}
	for n in 6000:
		var bag := bags[dice.randi() % 3]
		var other := bags[dice.randi() % 3]
		var item := ITEMS[dice.randi() % 4]
		var many := dice.randi_range(-1, 12)
		var data := {"wear": 1} if dice.randf() < 0.2 else {}
		var before := bags.map(contents)
		told.clear()
		match dice.randi() % 8:
			0, 1:
				var went := maxi(many, 0) - bag.add(item, many, data)
				there[[item, data]] = there.get([item, data], 0) + went
			2:
				var taken := bag.take(dice.randi() % 8, many)
				if taken:
					there[[taken.item, taken.get("data", {})]] -= taken.count
			3, 4, 5:
				bag.move(dice.randi() % 7, dice.randi() % 7, many, other)
			6:
				bag.send(dice.randi() % 7, other)
			7:
				if n % 5 == 0:
					bag.sort()
				elif many > 0:
					var had := [bag.count(item), bag.count(&"feather")]
					if bag.trade({item: many}, {&"feather": 2}):
						var now := [had[0] - many + (2 if item == &"feather" else 0), had[1] + 2 - (many if item == &"feather" else 0)]
						t.eq([bag.count(item), bag.count(&"feather")], now)
						there = count_up(bags) # Which of them it took, with data or without, is its own choice.
		seen.merge(tidy(there))
		if count_up(bags) != tidy(there):
			t.fail("After %d steps something was lost or doubled: %s, not %s." % [n, count_up(bags), tidy(there)])
			return
		var is_different := bags.map(contents) != before
		if is_different != not told.is_empty() or told.size() > 2:
			t.fail("After %d steps changed was given %d times." % [n, told.size()])
			return
		for one in bags:
			for i in one.size:
				var slot := one.slot(i)
				if slot and (slot.count < 1 or slot.count > one.stacks.get(slot.item, one.stack)):
					t.fail("After %d steps there are %d in one slot." % [n, slot.count])
					return
		if bags[1].weight() > 9.001 or bags[2].slot(0).get("item") == &"stone":
			t.fail("After %d steps something is where it isn't allowed." % n)
			return
	t.eq(seen.size(), 8, "all kinds were there")


func contents(bag: BcInventory) -> Array:
	return range(bag.size).map(bag.slot)


func count_up(bags: Array[BcInventory]) -> Dictionary:
	var sum := {}
	for bag in bags:
		for slot: Dictionary in contents(bag):
			if slot:
				var key := [slot.item, slot.get("data", {})]
				sum[key] = sum.get(key, 0) + slot.count
	return tidy(sum)


func tidy(sum: Dictionary) -> Dictionary:
	var kept := {}
	for key: Array in sum:
		if sum[key]:
			kept[key] = sum[key]
	return kept
