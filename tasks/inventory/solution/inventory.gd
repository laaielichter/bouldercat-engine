class_name Inventory
extends RefCounted

signal changed

var _slots: Array[Dictionary] = []
var _stack := 1


func _init(slots: int, stack: int) -> void:
	_stack = stack
	for i in slots:
		_slots.append({})


func add(item: String, count: int) -> int:
	var left := maxi(count, 0)
	var before := left
	for same: bool in [true, false]:
		for i in _slots.size():
			if left > 0 and (_slots[i].get("item") == item if same else _slots[i].is_empty()):
				var have: int = _slots[i].get("count", 0)
				var fits := mini(left, _stack - have)
				if fits > 0:
					_slots[i] = {"item": item, "count": have + fits}
					left -= fits
	if left < before:
		changed.emit()
	return left


func remove(item: String, count: int) -> bool:
	if count <= 0 or self.count(item) < count:
		return false
	var left := count
	for i in range(_slots.size() - 1, -1, -1):
		if left > 0 and _slots[i].get("item") == item:
			var taken := mini(left, _slots[i].count)
			left -= taken
			_slots[i] = {"item": item, "count": _slots[i].count - taken} if taken < _slots[i].count else {}
	changed.emit()
	return true


func count(item: String) -> int:
	var total := 0
	for slot in _slots:
		if slot.get("item") == item:
			total += slot.count
	return total


func slot(index: int) -> Dictionary:
	return _slots[index].duplicate()
