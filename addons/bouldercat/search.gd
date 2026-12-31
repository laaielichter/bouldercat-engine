class_name BcSearch
extends "searching.gd"
## Finds the best place for something: cover from the player, a place to throw from, a free seat near by. What Unreal calls
## the Environment Query System. First add places, then say what is allowed and what is better, then ask best().
## See docs/gameplay.md. For 2D games there is BcSearch2D.
##
## What is better is worked out for all places. What is allowed often costs a ray or a path, so that is only looked at from the
## best place down, until one is good.

## How high above a place seen_from() and unseen_from() look at.
var eye_height := 1.0

var _actor: Node3D


class _Found:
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
	_put(_Found.new(), place)
	return self


## Circles around a place, from the radius "from" to the radius "to".
func ring(middle: Vector3, from: float, to: float, circles := 3, on_each := 16) -> BcSearch:
	for circle in circles:
		var radius := lerpf(from, to, circle / maxf(circles - 1, 1))
		for i in on_each:
			# Every other circle is turned half a step, so the places lie less in line.
			var angle := TAU * (i + 0.5 * (circle % 2)) / on_each
			add(middle + Vector3(cos(angle), 0, sin(angle)) * radius)
	return self


## A square around a place, "reach" meters to each side.
func grid(middle: Vector3, reach: float, step := 2.0) -> BcSearch:
	var count := floori(reach / step)
	for z in range(-count, count + 1):
		for x in range(-count, count + 1):
			add(middle + Vector3(x, 0, z) * step)
	return self


## All BcSpot nodes of a kind that the character could claim now.
func spots(kind: StringName, within := INF) -> BcSearch:
	for spot in BcSpot.all(kind, _actor.get_tree()):
		if spot.is_free(_actor) and spot.global_position.distance_to(_actor.global_position) <= within:
			_put(_Found.new(), spot.global_position, spot)
	return self


## Moves each place so far down or up to the ground, and drops those without ground within "reach" meters or on a slope
## steeper than "steepest" degrees. One ray for each place. Do this before asking what is better.
func on_ground(reach := 5.0, steepest := 45.0) -> BcSearch:
	_move_to_ground(func(place: Vector3) -> Variant:
		var hit := _ray(place + Vector3.UP * reach, place + Vector3.DOWN * reach)
		return hit.position if hit and (hit.normal as Vector3).y >= cos(deg_to_rad(steepest)) else null)
	return self


# What is better. Each counts from 0 for the worst place to its weight for the best one.

func near(to: Vector3, weight := 1.0) -> BcSearch:
	return prefer(func(place: Vector3) -> float: return -place.distance_to(to), weight)


func far(from: Vector3, weight := 1.0) -> BcSearch:
	return prefer(func(place: Vector3) -> float: return place.distance_to(from), weight)


## A rule of your own: func(place: Vector3) -> float, higher is better. How large the numbers are doesn't matter.
func prefer(rule: Callable, weight := 1.0) -> BcSearch:
	_prefer(rule, weight)
	return self


# What is allowed.

## Of your own: func(place: Vector3) -> bool.
func only(rule: Callable, name := "only") -> BcSearch:
	_allow_only(rule, name)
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


func _is_seen(place: Vector3, eye: Vector3, wish: bool) -> bool:
	return _ray(eye, place + Vector3.UP * eye_height).is_empty() == wish


func _has_room(place: Vector3, body: CapsuleShape3D) -> bool:
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = body
	query.collision_mask = mask
	query.exclude = ignore
	query.transform = Transform3D(Basis.IDENTITY, place + Vector3.UP * (body.height * 0.5 + 0.1))
	return _space().intersect_shape(query, 1).is_empty()


func _is_reachable(place: Vector3, close: float) -> bool:
	var path := NavigationServer3D.map_get_path(_actor.get_world_3d().navigation_map, _actor.global_position, place, true)
	return not path.is_empty() and path[-1].distance_to(place) <= close


func _ray(from: Vector3, to: Vector3) -> Dictionary:
	return _space().intersect_ray(PhysicsRayQueryParameters3D.create(from, to, mask, ignore))


func _space() -> PhysicsDirectSpaceState3D:
	return _actor.get_world_3d().direct_space_state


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
