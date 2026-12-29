class_name Bot
extends RefCounted
## Plays a cat that no player has. It gives the same input as a player does, and only runs on the server.

const THINKS_EVERY := 0.3

var _goal := Vector3.ZERO
var _left := 0.0


func think(cat: Cat, delta: float) -> Dictionary:
	var island := cat.game.island
	var nothing := {"way": Vector2.ZERO, "jump": false, "pounce": false}
	if cat.wet:
		return nothing
	if cat.game.winner == cat.number: # A dance.
		return {"way": Vector2.from_angle(BcNet.it.tick * 0.15) * 0.3, "jump": true, "pounce": false}
	_left -= delta
	if _left <= 0.0 or island.stands(island.tile_at(_goal)) < 25:
		_left = THINKS_EVERY * randf_range(0.7, 1.3)
		_goal = _best_place(cat)
	var victim := _victim(cat)
	var to := (victim if victim != Vector3.INF else _goal) - cat.position
	var way := Vector2(to.x, to.z)
	if way.length() < 0.3:
		return nothing
	way = way.normalized()
	var answer := {"way": way, "jump": not cat.is_on_floor() and cat.velocity.y > 0.0, "pounce": victim != Vector3.INF and to.length() < 2.6 and cat.ahead().dot(way) > 0.9}
	if cat.is_on_floor() and not _is_safe(cat, way, 0.9):
		# Nothing in front of it. Is there something to jump to?
		if _is_safe(cat, way, 2.6) or _is_safe(cat, way, 3.8):
			answer.jump = true
		else:
			answer.way = Vector2.ZERO
		answer.pounce = false
	return answer


func _is_safe(cat: Cat, way: Vector2, far: float) -> bool:
	var island := cat.game.island
	return island.stands(island.tile_at(cat.position + Vector3(way.x, 0.0, way.y) * far)) > 20


# Near, with much around it, and not shaking.
func _best_place(cat: Cat) -> Vector3:
	var island := cat.game.island
	var best := cat.position
	var most := -INF
	for tile in island.places.size():
		var place := island.places[tile]
		var far := Vector2(place.x - cat.position.x, place.z - cat.position.z).length()
		var stands := island.stands(tile)
		if far > 9.0 or stands == 0:
			continue
		var points := randf() * 1.2 - far * 0.35
		if stands < Island.SHAKES:
			points -= 6.0
		for side in 6:
			var next := island.tile_at(place + Shapes.corner(side).rotated(Vector3.UP, TAU / 12.0) * Island.SIZE * 1.73)
			points += 0.6 if island.stands(next) > Island.SHAKES else -0.2
		if points > most:
			most = points
			best = place
	return best


# Somebody close by. Better still when there is water behind them.
func _victim(cat: Cat) -> Vector3:
	if cat.rest > 0.25 or not cat.game.has_begun():
		return Vector3.INF
	var best := Vector3.INF
	var most := 0.0
	for other in cat.game.cats:
		var to := other.position - cat.position
		if other == cat or other.wet or to.length() > 3.4 or absf(to.y) > 0.8:
			continue
		var way := Vector2(to.x, to.z).normalized()
		var points := 1.0 - to.length() * 0.2 + (0.5 if not _is_safe(cat, way, to.length() + 4.0) else 0.0) + 0.1 * (cat.number % 4) - 0.55
		if points > most:
			most = points
			best = other.position
	return best
