class_name Bot
extends RefCounted
## Plays by the numbers of agent_state() alone, as an agent would: which actions to hold now, and how strongly.
## The tests use it to see whether a wave can be won. Give it less skill, and you see how hard the game is for others.

## Radians per physics frame that it can turn at most. A hand on a mouse does about 0.1.
var quick := 0.08
## Radians that it aims beside a robot, going slowly around it.
var sloppy := 0.02
## Meters that it likes to be away from a robot.
var near := 12.0

var _frames := 0
var _stuck := 0
var _aside := 0
var _kept := 100 # Frames since it took another weapon.


func play(state: Dictionary) -> Dictionary:
	_frames += 1
	var held := {}
	var robots: Array = state.robots
	var seen := robots.filter(func(robot: Dictionary) -> bool: return robot.seen)
	var target: Dictionary = {}
	for robot: Dictionary in seen: # The one that takes the least turning, and who aims at you first.
		if target.is_empty() or _hurry(robot) < _hurry(target):
			target = robot
	var walk := Vector2(1.0 if _frames % 260 < 130 else -1.0, 0.0) # From side to side, so it is hard to hit.
	if target:
		var off := Vector2(target.turn + sin(_frames * 0.11) * sloppy, target.up + cos(_frames * 0.083) * sloppy)
		_turn(held, off)
		var wanted := "scatter" if target.distance < 9.0 and state.loaded.scatter + state.spare.scatter > 0 else "rifle"
		if target.kind == "brute" and target.distance > 8.0 and state.loaded.rocket + state.spare.rocket > 0:
			wanted = "rocket"
		_kept += 1
		if wanted != state.weapon and not state.loading and _kept > 45:
			held[wanted] = 1.0
			_kept = 0
		elif off.length() < 0.5 / target.distance + sloppy:
			held.fire = 1.0
		walk.y = clampf((target.distance - near) * 0.2, -1.0, 1.0)
	elif robots: # Go to where the nearest one is.
		_turn(held, Vector2(state.way, -state.pitch))
		walk = Vector2(sin(state.way), cos(state.way))
		if state.loaded[state.weapon] < 10 and state.weapon == "rifle":
			held.reload = 1.0
	else:
		walk = Vector2.ZERO
	if state.health < 55.0 and state.things:
		var health: Array = state.things.filter(func(thing: Dictionary) -> bool: return thing.kind == "health")
		if health:
			health.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.distance < b.distance)
			walk = Vector2(sin(health[0].turn), cos(health[0].turn))
	for bolt: Dictionary in state.bolts:
		if bolt.distance < 6.0 and _frames % 20 == 0:
			held.dash = 1.0
	# Not against walls, and not off the roofs.
	for side in 4:
		var there: Vector2 = [Vector2(0, 1), Vector2(1, 0), Vector2(0, -1), Vector2(-1, 0)][side]
		if state.room[side] < 1.5 and walk.dot(there) > 0.0 and target:
			walk -= there * walk.dot(there) * 1.6
	# Against something: jump, and when that doesn't help, go around.
	_stuck = _stuck + 1 if walk.length() > 0.1 and Vector2(state.speed[0], state.speed[1]).length() < 1.5 else maxi(_stuck - 1, 0)
	if _stuck % 12 == 11:
		held.jump = 1.0
	if _stuck > 30:
		_stuck = 0
		_aside = 50
	_aside -= 1
	if _aside > 0:
		walk = Vector2(walk.y + 0.3, -walk.x - 0.3)
	walk = walk.limit_length(1.0)
	held["move_right" if walk.x > 0.0 else "move_left"] = absf(walk.x)
	held["move_forward" if walk.y > 0.0 else "move_back"] = absf(walk.y)
	return held


func _hurry(robot: Dictionary) -> float:
	return absf(robot.turn) + absf(robot.up) + robot.distance * 0.02 - (0.6 if robot.state == "aims" else 0.0)


# A stick turns with the square of how far it is pushed; see step() in player.gd.
func _turn(held: Dictionary, by: Vector2) -> void:
	var push := (by.limit_length(quick) * Vector2(1.0, 1.0 / 0.7)) / (Player.TURN / 60.0)
	if push.length() < 0.0001:
		return
	var stick := push.normalized() * lerpf(0.12, 1.0, sqrt(minf(push.length(), 1.0))) # Below 0.12 it counts as nothing.
	held["look_right" if stick.x > 0.0 else "look_left"] = absf(stick.x)
	held["look_up" if stick.y > 0.0 else "look_down"] = absf(stick.y)
