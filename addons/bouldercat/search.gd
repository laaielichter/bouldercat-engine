class_name BcSearch
extends RefCounted
## Finds the best place for something: cover from the player, a place to throw from, a free seat near by. What Unreal calls
## the Environment Query System. First add places, then say what is allowed and what is better, then ask best().
## See docs/gameplay.md.
##
## What is better is worked out for all places. What is allowed often costs a ray or a path, so that is only looked at from the
## best place down, until one is good.

## What collides with rays and with the body.
var mask := 1
## Rays and room() go through these. The character itself is in it already.
var ignore: Array[RID] = []
## How high above a place seen_from() and unseen_from() look at.
var eye_height := 1.0
## After best() or run(): how many places there were, and how many each rule refused. For finding out why nothing was found.
var why: Dictionary[String, int] = {}

var _actor: Node3D
var _found: Array[Found] = []
var _rules: Array[Callable] = []
var _names: PackedStringArray = []
var _without_ground := 0


class Found:
	extends RefCounted
	var place := Vector3.ZERO
	## Higher is better. Only to compare with others of the same search.
	var score := 0.0
	## Only for places that came from spots().
	var spot: BcSpot
	var _number := 0


## The character that looks for a place. It has to be in the game.
func _init(actor: Node3D) -> void:
	_actor = actor
	if actor is CollisionObject3D:
		ignore.append((actor as CollisionObject3D).get_rid())


# Places to choose from.

func add(place: Vector3) -> BcSearch:
	_add(place)
	return self


## Circles around a place, from the radius "from" to the radius "to".
func ring(middle: Vector3, from: float, to: float, circles := 3, on_each := 16) -> BcSearch:
	for circle in circles:
		var radius := lerpf(from, to, circle / maxf(circles - 1, 1))
		for i in on_each:
			# Every other circle is turned half a step, so the places lie less in line.
			var angle := TAU * (i + 0.5 * (circle % 2)) / on_each
			_add(middle + Vector3(cos(angle), 0, sin(angle)) * radius)
	return self


## A square around a place, "reach" meters to each side.
func grid(middle: Vector3, reach: float, step := 2.0) -> BcSearch:
	var count := floori(reach / step)
	for z in range(-count, count + 1):
		for x in range(-count, count + 1):
			_add(middle + Vector3(x, 0, z) * step)
	return self


## All BcSpot nodes of a kind that the character could claim now.
func spots(kind: StringName, within := INF) -> BcSearch:
	for spot in BcSpot.all(kind, _actor.get_tree()):
		if spot.is_free(_actor) and spot.global_position.distance_to(_actor.global_position) <= within:
			_add(spot.global_position).spot = spot
	return self


## Moves each place so far down or up to the ground, and drops those without ground within "reach" meters or on a slope
## steeper than "steepest" degrees. One ray for each place. Do this before asking what is better.
func on_ground(reach := 5.0, steepest := 45.0) -> BcSearch:
	var kept: Array[Found] = []
	for found in _found:
		var hit := _ray(found.place + Vector3.UP * reach, found.place + Vector3.DOWN * reach)
		if hit and (hit.normal as Vector3).y >= cos(deg_to_rad(steepest)):
			found.place = hit.position
			kept.append(found)
	_without_ground += _found.size() - kept.size()
	_found = kept
	return self


# What is better. Each counts from 0 for the worst place to its weight for the best one.

func near(to: Vector3, weight := 1.0) -> BcSearch:
	return prefer(func(place: Vector3) -> float: return -place.distance_to(to), weight)


func far(from: Vector3, weight := 1.0) -> BcSearch:
	return prefer(func(place: Vector3) -> float: return place.distance_to(from), weight)


## A rule of your own: func(place: Vector3) -> float, higher is better. How large the numbers are doesn't matter.
func prefer(rule: Callable, weight := 1.0) -> BcSearch:
	var numbers := PackedFloat32Array()
	var least := INF
	var most := -INF
	for found in _found:
		var number: float = rule.call(found.place)
		numbers.append(number)
		least = minf(least, number)
		most = maxf(most, number)
	if most > least:
		for i in numbers.size():
			_found[i].score += (numbers[i] - least) / (most - least) * weight
	return self


# What is allowed.

## Of your own: func(place: Vector3) -> bool.
func only(rule: Callable, name := "only") -> BcSearch:
	_rules.append(rule)
	_names.append(name)
	return self


func within(of: Vector3, least: float, most: float) -> BcSearch:
	return only(_is_within.bind(of, least, most), "within")


## Nothing stands between this eye and the place.
func seen_from(eye: Vector3) -> BcSearch:
	return only(_is_seen.bind(eye, true), "seen_from")


## Something stands between this eye and the place: cover.
func unseen_from(eye: Vector3) -> BcSearch:
	return only(_is_seen.bind(eye, false), "unseen_from")


## A body of this size fits there. It is held a little above the ground.
func room(radius := 0.4, height := 1.8) -> BcSearch:
	var body := CapsuleShape3D.new()
	body.radius = radius
	body.height = maxf(height - 0.1, radius * 2.0)
	return only(_has_room.bind(body), "room")


## There is a way to walk there, over the navigation regions of the game. The path ends at most "close" meters away.
func reachable(close := 1.0) -> BcSearch:
	return only(_is_reachable.bind(close), "reachable")


# These are functions and not lambdas, because a lambda in _rules would hold on to this object forever.

func _is_within(place: Vector3, of: Vector3, least: float, most: float) -> bool:
	var distance := place.distance_to(of)
	return distance >= least and distance <= most


func _is_seen(place: Vector3, eye: Vector3, wish: bool) -> bool:
	return _ray(eye, place + Vector3.UP * eye_height).is_empty() == wish


func _has_room(place: Vector3, body: CapsuleShape3D) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = body
	query.collision_mask = mask
	query.exclude = ignore
	query.transform = Transform3D(Basis.IDENTITY, place + Vector3.UP * (body.height * 0.5 + 0.1))
	return _actor.get_world_3d().direct_space_state.intersect_shape(query, 1).is_empty()


func _is_reachable(place: Vector3, close: float) -> bool:
	var path := NavigationServer3D.map_get_path(_actor.get_world_3d().navigation_map, _actor.global_position, place, true)
	return not path.is_empty() and path[-1].distance_to(place) <= close


# The answer.

## The best place that is allowed, or null.
func best() -> Found:
	var found := run(1)
	return found[0] if found else null


## The best places that are allowed, the best one first.
func run(how_many := 1000000) -> Array[Found]:
	why = {"places": _found.size() + _without_ground}
	if _without_ground:
		why["on_ground"] = _without_ground
	for i in _found.size():
		_found[i]._number = i
	# Equal scores keep their order, so the same search always gives the same answer.
	var order := _found.duplicate()
	order.sort_custom(func(a: Found, b: Found) -> bool: return a.score > b.score or a.score == b.score and a._number < b._number)
	var good: Array[Found] = []
	for found: Found in order:
		if good.size() >= how_many:
			break
		if _allowed(found):
			good.append(found)
	return good


func _allowed(found: Found) -> bool:
	for i in _rules.size():
		if not _rules[i].call(found.place):
			_dropped(_names[i], 1)
			return false
	return true


func _dropped(name: String, count: int) -> void:
	why[name] = why.get(name, 0) + count


func _add(place: Vector3) -> Found:
	var found := Found.new()
	found.place = place
	_found.append(found)
	return found


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(from, to, mask, ignore)
	return _actor.get_world_3d().direct_space_state.intersect_ray(query)
