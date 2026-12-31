class_name BcInventory
extends Node
## What somebody carries, or what is in a chest or a shop: items in slots, in stacks. How it looks is up to the game.
## Nothing is ever lost or doubled: what doesn't fit is given back, and trade() does everything or nothing. BcSave keeps it by
## itself. See docs/gameplay.md.

## Once for every call that changed something, with the slots that are different now.
signal changed(slots: PackedInt32Array)

@export_range(1, 1000) var size := 20:
	set(value):
		# Never smaller than what is in it needs.
		size = maxi(value, _last_used() + 1)
		_fill_up()
## How many of the same item fit in one slot.
@export var stack := 99
## Items for which that is another number, such as {"sword": 1}.
@export var stacks: Dictionary[StringName, int] = {}
## Together the items may not weigh more than this. 0: no limit.
@export var most_weight := 0.0
@export var weights: Dictionary[StringName, float] = {}
## What is in it when the game begins.
@export var start: Dictionary[StringName, int] = {}

## func(slot: int, item: StringName) -> bool, for slots that don't take everything: only a helmet in slot 0.
var allows := Callable()

## Of each slot {} or {"item": StringName, "count": int}, and "data" for an item that isn't like the others.
var _slots: Array[Dictionary] = []


func _init() -> void:
	_fill_up()


func _ready() -> void:
	if count_all() == 0:
		for item in start:
			var left := add(item, start[item])
			if left:
				push_error("BcInventory: %d of %s in start don't fit in %s." % [left, item, name])


# ----------------------------------------------------------------------------------------------------------------------------
# Looking

## What is in a slot: {} or {"item": &"wood", "count": 3}. It is a copy, so changing it does nothing.
func slot(index: int) -> Dictionary:
	return _slots[index].duplicate(true) if _is_slot(index) else {}


func count(item: StringName) -> int:
	return _slots.reduce(func(sum: int, one: Dictionary) -> int: return sum + (one.count if one.get("item") == item else 0), 0)


func count_all() -> int:
	return _slots.reduce(func(sum: int, one: Dictionary) -> int: return sum + one.get("count", 0), 0)


func has(item: StringName, how_many := 1) -> bool:
	return count(item) >= how_many


## How many more of this item fit.
func room_for(item: StringName, data := {}) -> int:
	var room := 0
	for i in size:
		room += _room_in(i, item, data)
	return mini(room, _by_weight(item))


func weight() -> float:
	var sum := 0.0
	for one in _slots:
		sum += weights.get(one.get("item", &""), 0.0) * one.get("count", 0)
	return sum


# ----------------------------------------------------------------------------------------------------------------------------
# Changing

## Puts items in: first on stacks of the same, then in empty slots. Gives how many did NOT fit, so 0 when all went well.
## data is for an item that isn't like the others, such as {"wear": 0.4}. Only items with the same data go on one stack.
func add(item: StringName, how_many := 1, data := {}) -> int:
	if how_many <= 0 or item.is_empty():
		return 0
	var before := _slots.duplicate()
	var left := _put(item, how_many, data)
	_tell(before)
	return left


## Takes items out, from the last slot first. When there are fewer than that, nothing changes and it gives false.
func remove(item: StringName, how_many := 1) -> bool:
	if how_many <= 0 or not has(item, how_many):
		return false
	var before := _slots.duplicate()
	_take(item, how_many)
	_tell(before)
	return true


## Takes items out of one slot: all of them, or so many. Gives what was taken, as slot() does. To drop or to use it.
func take(index: int, how_many := -1) -> Dictionary:
	var taken := slot(index)
	if taken.is_empty() or how_many == 0:
		return {}
	taken.count = taken.count if how_many < 0 else mini(how_many, taken.count)
	var before := _slots.duplicate()
	_set_slot(index, taken, _slots[index].count - taken.count)
	_tell(before)
	return taken


## What dragging does: to an empty slot, onto a stack of the same, or it changes places with something else. how_many splits a
## stack. other is another inventory, such as a chest. Gives how many went.
func move(from: int, to: int, how_many := -1, other: BcInventory = null) -> int:
	var target := other if other else self
	if not _is_slot(from) or not target._is_slot(to) or _slots[from].is_empty() or target == self and from == to or how_many == 0:
		return 0
	var one := _slots[from]
	var data: Dictionary = one.get("data", {})
	var wanted: int = one.count if how_many < 0 else mini(how_many, one.count)
	var before := _slots.duplicate()
	var before_there := target._slots.duplicate()
	var there := target._slots[to]
	var went := mini(wanted, target._room_in(to, one.item, data))
	if target != self:
		went = mini(went, target._by_weight(one.item))
	if went > 0:
		target._set_slot(to, one, there.get("count", 0) + went)
		_set_slot(from, one, one.count - went)
	elif wanted == one.count and there and not _is_same(there, one.item, data):
		# They change places, when each fits where the other was.
		_slots[from] = {}
		target._slots[to] = {}
		if target._room_in(to, one.item, data) >= one.count and _room_in(from, there.item, there.get("data", {})) >= there.count and (target == self or target._by_weight(one.item) >= one.count and _by_weight(there.item) >= there.count):
			target._slots[to] = one
			_slots[from] = there
			went = wanted
		else:
			_slots[from] = one
			target._slots[to] = there
	_tell(before)
	if target != self:
		target._tell(before_there)
	return went


## Moves as much of a slot as fits to wherever there is room: shift and click. Gives how many went.
func send(from: int, other: BcInventory) -> int:
	var one := slot(from)
	if one.is_empty() or other == self:
		return 0
	var went: int = one.count - other.add(one.item, one.count, one.get("data", {}))
	if went:
		take(from, went)
	return went


## Gives some items and gets others: making something, or buying it. Everything happens or nothing: false when there isn't
## enough of something, or when there is no room for what comes.
func trade(give: Dictionary, receive: Dictionary) -> bool:
	for item: StringName in give:
		if give[item] < 0 or not has(item, give[item]):
			return false
	var before := _slots.duplicate()
	for item: StringName in give:
		_take(item, give[item])
	for item: StringName in receive:
		if receive[item] < 0 or _put(item, receive[item], {}) > 0:
			_slots = before
			return false
	_tell(before)
	return true


## Puts everything together from the first slot on, by name. before(a, b) gives another order, with two slots.
func sort(earlier := Callable()) -> void:
	var before := _slots.duplicate()
	var all := _slots.filter(func(one: Dictionary) -> bool: return not one.is_empty())
	all.sort_custom(earlier if earlier.is_valid() else func(a: Dictionary, b: Dictionary) -> bool: return str(a.item) < str(b.item))
	_empty()
	for one: Dictionary in all:
		if _put(one.item, one.count, one.get("data", {})) > 0:
			_slots = before # A slot that doesn't take everything was in the way.
			return
	_tell(before)


func clear() -> void:
	var before := _slots.duplicate()
	_empty()
	_tell(before)


# ----------------------------------------------------------------------------------------------------------------------------
# For BcSave

func save_state() -> Dictionary:
	return {"size": size, "slots": _slots}


func load_state(state: Dictionary) -> void:
	var before := _slots.duplicate()
	_empty()
	var slots: Array = state.get("slots", [])
	size = maxi(int(state.get("size", size)), slots.size())
	for i in slots.size():
		if slots[i]:
			_set_slot(i, slots[i], int(slots[i].count))
	_tell(before)


# ----------------------------------------------------------------------------------------------------------------------------
# A slot is never changed, only replaced. So a copy of the list is enough to go back, and to see what is different.

func _fill_up() -> void:
	while _slots.size() < size:
		_slots.append({})
	_slots.resize(size)


func _empty() -> void:
	for i in _slots.size():
		_slots[i] = {}


func _last_used() -> int:
	for i in range(_slots.size() - 1, -1, -1):
		if _slots[i]:
			return i
	return -1


func _is_slot(index: int) -> bool:
	return index >= 0 and index < _slots.size()


func _most(item: StringName) -> int:
	return maxi(1, stacks.get(item, stack))


func _by_weight(item: StringName) -> int:
	var each: float = weights.get(item, 0.0)
	# With a little more, because 0.1 ten times isn't exactly 1.
	return maxi(0, floori((most_weight - weight()) / each + 0.0001)) if most_weight > 0.0 and each > 0.0 else 1 << 62


static func _is_same(one: Dictionary, item: StringName, data: Dictionary) -> bool:
	return one.get("item") == item and one.get("data", {}) == data


func _room_in(index: int, item: StringName, data: Dictionary) -> int:
	var one := _slots[index]
	if one and not _is_same(one, item, data) or allows.is_valid() and not allows.call(index, item):
		return 0
	return maxi(0, _most(item) - one.get("count", 0))


func _set_slot(index: int, like: Dictionary, how_many: int) -> void:
	if how_many <= 0:
		_slots[index] = {}
		return
	var now := {"item": like.item, "count": how_many}
	if like.get("data", {}):
		now.data = (like.data as Dictionary).duplicate(true)
	_slots[index] = now


func _put(item: StringName, how_many: int, data: Dictionary) -> int:
	var fits := mini(how_many, _by_weight(item))
	var left := fits
	for on_a_stack: bool in [true, false]:
		for i in _slots.size():
			if left > 0 and _slots[i].is_empty() != on_a_stack:
				var more := mini(left, _room_in(i, item, data))
				if more > 0:
					_set_slot(i, {"item": item, "data": data}, _slots[i].get("count", 0) + more)
					left -= more
	return how_many - fits + left


func _take(item: StringName, how_many: int) -> void:
	for i in range(_slots.size() - 1, -1, -1):
		if how_many > 0 and _slots[i].get("item") == item:
			var less := mini(how_many, _slots[i].count)
			_set_slot(i, _slots[i], _slots[i].count - less)
			how_many -= less


func _tell(before: Array[Dictionary]) -> void:
	var different := PackedInt32Array()
	for i in maxi(before.size(), _slots.size()):
		if i >= before.size() or i >= _slots.size() or before[i] != _slots[i]:
			different.append(i)
	if different:
		changed.emit(different)
