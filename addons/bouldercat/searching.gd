extends RefCounted
## What BcSearch and BcSearch2D share: comparing places, and asking the rules about them. Not for use by itself: a place is a
## Vector3 in one of them and a Vector2 in the other.

## What collides with rays and with the body.
var mask := 1
## Rays and room() go through these. The character itself is in it already.
var ignore: Array[RID] = []
## After best() or run(): how many places there were, and how many each rule refused. For finding out why nothing was found.
var why: Dictionary[String, int] = {}

var _found := []
var _rules: Array[Callable] = []
var _names: PackedStringArray = []
var _without_ground := 0


func _put(found: RefCounted, place: Variant, spot: Node = null) -> void:
	found.place = place
	found.spot = spot
	_found.append(found)


## Keeps the places that "ground" gives another place for, there. It gives null for those without ground.
func _move_to_ground(ground: Callable) -> void:
	var kept := []
	for found: RefCounted in _found:
		var place: Variant = ground.call(found.place)
		if place != null:
			found.place = place
			kept.append(found)
	_without_ground += _found.size() - kept.size()
	_found = kept


func _prefer(rule: Callable, weight: float) -> void:
	var numbers := PackedFloat32Array()
	var least := INF
	var most := -INF
	for found: RefCounted in _found:
		var number: float = rule.call(found.place)
		numbers.append(number)
		least = minf(least, number)
		most = maxf(most, number)
	if most > least:
		for i in numbers.size():
			_found[i].score += (numbers[i] - least) / (most - least) * weight


func _allow_only(rule: Callable, name: String) -> void:
	_rules.append(rule)
	_names.append(name)


# This is a function and not a lambda, because a lambda in _rules would hold on to this object forever.
func _is_within(place: Variant, of: Variant, least: float, most: float) -> bool:
	var distance: float = place.distance_to(of)
	return distance >= least and distance <= most


func _run(how_many: int) -> Array:
	why = {"places": _found.size() + _without_ground}
	if _without_ground:
		why["on_ground"] = _without_ground
	for i in _found.size():
		_found[i]._number = i
	# Equal scores keep their order, so the same search always gives the same answer.
	var order := _found.duplicate()
	order.sort_custom(func(a: RefCounted, b: RefCounted) -> bool: return a.score > b.score or a.score == b.score and a._number < b._number)
	var good := []
	for found: RefCounted in order:
		if good.size() >= how_many:
			break
		if _allowed(found.place):
			good.append(found)
	return good


func _allowed(place: Variant) -> bool:
	for i in _rules.size():
		if not _rules[i].call(place):
			why[_names[i]] = why.get(_names[i], 0) + 1
			return false
	return true
