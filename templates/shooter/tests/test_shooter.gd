extends RefCounted


# The game without robots, with you at a place.
func empty(t, place := Vector3(-2, 0, 14)) -> Node:
	var main: Node = await t.scene("res://main.tscn")
	main.waiting.clear()
	main.between = 1e9
	main.player.place_at(place)
	await t.frames(5)
	return main


# One robot that stands still, straight ahead.
func with_robot(t, kind: String, distance := 8.0) -> Array:
	var main: Node = await empty(t)
	main.between = 0.0
	main.waiting.assign([kind])
	await t.frames(1)
	var robot: Robot = main.robots[0]
	robot.position = main.player.position + Vector3(0, 0.0 if kind != "drone" else 1.6, -distance)
	robot.set_physics_process(false)
	robot.state = "hides"
	robot._seconds = 1e9
	robot.goal = robot.position
	robot._path = PackedVector3Array()
	await t.frames(1)
	return [main, robot]


func test_every_place_can_be_reached(t) -> void:
	var main: Node = await empty(t)
	var arena: Arena = main.arena
	t.ok(arena.entrances.size() >= 4, "too few entrances")
	for row: String in Arena.MAP:
		t.eq(row.length(), Arena.MAP[0].length(), "all rows are as long")
	for from in arena.entrances:
		t.ok(not arena.way(from, arena.start).is_empty(), "no way from the entrance at %s to you" % from)
	for thing in main.things:
		t.ok(not arena.way(arena.start, thing.place).is_empty(), "no way to what lies at %s" % thing.place)


# The first two waves, and then the hardest one.
func test_it_can_be_won_from_numbers_alone(t) -> void:
	for wave: int in [1, 5]:
		var main: Node = await t.scene("res://main.tscn")
		main.wave = wave - 1
		main._next_wave()
		var bot := Bot.new()
		var frames := 0
		while not main.agent_done() and main.wave < wave + 2 and frames < 60 * 90:
			await t.step({"frames": 1, "actions": bot.play(main.agent_state())})
			frames += 1
		t.ok(main.won or main.wave == wave + 2, "stopped in wave %d after %.0f s with %d health and %d robots left" % [main.wave, frames / 60.0, main.player.health, main.robots.size() + main.waiting.size()])
		t.ok(main.agent_reward() > 5.0)
		main.queue_free()
		await t.frames(1)


func test_how_long_a_robot_takes(t) -> void:
	# The weapons are for different moments: none of them is the best at everything.
	var walker: float = Robot.KINDS.walker.health
	var brute: float = Robot.KINDS.brute.health
	t.near(Weapons.time_to_kill("rifle", walker, 15.0), 0.5, 0.25)
	t.near(Weapons.time_to_kill("scatter", walker, 5.0), 0.0, 0.1)
	t.ok(Weapons.time_to_kill("scatter", walker, 30.0) > Weapons.time_to_kill("rifle", walker, 30.0), "far away the rifle is better")
	t.ok(Weapons.time_to_kill("rocket", brute) < Weapons.time_to_kill("rifle", brute, 15.0), "against a brute the rocket is better")
	t.ok(Weapons.time_to_kill("rifle", brute, 15.0) < 5.0, "a brute takes no longer than this")


func test_moving(t) -> void:
	var main: Node = await empty(t)
	var player: Player = main.player
	await t.frames(12, ["move_right"])
	t.near(player.velocity.x, Player.SPEED, 0.1, "it runs at once")
	await t.frames(10)
	t.near(player.velocity.length(), 0.0, 0.1, "and stands at once")
	var from := player.position.y
	var highest := 0.0
	await t.step({"frames": 1, "actions": ["jump"]})
	for i in 60:
		await t.frames(1)
		highest = maxf(highest, player.position.y - from)
	t.ok(highest > Arena.COVER + 0.1, "a jump reaches the low walls: %.2f m" % highest)
	t.ok(highest < Arena.LEVEL, "but not the next floor")
	player.place_at(Vector3(-10, 0, 14))
	await t.frames(3)
	var before := player.position
	await t.frames(12, ["dash", "move_right"])
	t.ok(before.distance_to(player.position) > 2.8, "a dash goes %.1f m" % before.distance_to(player.position))


func test_a_pad_throws_you_up(t) -> void:
	var main: Node = await empty(t)
	var player: Player = main.player
	player.place_at(main.arena.pads[0] + Vector3(0, 0, 0.5))
	var highest := 0.0
	for i in 50:
		await t.frames(1)
		highest = maxf(highest, player.position.y)
	t.ok(highest > 2.0 * Arena.LEVEL, "to the highest floor: %.1f m" % highest)


func test_turning_with_a_stick(t) -> void:
	var main: Node = await empty(t)
	var player: Player = main.player
	await t.frames(30, {"look_right": 1.0})
	t.near(player.yaw, -Player.TURN * 0.5, 0.15)
	var before := player.yaw
	await t.frames(30, {"look_left": 0.4})
	t.near(player.yaw - before, Player.TURN * 0.5 * 0.1, 0.05, "a little to the side is for aiming")


func test_shooting(t) -> void:
	var both := await with_robot(t, "walker")
	var main: Node = both[0]
	var robot: Robot = both[1]
	var full := robot.health
	await t.frames(20, ["fire"])
	t.ok(main.shots > 1 and main.player.weapons.loaded.rifle == 30 - main.shots)
	t.ok(robot.health < full, "a shot straight ahead hits")
	# The eye is its weak place.
	robot.health = 1000.0
	main.player.pitch = atan2(robot.eye().y - main.player.eyes().y, 8.0)
	main.player.weapons.heat = 0.0
	await t.frames(12)
	main.hits = 0
	await t.step({"frames": 1, "actions": ["fire"]})
	await t.frames(2)
	t.near(1000.0 - robot.health, 2.0 * Weapons.TABLE.rifle.damage, 0.1, "twice as much in the eye")
	main.player.weapons.loaded.rifle = 1
	await t.frames(8, ["fire"])
	t.ok(main.player.weapons.loading > 0.0, "an empty weapon is loaded by itself")
	await t.frames(100)
	t.eq(main.player.weapons.loaded.rifle, 30)


func test_a_rocket(t) -> void:
	var main: Node = await empty(t)
	var pillar: BcBreakable = main.arena.pillars[0]
	for other: BcBreakable in main.arena.pillars:
		if other.position.distance_to(main.player.position) < pillar.position.distance_to(main.player.position):
			pillar = other
	var player: Player = main.player
	player.yaw = atan2(-(pillar.position.x - player.position.x), -(pillar.position.z - player.position.z))
	var before := pillar.left()
	await t.frames(20, ["rocket"])
	await t.step({"frames": 1, "actions": ["fire"]})
	await t.frames(60)
	t.ok(not is_instance_valid(pillar) or pillar.left() < before, "it takes a piece out of a pillar")
	# Shot at the floor it throws you up, and costs health.
	player.pitch = -1.5
	await t.frames(40)
	await t.step({"frames": 1, "actions": ["fire", "jump"]})
	var highest := 0.0
	for i in 40:
		await t.frames(1)
		highest = maxf(highest, player.position.y)
	t.ok(highest > 2.2, "a jump on a rocket: %.1f m" % highest)
	t.ok(player.health < 100.0 and player.health > 50.0)


func test_robots_see_and_hide(t) -> void:
	var both := await with_robot(t, "walker", 10.0)
	var main: Node = both[0]
	var robot: Robot = both[1]
	robot._go(true)
	var frames := 0
	while main.bolts.flying.is_empty() and frames < 900:
		await t.frames(1)
		frames += 1
		if robot.state == "aims":
			t.ok(robot.sees_you(), "it only aims at what it sees")
	t.ok(frames < 900, "it never shoots")
	t.ok(frames > 60 * Robot.KINDS.walker.aims, "you can see it coming")
	await t.frames(60 * 2)
	t.ok(main.robots.has(robot))


func test_off_the_roofs(t) -> void:
	var main: Node = await empty(t)
	main.player.position = Vector3(40, -5, 0)
	await t.frames(90)
	t.near(main.player.health, 70.0, 0.1)
	t.ok(main.arena.height_at(main.player.position) > -1.0, "you are back on a roof")


func test_what_lies_there(t) -> void:
	var main: Node = await empty(t)
	var health: Dictionary = main.things.filter(func(thing: Dictionary) -> bool: return thing.kind == "health")[0]
	main.player.position = health.place
	await t.frames(5)
	t.ok(health.gone <= 0.0, "nobody takes health without needing it")
	main.player.health = 30.0
	await t.frames(5)
	t.near(main.player.health, 80.0, 1.0)
	t.ok(health.gone > 0.0 and not health.node.visible)


func test_the_end_and_again(t) -> void:
	var main: Node = await empty(t)
	main.player.hit(200.0, Vector3.ZERO)
	await t.frames(2)
	t.ok(main.agent_done() and not main.won)
	t.ok(main.message.text.begins_with("The robots won"))
	t.ok(main.agent_reward() < -5.0)
	await t.frames(90)
	await t.frames(3, ["jump"])
	t.ok(not main.agent_done() and main.wave == 1 and main.player.health == 100.0, "a new game")
	await t.layout()
