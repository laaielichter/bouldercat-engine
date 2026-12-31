class_name BcSearch2D
extends "searching.gd"
## BcSearch for 2D games, seen from above or from the side: finds the best place for something, such as cover, a place to throw
## from or a free seat. First add places, then say what is allowed and what is better, then ask best(). See docs/gameplay.md.
##
## What is better is worked out for all places. What is allowed often costs a ray or a path, so that is only looked at from the
## best place down, until one is good. Distances are in points.

## How high above a place seen_from() and unseen_from() look at. Seen from above that is 0.
var eye_height := 0.0

var _actor: Node2D


class _Found:
	extends RefCounted
	var place := Vector2.ZERO
	## Higher is better. Only to compare with others of the same search.
	var score := 0.0
	## Only for places that came from spots().
	var spot: BcSpot2D
	var _number := 0


## The character that looks for a place. It has to be in the game.
func _init(actor: Node2D) -> void:
	_actor = actor
	if actor is CollisionObject2D:
		ignore.append((actor as CollisionObject2D).get_rid())


# Places to choose from.

func add(place: Vector2) -> BcSearch2D:
	_put(_Found.new(), place)
	return self


## Circles around a place, from the radius "from" to the radius "to".
func ring(middle: Vector2, from: float, to: float, circles := 3, on_each := 16) -> BcSearch2D:
	for circle in circles:
		var radius := lerpf(from, to, circle / maxf(circles - 1, 1))
		for i in on_each:
			# Every other circle is turned half a step, so the places lie less in line.
			var angle := TAU * (i + 0.5 * (circle % 2)) / on_each
			add(middle + Vector2.from_angle(angle) * radius)
	return self


## A square around a place, "reach" points to each side.
func grid(middle: Vector2, reach: float, step := 32.0) -> BcSearch2D:
	var count := floori(reach / step)
	for y in range(-count, count + 1):
		for x in range(-count, count + 1):
			add(middle + Vector2(x, y) * step)
	return self


## All BcSpot2D nodes of a kind that the character could claim now.
func spots(kind: StringName, within := INF) -> BcSearch2D:
	for spot in BcSpot2D.all(kind, _actor.get_tree()):
		if spot.is_free(_actor) and spot.global_position.distance_to(_actor.global_position) <= within:
			_put(_Found.new(), spot.global_position, spot)
	return self


## For games from the side: moves each place down to the ground below it. Drops those in a wall, and those without ground within
## "reach" points or on a slope steeper than "steepest" degrees. Do this before asking what is better.
func on_ground(reach := 200.0, steepest := 45.0) -> BcSearch2D:
	_move_to_ground(func(place: Vector2) -> Variant:
		var point := PhysicsPointQueryParameters2D.new()
		point.position = place
		point.collision_mask = mask
		point.exclude = ignore
		if not _space().intersect_point(point, 1).is_empty():
			return null
		var hit := _ray(place, place + Vector2.DOWN * reach)
		return hit.position if hit and -(hit.normal as Vector2).y >= cos(deg_to_rad(steepest)) else null)
	return self


# What is better. Each counts from 0 for the worst place to its weight for the best one.

func near(to: Vector2, weight := 1.0) -> BcSearch2D:
	return prefer(func(place: Vector2) -> float: return -place.distance_to(to), weight)


func far(from: Vector2, weight := 1.0) -> BcSearch2D:
	return prefer(func(place: Vector2) -> float: return place.distance_to(from), weight)


## A rule of your own: func(place: Vector2) -> float, higher is better. How large the numbers are doesn't matter.
func prefer(rule: Callable, weight := 1.0) -> BcSearch2D:
	_prefer(rule, weight)
	return self


# What is allowed.

## Of your own: func(place: Vector2) -> bool.
func only(rule: Callable, name := "only") -> BcSearch2D:
	_allow_only(rule, name)
	return self


func within(of: Vector2, least: float, most: float) -> BcSearch2D:
	return only(_is_within.bind(of, least, most), "within")


## Nothing stands between this eye and the place.
func seen_from(eye: Vector2) -> BcSearch2D:
	return only(_is_seen.bind(eye, true), "seen_from")


## Something stands between this eye and the place: cover.
func unseen_from(eye: Vector2) -> BcSearch2D:
	return only(_is_seen.bind(eye, false), "unseen_from")


## A body of this size fits there. Without a height the place is its middle, for games from above. With one it stands on the place.
func room(radius := 12.0, height := 0.0) -> BcSearch2D:
	var body := CapsuleShape2D.new()
	body.radius = radius
	body.height = maxf(height - 1.0, radius * 2.0)
	return only(_has_room.bind(body, Vector2.UP * (body.height * 0.5 + 1.0) if height > 0.0 else Vector2.ZERO), "room")


## There is a way to walk there, over the navigation regions of the game. The path ends at most "close" points away.
func reachable(close := 16.0) -> BcSearch2D:
	return only(_is_reachable.bind(close), "reachable")


func _is_seen(place: Vector2, eye: Vector2, wish: bool) -> bool:
	return _ray(eye, place + Vector2.UP * eye_height).is_empty() == wish


func _has_room(place: Vector2, body: CapsuleShape2D, middle: Vector2) -> bool:
	var query := PhysicsShapeQueryParameters2D.new()
	query.shape = body
	query.collision_mask = mask
	query.exclude = ignore
	query.transform = Transform2D(0.0, place + middle)
	return _space().intersect_shape(query, 1).is_empty()


func _is_reachable(place: Vector2, close: float) -> bool:
	var path := NavigationServer2D.map_get_path(_actor.get_world_2d().navigation_map, _actor.global_position, place, true)
	return not path.is_empty() and path[-1].distance_to(place) <= close


func _ray(from: Vector2, to: Vector2) -> Dictionary:
	return _space().intersect_ray(PhysicsRayQueryParameters2D.create(from, to, mask, ignore))


func _space() -> PhysicsDirectSpaceState2D:
	return _actor.get_world_2d().direct_space_state


# The answer.

## The best place that is allowed, or null.
func best() -> _Found:
	var found := run(1)
	return found[0] if found else null


## The best places that are allowed, the best one first.
func run(how_many := 1000000) -> Array[_Found]:
	var good: Array[_Found] = []
	good.assign(_run(how_many))
	return good
