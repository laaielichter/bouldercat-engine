extends Node3D
## Robots on the roofs of a city, in five waves, from the evening into the night. The roofs are in arena.gd, moving in
## player.gd, the weapons in weapons.gd, the robots in robot.gd.

const WAVES := [
	{"drone": 3, "walker": 1},
	{"drone": 3, "walker": 3},
	{"drone": 4, "walker": 3, "brute": 1},
	{"drone": 6, "walker": 5, "brute": 1},
	{"drone": 6, "walker": 5, "brute": 3},
]
const HOURS := [18.35, 18.9, 19.5, 20.6, 22.3] # The time of day in each wave.
const AT_ONCE := 7 # So many robots at most. The others come when one is gone.
const COMES_EVERY := 0.7
const PAUSE := 2.6 # Seconds before a wave.
const BACK_AFTER := 20.0 # Seconds until health and ammunition lie there again.
const HEALS := 50.0
const STREAK := 4.0 # Seconds within which the next robot counts for more.
const OWN_ROCKET := 0.35 # How much of its damage your own rocket does to you. Enough to jump with it.

var wave := 0 # From 1.
var waiting: Array[String] = [] # Robots of this wave that are still to come.
var robots: Array[Robot] = []
var between := 0.0
var score := 0
var streak := 0
var shots := 0
var hits := 0
var finished := false
var won := false
var help := 0.0 # From 0 to 1: how much aiming is made easier. For fingers and gamepads.
var target: Robot # The one you nearly aim at.
var off_target := INF # Radians.
var things: Array[Dictionary] = []

var _reward := 0.0
var _seconds := 0.0
var _next_robot := 0.0
var _made := 0
var _streak_left := 0.0
var _message_left := 0.0
var _hour := 18.0
var _safe := Vector3.ZERO
var _steps := 0.0
var _lights: Array[OmniLight3D] = []
var _random := RandomNumberGenerator.new()

@onready var sky: BcSky = $Sky
@onready var arena: Arena = $Arena
@onready var city: City = $City
@onready var bolts: Bolts = $Bolts
@onready var effects: Effects = $Effects
@onready var sounds: Sounds = $Sounds
@onready var art: BcLook = $Look
@onready var player: Player = $Player
@onready var hud: Hud = $Hud/Dials
@onready var message: Label = $Hud/Message


func _ready() -> void:
	add_to_group("agent")
	player.weapons.fired.connect(_on_fired)
	player.hurt.connect(_on_hurt)
	player.landed.connect(_on_floor_again)
	bolts.landed.connect(_on_landed)
	for thing: Array in arena.things:
		things.append({"kind": thing[0], "place": thing[1], "gone": 0.0, "node": _make_thing(thing[0], thing[1])})
	start()


func start() -> void:
	for robot in robots:
		robot.queue_free()
	robots.clear()
	waiting.clear()
	bolts.clear()
	effects.clear()
	arena.stand()
	_random.seed = 1
	wave = 0
	score = 0
	streak = 0
	shots = 0
	hits = 0
	finished = false
	won = false
	_made = 0
	_next_robot = 0.0
	_streak_left = 0.0
	_steps = 0.0
	_reward = 0.0
	_seconds = 0.0
	_hour = HOURS[0]
	for thing in things:
		thing.gone = 0.0
	player.place_at(arena.start)
	_safe = arena.start
	message.hide()
	_next_wave()
	_set_time_of_day()


func _next_wave() -> void:
	wave += 1
	between = PAUSE
	waiting.clear()
	# One of each kind in turn, so that a wave is mixed from the beginning.
	var left: Dictionary = WAVES[wave - 1].duplicate()
	while not left.is_empty():
		for kind: String in left.keys():
			waiting.append(kind)
			left[kind] -= 1
			if left[kind] == 0:
				left.erase(kind)
	say("Wave %d" % wave if wave < WAVES.size() else "Last wave", PAUSE)
	sounds.play("wave")


func _physics_process(delta: float) -> void:
	_seconds += delta
	_message_left -= delta
	if _message_left <= 0.0 and not finished:
		message.hide()
	if Input.is_action_just_pressed("style"): # The same game as a comic, as a painting, in pixels ...
		art.next()
		say("Style: %s" % str(BcLook.Style.find_key(art.style)).to_lower(), 1.2)
	if finished:
		if Input.is_action_just_pressed("jump") and _message_left < -1.0:
			start()
	else:
		_move_player(delta)
	_bring_robots(delta)
	for robot: Robot in robots.duplicate():
		robot.step(delta, robots)
	bolts.step(delta, player)
	_give_things(delta)
	_streak_left -= delta
	if _streak_left <= 0.0:
		streak = 0
	_hour = move_toward(_hour, HOURS[wave - 1], delta * 0.09)
	_set_time_of_day()
	sounds.heat = 0.0 if finished else clampf(0.15 + robots.size() / 6.0, 0.0, 1.0)


func _move_player(delta: float) -> void:
	_find_target()
	var slow := clampf(1.3 - off_target / 0.07, 0.0, 1.0)
	if Input.is_action_just_pressed("dash") and player.dash_left <= 0.0:
		sounds.play("dash")
	var rose := player.velocity.y
	player.step(delta, slow)
	if player.velocity.y > rose + 4.0 and player.velocity.y > 5.0:
		sounds.play("jump")
	var weapons := player.weapons
	for name_: String in Weapons.NAMES:
		if Input.is_action_just_pressed(name_) and name_ != weapons.held:
			weapons.take(name_)
			sounds.play("click")
	if Input.is_action_just_pressed("next_weapon"):
		weapons.next()
		sounds.play("click")
	if Input.is_action_just_pressed("reload"):
		weapons.load_again()
	var was_loading := weapons.loading > 0.0
	var speed := Vector2(player.velocity.x, player.velocity.z).length()
	# With fingers it shoots by itself at what you aim at: there is no finger left for it.
	var by_itself := hud.touch and weapons.held != "rocket" and target != null and off_target < 0.045
	weapons.step(delta, Input.is_action_pressed("fire") or by_itself, speed / Player.SPEED if player.is_on_floor() else 1.0, player.facing())
	if weapons.loading > 0.0 and not was_loading:
		sounds.play("click", 0.8)
	elif was_loading and weapons.loading <= 0.0:
		sounds.play("loaded")

	if player.is_on_floor():
		_steps += speed * delta
		if _steps > 2.6:
			_steps = 0.0
			sounds.play("step")
		if arena.height_at(player.position) > -1.0:
			_safe = arena.middle(arena.cell_at(player.position)) if arena.is_free(arena.cell_at(player.position)) else _safe
	for pad in arena.pads:
		if player.position.distance_to(pad) < 1.3 and player.velocity.y < 1.0:
			player.fly()
			sounds.play("pad")
			effects.sparks(pad, Vector3.UP * 2.0, 16, Color(0.4, 2.0, 3.0), 5.0)
	if player.position.y < -14.0: # Off the roofs. You are put back, and it costs.
		player.hit(30.0, player.position)
		if player.health > 0.0:
			player.position = _safe + Vector3.UP * 0.1
			player.velocity = Vector3.ZERO
			player.reset_physics_interpolation()
			say("Mind the edge", 1.2)


## The robot nearest to where you aim, if you can see it.
func _find_target() -> void:
	target = null
	off_target = INF
	var eyes := player.eyes()
	var looking := player.looking()
	for robot in robots:
		if robot.sees_you():
			var to := robot.middle() - eyes
			var off := maxf(looking.angle_to(to) - 0.4 / maxf(to.length(), 1.0), 0.0)
			if off < off_target:
				off_target = off
				target = robot


#region robots

func _bring_robots(delta: float) -> void:
	if finished:
		return
	if between > 0.0:
		between -= delta
		return
	_next_robot -= delta
	if not waiting.is_empty() and robots.size() < AT_ONCE and _next_robot <= 0.0:
		_next_robot = COMES_EVERY
		# Not next to you: one of the four entrances furthest away.
		var places := arena.entrances.duplicate()
		places.sort_custom(func(a: Vector3, b: Vector3) -> bool: return a.distance_to(player.position) > b.distance_to(player.position))
		var place: Vector3 = places[_random.randi() % 4]
		var robot := Robot.new()
		_made += 1
		robot.arena = arena
		robot.player = player
		robot.may_shoot = _may_shoot
		robot.ahead = lerpf(0.35, 0.85, (wave - 1.0) / (WAVES.size() - 1.0))
		robot.begin(waiting.pop_front(), place, _made)
		robot.shoots.connect(_on_robot_shoots)
		robot.broken.connect(_on_broken)
		add_child(robot)
		robot.reset_physics_interpolation()
		robots.append(robot)
		effects.beam(place)
		sounds.play_at("arrive", place)
	elif waiting.is_empty() and robots.is_empty():
		_reward += 5.0
		if wave == WAVES.size():
			_finish(true)
		else:
			player.health = minf(player.health + 35.0, Player.MOST)
			player.weapons.add_spare()
			_next_wave()


# Only so many robots shoot at the same time. The rest keep moving, so you can follow what happens.
func _may_shoot(asks: Robot) -> bool:
	if finished:
		return false
	var busy := 0
	for robot in robots:
		if robot != asks and robot.state in ["aims", "shoots"]:
			busy += 1
	@warning_ignore("integer_division")
	return busy < 2 + wave / 2


func _on_robot_shoots(robot: Robot, from: Vector3, way: Vector3) -> void:
	var numbers: Dictionary = Robot.KINDS[robot.kind]
	var big := robot.kind == "brute"
	bolts.add(from, way, numbers.bolt, numbers.damage, 2.6 if big else 0.0, false)
	sounds.play_at("big_bolt" if big else "bolt", from)


func _on_broken(robot: Robot) -> void:
	robots.erase(robot)
	streak = mini(streak + 1, 5)
	_streak_left = STREAK
	score += int(Robot.KINDS[robot.kind].points) * streak
	_reward += int(Robot.KINDS[robot.kind].points) / 100.0
	hud.mark(true, false)
	sounds.play("kill")
	var where := robot.middle()
	effects.explode(where, 2.6 if robot.kind == "brute" else 1.5)
	effects.sparks(where, Vector3.UP * 0.5, 14, Color(0.5, 0.52, 0.58), 6.0, 0.13, 1.1)
	sounds.play_at("explode" if robot.kind == "brute" else "break", where)
	robot.queue_free()


func _hurt_robot(robot: Robot, damage: float, weak: bool) -> void:
	hits += 1
	if not robot.hit(damage * (2.0 if weak else 1.0)):
		hud.mark(false, weak)
		sounds.play("weak" if weak else "tick")

#endregion
#region shots

func _on_fired(name_: String, ways: Array[Vector3]) -> void:
	shots += 1
	sounds.play(name_)
	var eyes := player.eyes()
	if name_ == "rocket":
		var seen := _ray(eyes, eyes + ways[0] * 150.0, 3)
		var goal: Vector3 = seen.position if seen else eyes + ways[0] * 150.0
		var from := eyes + player.facing() * Vector3(0.2, -0.16, -0.5)
		if goal.distance_to(eyes) < 1.5:
			from = eyes
		bolts.add(from, from.direction_to(goal), Weapons.TABLE.rocket.speed, Weapons.TABLE.rocket.damage, Weapons.TABLE.rocket.radius, true)
		return
	var muzzle := player.weapons.muzzle()
	var broken := {} # Robots are hit by several bullets at once: together that is one hit.
	for way in ways:
		if help > 0.0 and target and off_target < 0.04 * help: # A little towards what you nearly aim at.
			way = way.slerp((target.middle() - eyes).normalized(), 0.7 * help)
		var hit := _ray(eyes, eyes + way * 200.0, 3)
		if not hit:
			effects.tracer(muzzle, eyes + way * 120.0)
			continue
		var place: Vector3 = hit.position
		effects.tracer(muzzle, place)
		if hit.collider is Robot:
			var robot: Robot = hit.collider
			var weak := place.distance_to(robot.eye()) < 0.3 * (1.6 if robot.kind == "brute" else 1.0)
			var before: Array = broken.get(robot, [0.0, false])
			broken[robot] = [before[0] + Weapons.damage_at(name_, eyes.distance_to(place)) * (2.0 if weak else 1.0), before[1] or weak]
			effects.sparks(place, hit.normal, 3 if ways.size() > 1 else 6, Color(1.0, 0.7, 0.3) * 3.0)
		else:
			_hit_wall(hit, 0.4 if ways.size() > 1 else 0.3)
	for robot: Robot in broken:
		hits += 1
		if not robot.hit(broken[robot][0]):
			hud.mark(false, broken[robot][1])
			sounds.play("weak" if broken[robot][1] else "tick")


func _hit_wall(hit: Dictionary, radius: float) -> void:
	effects.sparks(hit.position, hit.normal, 4, Color(1.0, 0.8, 0.5) * 2.0, 4.0, 0.02, 0.3)
	if hit.collider is BcBreakable:
		var pillar: BcBreakable = hit.collider
		var taken: int = pillar.get_meta(&"taken", 0) + 1 # A piece goes after a few bullets.
		pillar.set_meta(&"taken", taken % 5)
		if taken == 5:
			_break(pillar, hit.position, radius)
	elif hit.collider is StaticBody3D:
		effects.hole(hit.position, hit.normal)


func _break(pillar: BcBreakable, place: Vector3, radius: float) -> void:
	if pillar.hit(place, radius, 3.0) > 0:
		effects.sparks(place, Vector3.UP * 0.3, 12, Color(0.6, 0.57, 0.53), 3.5, 0.1, 0.8)
		sounds.play_at("break", place)


func _on_landed(place: Vector3, normal: Vector3, bolt: Dictionary, near: Object) -> void:
	if bolt.radius == 0.0:
		if near == player:
			player.hit(bolt.damage, place - bolt.way * 5.0)
			_reward -= bolt.damage * 0.01
		elif near:
			effects.sparks(place, normal, 5, Color(3.0, 0.8, 0.3), 4.0, 0.03, 0.3)
			if near is BcBreakable:
				_hit_wall({"position": place, "normal": normal, "collider": near}, 0.4)
		return
	if not near and bolt.left <= 0.0:
		return
	var middle := place + normal * 0.25
	effects.explode(middle, bolt.radius)
	sounds.play_at("explode", middle)
	if near is StaticBody3D and near is not Robot and near is not BcBreakable:
		effects.hole(place, normal, 1.5)
	for pillar in arena.pillars:
		if is_instance_valid(pillar) and not pillar.is_queued_for_deletion() and Vector2(pillar.position.x - place.x, pillar.position.z - place.z).length() < bolt.radius * 0.6:
			_break(pillar, place, bolt.radius * 0.45)
	if bolt.mine:
		for robot: Robot in robots.duplicate():
			var away := maxf(robot.middle().distance_to(middle) - 0.6, 0.0)
			if away < bolt.radius and (robot == near or not _ray(middle, robot.middle(), 1)):
				_hurt_robot(robot, bolt.damage * lerpf(1.0, 0.3, away / bolt.radius), false)
	var you := player.position + Vector3.UP * 0.9
	var far := maxf(you.distance_to(middle) - 0.5, 0.0)
	player.shake.add(clampf(0.7 - you.distance_to(middle) * 0.04, 0.0, 0.6))
	if far < bolt.radius and player.health > 0.0:
		var part: float = 1.0 - 0.7 * far / bolt.radius
		player.velocity += (middle.direction_to(you) + Vector3.UP * 0.4).normalized() * 13.0 * part
		var damage: float = bolt.damage * part * (OWN_ROCKET if bolt.mine else 1.0)
		player.hit(damage, middle)
		_reward -= damage * 0.01


func _ray(from: Vector3, to: Vector3, mask: int) -> Dictionary:
	return get_world_3d().direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, to, mask))

#endregion


func _on_floor_again(speed: float) -> void:
	if speed > 3.0:
		sounds.play("land", clampf(1.4 - speed * 0.04, 0.6, 1.2)) # Lower after a long fall.


func _on_hurt(from: Vector3) -> void:
	hud.hurt(from)
	sounds.play("hurt")
	if player.health <= 0.0 and not finished:
		_reward -= 10.0
		_finish(false)


func _finish(as_winner: bool) -> void:
	finished = true
	won = as_winner
	sounds.play("won" if won else "lost")
	@warning_ignore("integer_division")
	var time := "%d:%02d" % [int(_seconds) / 60, int(_seconds) % 60]
	say("%s\n%d points   %s   %d%% hit\nJump to play again" % ["The roofs are yours!" if won else "The robots won. Wave %d" % wave, score, time, roundi(100.0 * minf(hits, shots) / maxi(shots, 1))], 0.0)


func say(text: String, time: float) -> void:
	message.text = text
	message.show()
	_message_left = time


# Health and ammunition: a box that turns, and comes back after a while.
func _give_things(delta: float) -> void:
	for thing in things:
		thing.gone -= delta
		var node: Node3D = thing.node
		node.visible = thing.gone <= 0.0
		node.rotation.y = _seconds * 1.5
		if thing.gone > 0.0 or finished or player.position.distance_to(thing.place) > 1.4:
			continue
		if thing.kind == "health":
			if player.health >= Player.MOST:
				continue
			player.health = minf(player.health + HEALS, Player.MOST)
		else:
			player.weapons.add_spare()
		thing.gone = BACK_AFTER
		sounds.play("take")


func _make_thing(kind: String, place: Vector3) -> Node3D:
	var node := MeshInstance3D.new()
	var color := Color(0.05, 0.85, 0.3) if kind == "health" else Color(1.0, 0.55, 0.05)
	if kind == "health":
		node.mesh = Shapes.join([[Shapes.box(0.62, 0.2, 0.2), Shapes.at(0, 0, 0), Color.WHITE], [Shapes.box(0.2, 0.62, 0.2), Shapes.at(0, 0, 0), Color.WHITE]])
	else:
		node.mesh = Shapes.join([[Shapes.cone(0.02, 0.09, 0.22, 10), Shapes.at(-0.22, 0.2, 0), Color.WHITE], [Shapes.cone(0.09, 0.09, 0.4, 10), Shapes.at(-0.22, -0.12, 0), Color.WHITE], [Shapes.cone(0.02, 0.09, 0.22, 10), Shapes.at(0, 0.2, 0), Color.WHITE], [Shapes.cone(0.09, 0.09, 0.4, 10), Shapes.at(0, -0.12, 0), Color.WHITE], [Shapes.cone(0.02, 0.09, 0.22, 10), Shapes.at(0.22, 0.2, 0), Color.WHITE], [Shapes.cone(0.09, 0.09, 0.4, 10), Shapes.at(0.22, -0.12, 0), Color.WHITE]])
	node.material_override = Shapes.glow(color, 0.7)
	node.position = place + Vector3.UP * 0.9
	var light := OmniLight3D.new() # So that you find it at night.
	light.light_color = color
	light.omni_range = 9.0
	light.position.y = 0.8
	_lights.append(light)
	node.add_child(light)
	add_child(node)
	return node


func _set_time_of_day() -> void:
	sky.hour = _hour
	var dark := 1.0 - smoothstep(-0.02, 0.16, sky.to_sun().y)
	arena.light_up(dark)
	city.light_up(dark)
	for light in _lights:
		light.light_energy = dark * 1.6


#region agents

## What a player sees, in numbers. turn and up are how far to turn to aim at it, in radians: right and up are above 0.
func agent_state() -> Dictionary:
	var seen := []
	for robot in robots:
		var item := _towards(robot.middle())
		item.merge({"kind": robot.kind, "health": robot.health, "seen": robot.sees_you(), "state": robot.state})
		seen.append(item)
	seen.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.distance < b.distance)
	var coming := []
	for bolt in bolts.flying:
		if not bolt.mine:
			coming.append(_towards(bolt.place))
	var lying := []
	for thing in things:
		if thing.gone <= 0.0:
			var item := _towards(thing.place)
			item.kind = thing.kind
			lying.append(item)
	var speed := player.velocity.rotated(Vector3.UP, -player.yaw)
	return {
		"health": player.health,
		"weapon": player.weapons.held,
		"loaded": player.weapons.loaded.duplicate(),
		"spare": player.weapons.spare.duplicate(),
		"loading": player.weapons.loading > 0.0,
		"place": player.position,
		"speed": [speed.x, -speed.z], # To the right and forward, in meters per second.
		"yaw": player.yaw,
		"pitch": player.pitch,
		"on_floor": player.is_on_floor(),
		"robots": seen,
		"bolts": coming,
		"things": lying,
		"way": _way_to_nearest(),
		"room": _room(), # Meters to a wall or an edge, 8 at most: forward, to the right, back, to the left.
		"wave": wave,
		"left": robots.size() + waiting.size(),
		"score": score,
	}


func _room() -> Array[float]:
	var result: Array[float] = []
	var height := maxf(arena.height_at(player.position), 0.0)
	for side in 4:
		var way := Vector3.FORWARD.rotated(Vector3.UP, player.yaw - side * PI / 2.0)
		var far := 0.0
		while far < 8.0:
			var place := player.position + way * (far + 0.5)
			if arena.letter(arena.cell_at(place)) in ["#", "o", "="] or absf(arena.height_at(place) - height) > 0.7:
				break
			height = arena.height_at(place)
			far += 0.5
		height = maxf(arena.height_at(player.position), 0.0)
		result.append(far)
	return result


# How far to turn to walk to the nearest robot, around walls.
func _way_to_nearest() -> float:
	var nearest: Robot = null
	for robot in robots:
		if not nearest or player.position.distance_to(robot.position) < player.position.distance_to(nearest.position):
			nearest = robot
	if not nearest:
		return 0.0
	var way := arena.way(player.position, nearest.position)
	return _towards(way[0] if way else nearest.position).turn


func _towards(place: Vector3) -> Dictionary:
	var to := place - player.eyes()
	return {
		"turn": -wrapf(atan2(-to.x, -to.z) - player.yaw, -PI, PI),
		"up": atan2(to.y, Vector2(to.x, to.z).length()) - player.pitch,
		"distance": to.length(),
	}


func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward


func agent_done() -> bool:
	return finished


func agent_reset(_seed: int) -> void:
	start()


## Asked in every frame while testing; see docs/testing.md.
func agent_rules() -> Dictionary:
	var busy := robots.filter(func(robot: Robot) -> bool: return robot.state in ["aims", "shoots"]).size()
	return {
		"health is between 0 and 100": player.health >= 0.0 and player.health <= Player.MOST,
		"you are on or near the roofs": player.position.y > -16.0 and player.position.y < 60.0,
		"robots that walk stand on a roof": robots.all(func(robot: Robot) -> bool: return robot.kind == "drone" or absf(robot.position.y - arena.height_at(robot.position)) < 0.1),
		"no more robots than allowed": robots.size() <= AT_ONCE,
		"not all robots shoot at once": busy <= 2 + floori(wave / 2.0),
		"no weapon holds more than fits": Weapons.NAMES.all(func(name_: String) -> bool: return player.weapons.loaded[name_] >= 0 and player.weapons.loaded[name_] <= Weapons.TABLE[name_].fits),
	}

#endregion
