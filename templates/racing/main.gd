extends Node3D
## Three laps around an island, from the afternoon into the night. The track is in track.gd, the driving in car.gd.

const LAPS := 3
const COLORS := [Color(0.9, 0.2, 0.12), Color(0.08, 0.32, 0.75), Color(0.95, 0.72, 0.1), Color(0.1, 0.55, 0.4), Color(0.88, 0.88, 0.86), Color(0.42, 0.18, 0.58)]
const NAMES := ["You", "Ada", "Blaise", "Grace", "Alan", "Hedy"]
## Of each rival: how fast its car is, how much it dares in bends, and where it likes to drive.
const RIVALS := [[0.98, 1.0, -2.0], [0.965, 0.97, 2.5], [0.95, 0.94, 0.0], [0.935, 0.91, -3.0], [0.92, 0.87, 3.0]]
const HELP := 0.05 # Rivals far behind you get so much faster, those far ahead so much slower. 0: none of that.
## The time of day during the race: at the start, after one lap, after two, and at the finish.
const HOURS := [16.9, 18.35, 19.2, 22.5]
const SEEN := [12.0, 30.0, 50.0, 75.0, 100.0, 140.0] # So far ahead agent_state() tells the bends.

@export var rivals := 5

var cars: Array[Car] = []
var countdown := 0.0
var seconds := 0.0
var finished := false
var order: Array[Car] = [] # Who is first now.
var times := {} # Of each car that finished: its seconds.
var laps: Array[float] = [] # Your seconds of each lap.
var bumps := 0

var _drivers: Array[Driver] = []
var _looks: Array[CarLook] = []
var _reward := 0.0
var _furthest := 0.0
var _message_left := 0.0
var _beam: SpotLight3D
var _touch := false

@onready var track: Track = $Track
@onready var sky: BcSky = $Sky
@onready var view: View = $View
@onready var skids: Skids = $Skids
@onready var art: BcLook = $Look
@onready var sounds: Sounds = $Sounds
@onready var hud: Control = $Hud/Dials
@onready var place: Label = $Hud/Place
@onready var clock: Label = $Hud/Clock
@onready var message: Label = $Hud/Message


func _ready() -> void:
	add_to_group("agent")
	sky.outside = track.outside
	for i in rivals + 1:
		var car := Car.new()
		car.name = NAMES[i % NAMES.size()]
		car.road = track.road
		car.wall = Track.RAIL - 1.15
		var look := CarLook.new()
		look.car = car
		look.color = COLORS[i % COLORS.size()]
		car.add_child(look)
		_looks.append(look)
		add_child(car)
		cars.append(car)
		var driver := Driver.new()
		if i > 0:
			var kind: Array = RIVALS[(i - 1) % RIVALS.size()]
			driver.skill = kind[1]
			driver.lane = kind[2]
		_drivers.append(driver)
	_beam = SpotLight3D.new()
	_beam.position = Vector3(0, 1.9, -2.3) # Higher than the lamps are: from low down a flat road stays dark.
	_beam.rotation.x = -0.07
	_beam.spot_range = 90.0
	_beam.spot_angle = 36.0
	_beam.spot_attenuation = 0.6
	_beam.light_color = Color(1.0, 0.95, 0.85)
	cars[0].add_child(_beam)
	cars[0].bumped.connect(_on_bumped)
	cars[0].boosted.connect(func(_tier: int) -> void: sounds.play("boost"))
	view.follow(cars[0])
	_touch = DisplayServer.is_touchscreen_available()
	for buttons: Control in [$Hud/Left, $Hud/Right]:
		buttons.visible = _touch
	get_window().size_changed.connect(_fit)
	_fit()
	start()


# On a phone that is held upright, the buttons stay large and the road stays in view.
func _fit() -> void:
	var upright := get_window().size.y > get_window().size.x
	var wanted := Vector2i(680, 1200) if upright else Vector2i(1280, 720)
	if get_window().content_scale_size != wanted:
		get_window().content_scale_size = wanted
	view.keep_aspect = Camera3D.KEEP_WIDTH if upright else Camera3D.KEEP_HEIGHT


func start() -> void:
	countdown = 3.6
	seconds = 0.0
	finished = false
	times.clear()
	laps.clear()
	bumps = 0
	_reward = 0.0
	_message_left = 0.0
	skids.clear()
	# Two by two behind the line. You start last.
	for i in cars.size():
		var spot := (cars.size() - 1 if i == 0 else i - 1)
		@warning_ignore("integer_division")
		cars[i].place_at(-7.0 - spot * 5.0, 2.8 if spot % 2 else -2.8)
		cars[i].pace = 1.0
		for input: String in ["steer", "gas", "brake"]:
			cars[i].set(input, 0.0)
		cars[i].drift = false
	_furthest = cars[0].travelled
	order = cars.duplicate()
	_set_time_of_day()
	view.jump()
	_put_in_order()


func _physics_process(delta: float) -> void:
	if countdown > 0.0:
		var before := ceili(countdown - 0.6)
		countdown -= delta
		var now := ceili(countdown - 0.6)
		if now != before:
			sounds.play("ready" if now > 0 else "go")
		_say(str(now) if now > 0 else "Go!", 0.8)
	else:
		seconds += delta
	view.opening = clampf((countdown - 0.6) / 3.0, 0.0, 1.0)
	_take_input()
	for i in cars.size():
		var car := cars[i]
		if i > 0 or finished:
			_drivers[i].drive(car, cars)
		if countdown > 0.6:
			car.gas = 0.0
			car.drift = false
		if i > 0:
			car.pace = RIVALS[(i - 1) % RIVALS.size()][0] - clampf((car.travelled - cars[0].travelled) / 150.0, -1.0, 1.0) * HELP
		car.tow = _tow_of(car)
	for car in cars:
		var before := car.travelled
		car.move(delta)
		skids.mark(car)
		_count_laps(car, before)
	_keep_apart()
	_put_in_order()
	_set_time_of_day()
	sounds.follow(cars[0])
	_reward += maxf(0.0, cars[0].travelled - _furthest) * 0.01
	_furthest = maxf(_furthest, cars[0].travelled)
	_show(delta)


func _take_input() -> void:
	if Input.is_action_just_pressed("look"): # The same race as a comic, as a painting, in pixels ...
		art.next()
		_say("Look: %s" % str(BcLook.Style.find_key(art.style)).to_lower(), 1.2)
	if finished:
		if Input.is_action_just_pressed("drift") and _message_left < -2.0:
			start()
		return
	var car := cars[0]
	car.steer = Input.get_axis("steer_left", "steer_right")
	car.brake = Input.get_action_strength("brake")
	car.gas = 1.0 if _touch and car.brake == 0.0 else Input.get_action_strength("gas") # On a phone it drives by itself.
	car.drift = Input.is_action_pressed("drift")


func _count_laps(car: Car, before: float) -> void:
	var length := track.road.length()
	var lap := floori(car.travelled / length)
	if lap <= floori(before / length) or lap < 1 or times.has(car):
		return
	if car == cars[0] and lap > laps.size():
		laps.append(seconds - (0.0 if laps.is_empty() else _sum(laps)))
		if lap < LAPS:
			sounds.play("lap")
			_say("Last lap" if lap == LAPS - 1 else "Lap %d" % (lap + 1), 2.0)
	if lap == LAPS:
		times[car] = seconds
		if car == cars[0]:
			_finish()


func _finish() -> void:
	finished = true
	_put_in_order()
	var spot := order.find(cars[0]) + 1
	_reward += 10.0 * (cars.size() - spot + 1) / cars.size()
	sounds.play("finish")
	message.text = "%s\n%s   best lap %s\nDrift to race again" % [["You won!", "Second", "Third"][spot - 1] if spot < 4 else "Place %d" % spot, _clock(seconds), _clock(laps.min())]
	message.show()
	_message_left = 0.0


## A car close behind another one is pulled along.
func _tow_of(car: Car) -> float:
	for other in cars:
		var distance := _ahead(car, other)
		if other != car and distance > 4.0 and distance < 22.0 and absf(other.side - car.side) < 1.6 and other.speed > 25.0:
			return 1.0
	return 0.0


## How many meters the other one is ahead, along the road.
func _ahead(car: Car, other: Car) -> float:
	var length := track.road.length()
	return wrapf(other.along - car.along, -length / 2.0, length / 2.0)


# Cars that touch push each other aside. The one behind loses speed.
func _keep_apart() -> void:
	for i in cars.size():
		for k in range(i + 1, cars.size()):
			var a := cars[i]
			var b := cars[k]
			var apart := _ahead(a, b)
			var beside := b.side - a.side
			if absf(apart) >= Car.SIZE.z or absf(beside) >= Car.SIZE.x + 0.1:
				continue
			var aside := (Car.SIZE.x + 0.1 - absf(beside)) / 2.0
			if aside < 0.5:
				var way := 1.0 if beside > 0.0 or beside == 0.0 and i % 2 == 0 else -1.0
				for one: Array in [[a, -way], [b, way]]:
					var car: Car = one[0]
					car.position += track.road.at(car.along).basis.x * float(one[1]) * minf(aside, 0.15)
			else:
				var behind := a if apart > 0.0 else b
				var front := b if apart > 0.0 else a
				if behind.speed > front.speed:
					if behind == cars[0]:
						_on_bumped(behind.speed - front.speed)
					var both := (behind.speed + front.speed) / 2.0
					front.speed = both + 1.0
					behind.speed = both - 1.5


func _put_in_order() -> void:
	order.sort_custom(func(a: Car, b: Car) -> bool:
		if times.has(a) or times.has(b):
			return times.get(a, INF) < times.get(b, INF)
		return a.travelled > b.travelled)


func _on_bumped(strength: float) -> void:
	if strength > 1.5:
		bumps += 1
		_reward -= 0.2
		sounds.play("bump")


# The sky goes along with the race, so the last lap is in the dark.
func _set_time_of_day() -> void:
	var done := clampf(cars[0].travelled / track.road.length(), 0.0, LAPS - 0.001) * 3.0 / LAPS
	sky.hour = lerpf(HOURS[int(done)], HOURS[int(done) + 1], done - int(done))
	var dark := 1.0 - smoothstep(-0.02, 0.16, sky.to_sun().y)
	track.light_up(dark)
	for look in _looks:
		look.dark = dark
	_beam.light_energy = dark * dark * 13.0
	_beam.visible = dark > 0.01


func _say(text: String, time: float) -> void:
	message.text = text
	message.show()
	_message_left = time


func _show(delta: float) -> void:
	_message_left -= delta
	if _message_left <= 0.0 and not finished:
		message.hide()
	var spot := order.find(cars[0]) + 1
	place.text = "%d/%d" % [spot, cars.size()]
	clock.text = "Lap %d/%d   %s" % [clampi(floori(cars[0].travelled / track.road.length()) + 1, 1, LAPS), LAPS, _clock(times.get(cars[0], seconds))]
	hud.queue_redraw()


static func _clock(time: float) -> String:
	return "%d:%04.1f" % [floori(time / 60.0), fmod(time, 60.0)]


static func _sum(numbers: Array[float]) -> float:
	return numbers.reduce(func(all: float, one: float) -> float: return all + one, 0.0)


## What a player sees, in numbers. Everything to the right is above 0.
func agent_state() -> Dictionary:
	var car := cars[0]
	var bends := []
	for distance: float in SEEN:
		bends.append(snappedf(track.road.bend_at(car.along + distance) * 100.0, 0.01))
	var next := INF
	var aside := 0.0
	for other in cars:
		if other != car and _ahead(car, other) > 0.0 and _ahead(car, other) < next:
			next = _ahead(car, other)
			aside = other.side
	return {
		"speed": car.speed, # Meters per second.
		"side": car.side / (Track.WIDTH / 2.0), # -1 and 1 are the edges of the road.
		"angle": car.angle(), # Radians between the road and the way the car goes.
		"bends": bends, # 100 / radius of the bend at 12, 30, 50, 75, 100 and 140 meters ahead.
		"drift": car.drifting,
		"tier": car.tier(), # The boost that letting go would give.
		"car_ahead": [next, aside / (Track.WIDTH / 2.0)] if next < 60.0 else [],
		"travelled": car.travelled,
		"lap": laps.size() + 1,
		"place": order.find(car) + 1,
		"countdown": maxf(0.0, countdown - 0.6),
	}


func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward


func agent_done() -> bool:
	return finished


func agent_reset(_seed: int) -> void:
	start()


## What a player would hold now, by the numbers of agent_state() alone. With this the game can play itself: docs/playing.md.
func agent_play() -> Array:
	var state := agent_state()
	var bends: Array = state.bends
	var held := []
	var steer: float = -state.angle * 3.0 - state.side * 0.7 + bends[0] * state.speed * 0.012
	if absf(steer) > 0.12:
		held.append("steer_right" if steer > 0.0 else "steer_left")
	var allowed := INF
	for i in bends.size():
		if absf(bends[i]) > 0.3:
			var distance: float = SEEN[i]
			allowed = minf(allowed, sqrt(pow(Car.speed_for(100.0 / absf(bends[i])) * 0.92, 2.0) + 36.0 * distance))
	held.append("gas" if state.speed < allowed else "brake")
	return held


## Asked in every frame while testing; see docs/testing.md.
func agent_rules() -> Dictionary:
	return {
		"every car is between the rails": cars.all(func(car: Car) -> bool: return absf(car.side) < Track.RAIL),
		"no car is below the road": cars.all(func(car: Car) -> bool: return car.position.y > track.road.at(car.along, car.side).origin.y - 0.3),
		"no car is faster than a boost makes it": cars.all(func(car: Car) -> bool: return car.speed < Car.TOP * 1.1 + Car.BOOST_TOP),
	}
