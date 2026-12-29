extends Node2D
## A cat on a boulder, chased downhill by an avalanche. One button: hold it to be heavy, let go to jump.

enum { WAITING, ROLLING, CAUGHT }

const SIZE := 26.0
const LIGHT := 620.0
const HEAVY := 2100.0
const SLOWEST := 150.0
const JUMP := 380.0
## A jump still counts this long after leaving the ground, in seconds. Fingers are never exactly on time.
const LATE := 0.12
const METER := 50.0

var state := WAITING
var hills: Hills
var at := Vector2.ZERO
var speed := Vector2.ZERO
var on_ground := true
var turned := 0.0
var snow := -700.0
var fish: Array[Vector2] = []
var eaten := 0
var smooth := 0
var best := 0
var time := 0.0
var rolled := 0.0

var _air := 0.0
var _held := false
var _jumped := false
var _reward := 0.0
var _fish_until := 0.0
var _random := RandomNumberGenerator.new()
var _course := 1

@onready var view: Node2D = $View
@onready var sounds: Node = $Sounds
@onready var distance_label: Label = $Hud/Distance
@onready var best_label: Label = $Hud/Best
@onready var title: Label = $Hud/Title
@onready var hint: Label = $Hud/Hint


func _ready() -> void:
	add_to_group("agent")
	var saved := ConfigFile.new()
	if saved.load("user://best.cfg") == OK:
		best = int(saved.get_value("game", "best", 0))
	get_window().size_changed.connect(_fit)
	_fit()
	start(_course)


## On a phone held upright the screen is counted as half as wide, so the words stay large enough to read.
func _fit() -> void:
	var window := get_window()
	window.content_scale_size = Vector2i(480 if window.size.x < window.size.y else 960, 540)


func start(course: int) -> void:
	_course = course
	hills = Hills.new(course)
	_random.seed = course
	state = WAITING
	at = Vector2(0.0, hills.y(0.0) - SIZE)
	speed = Vector2(260.0, 0.0)
	on_ground = true
	turned = 0.0
	snow = -700.0
	fish.clear()
	_fish_until = 500.0
	eaten = 0
	smooth = 0
	time = 0.0
	rolled = 0.0
	_air = 0.0
	_held = false
	_jumped = false
	_reward = 0.0
	title.text = "Boulder, cat, downhill"
	hint.text = "Hold to roll down. Let go to jump.\nSpace, mouse or finger"
	view.begin()
	_show()


func points() -> int:
	return int(at.x / METER) + eaten * 5 + smooth * 10


func _physics_process(delta: float) -> void:
	time += delta
	match state:
		WAITING:
			if Input.is_action_just_pressed("dive"):
				state = ROLLING
				title.text = ""
				hint.text = ""
		ROLLING:
			_roll(delta, Input.is_action_pressed("dive"))
		CAUGHT:
			if time > 0.7 and Input.is_action_just_pressed("dive"):
				start(_course + 1)
				state = ROLLING
				title.text = ""
				hint.text = ""


func _roll(delta: float, heavy: bool) -> void:
	var before := at.x
	if _held and not heavy and _air <= LATE and not _jumped:
		_jump()
	_held = heavy
	speed.y += (HEAVY if heavy else LIGHT) * delta
	speed *= 1.0 - (0.05 if on_ground else 0.02) * delta
	at += speed * delta

	var ground := hills.y(at.x) - SIZE
	if at.y >= ground:
		var along := hills.along(at.x)
		var kept := speed.dot(along)
		if _air > 0.35:
			_land(kept / maxf(speed.length(), 1.0), along.y > 0.15)
		if _jumped:
			# A jump costs some speed when it lands badly, but not all of it: jumping has to stay fun.
			kept = lerpf(kept, speed.length(), 0.5)
		at.y = ground
		speed = along * maxf(kept, SLOWEST)
		on_ground = true
		_jumped = false
		_air = 0.0
	else:
		on_ground = false
		_air += delta
	turned += (at.x - before) / SIZE

	# The avalanche gets faster, and never falls so far behind that it is no longer a threat.
	rolled += delta
	snow = maxf(snow + (330.0 + 8.0 * rolled) * delta, at.x - 1500.0)

	_reward += (at.x - before) / METER
	_place_fish()
	for i in range(fish.size() - 1, -1, -1):
		if fish[i].distance_to(at - Vector2(0.0, 24.0)) < SIZE + 34.0:
			view.crumbs(fish[i], Color("f2f0eb"), 8)
			fish.remove_at(i)
			eaten += 1
			_reward += 5.0
			sounds.play("fish")
		elif fish[i].x < at.x - 900.0:
			fish.remove_at(i)
	if snow >= at.x:
		_caught()
	_show()


func _jump() -> void:
	_jumped = true
	speed.y = minf(speed.y, 0.0) - JUMP
	view.crumbs(at + Vector2(0.0, SIZE), Color("f2f0eb"), 5)
	sounds.play("jump")


func _land(straight: float, downhill: bool) -> void:
	view.crumbs(at + Vector2(0.0, SIZE), Color("d9572b"), 6)
	if straight > 0.965 and downhill:
		smooth += 1
		_reward += 10.0
		speed *= 1.06
		view.say("Purr! +10", at)
		sounds.play("smooth")
	else:
		sounds.play("land")


func _caught() -> void:
	state = CAUGHT
	time = 0.0
	sounds.play("caught")
	var record := points() > best
	if record:
		best = points()
		var saved := ConfigFile.new()
		saved.set_value("game", "best", best)
		saved.save("user://best.cfg")
	title.text = "%d points%s" % [points(), ", your best!" if record else ""]
	hint.text = "%d m, %d fish, %d smooth landings\nPress to go again" % [int(at.x / METER), eaten, smooth]


## Fish hang above the tops of the hills, in short rows, so a good jump takes them all.
func _place_fish() -> void:
	while _fish_until < at.x + 2400.0:
		_fish_until += _random.randf_range(500.0, 1100.0)
		var height := _random.randf_range(40.0, 130.0)
		for i in 3:
			var x := _fish_until + i * 62.0
			fish.append(Vector2(x, hills.y(_fish_until + 62.0) - SIZE - height - (14.0 if i == 1 else 0.0)))
			fish[-1].y = minf(fish[-1].y, hills.y(x) - SIZE - 12.0)


func _show() -> void:
	distance_label.text = str(points())
	best_label.text = "Best %d" % best if best > 0 else ""


func agent_state() -> Dictionary:
	return {
		"rolling": state == ROLLING, "points": points(), "meters": int(at.x / METER), "speed": speed, "on_ground": on_ground,
		"height": hills.y(at.x) - SIZE - at.y, "slope": hills.slope(at.x), "slope_ahead": hills.slope(at.x + speed.x * 0.3),
		"snow_behind": at.x - snow, "fish": eaten, "smooth": smooth,
	}


func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward


func agent_done() -> bool:
	return state == CAUGHT


func agent_reset(number: int) -> void:
	start(number)
