extends CharacterBody2D
## A cat that runs and jumps. The numbers below are what makes it feel good; docs/platform-games.md says what each one does.

signal jumped
signal landed(speed: float)

const RUN := 180.0 # Pixels per second. A tile is 16.
const FASTER := 2000.0
const SLOWER := 1600.0
const IN_AIR := 0.65 # Of the two above.
const JUMP := 215.0
const JUMP_TIME := 0.2 # So long a held button keeps pushing up. A tap gives a small jump.
const JUMP_FORWARD := 40.0
const GRAVITY := 1800.0
const TOP := 80.0 # Slower than this with the button held, there is half the gravity: time to aim at the top.
const FALL := 320.0
const LATE := 0.1 # So long after an edge a jump still counts.
const EARLY := 0.1 # And so long before the ground.
const CORNER := 7 # Pixels to slip aside, when only a corner of the head hits something.
const BOUNCE := 230.0

var active := true
var facing := 1.0

var _since_ground := INF
var _since_press := INF
var _rising := 0.0 # Seconds that the button may still push.
var _steps := 0.0
var _squash := Vector2.ONE

@onready var look: Node2D = $Look


func _ready() -> void:
	look.draw.connect(_draw_cat)


func place_at(feet: Vector2) -> void:
	position = feet - Vector2(0, 10)
	velocity = Vector2.ZERO
	_since_ground = INF
	_since_press = INF
	_rising = 0.0
	_squash = Vector2.ONE
	reset_physics_interpolation()


## Up again, from an enemy.
func bounce() -> void:
	velocity.y = -BOUNCE
	_rising = JUMP_TIME * 0.5 if Input.is_action_pressed("jump") else 0.0
	_squash = Vector2(0.75, 1.3)


func _physics_process(delta: float) -> void:
	var way := Input.get_axis("move_left", "move_right") if active else 0.0
	var holds := active and Input.is_action_pressed("jump")
	_since_press = 0.0 if active and Input.is_action_just_pressed("jump") else _since_press + delta
	_since_ground = 0.0 if is_on_floor() else _since_ground + delta

	var change := FASTER if way != 0.0 and signf(way) != -signf(velocity.x) and absf(velocity.x) <= RUN else SLOWER
	velocity.x = move_toward(velocity.x, way * RUN, change * (1.0 if is_on_floor() else IN_AIR) * delta)
	velocity.y = move_toward(velocity.y, FALL, GRAVITY * (0.5 if holds and absf(velocity.y) < TOP else 1.0) * delta)

	if _since_press <= EARLY and _since_ground <= LATE:
		_since_press = INF
		_since_ground = INF
		_rising = JUMP_TIME
		velocity.x += JUMP_FORWARD * way
		_squash = Vector2(0.7, 1.35)
		jumped.emit()
	if _rising > 0.0:
		velocity.y = -JUMP
		_rising = _rising - delta if holds else 0.0

	set_collision_mask_value(2, not (active and Input.is_action_pressed("move_down")))
	_slip_past_corner(delta)
	var in_air := not is_on_floor()
	var speed := velocity.y
	move_and_slide()
	if is_on_ceiling():
		_rising = 0.0
	if in_air and is_on_floor():
		_squash = Vector2(1.3, 0.7)
		landed.emit(speed)
	_animate(delta)


func _slip_past_corner(delta: float) -> void:
	var up := Vector2(0, velocity.y * delta)
	if velocity.y >= 0.0 or not test_move(transform, up):
		return
	for distance in range(1, CORNER + 1):
		for side: float in [1.0, -1.0]:
			var aside := Vector2(distance * side, 0)
			if velocity.x * side >= 0.0 and not test_move(transform, aside) and not test_move(transform.translated(aside), up):
				position += aside
				return


func _animate(delta: float) -> void:
	if absf(velocity.x) > 5.0:
		facing = signf(velocity.x)
	_steps += absf(velocity.x) * delta * 0.12
	_squash = _squash.lerp(Vector2.ONE, 1.0 - exp(-12.0 * delta))
	look.scale = _squash * Vector2(facing, 1.0)
	look.queue_redraw()


# Its feet are at (0, 0) and it looks to the right.
func _draw_cat() -> void:
	var fur := Color("ef8a3c")
	var dark := Color("c2612a")
	var cream := Color("ffe3bd")
	var night := Color("2a1f3d")
	var runs := is_on_floor() and absf(velocity.x) > 20.0
	var swing := sin(_steps) * 4.0 if runs else 0.0
	var bob := absf(cos(_steps)) * 1.5 if runs else 0.0
	if not is_on_floor():
		swing = 4.0
	var tail := Vector2(-6, -6 - bob)
	var lift := clampf(velocity.y * 0.03, -7.0, 7.0)
	look.draw_polyline([tail, tail + Vector2(-5, -1 - lift * 0.4), tail + Vector2(-8, -6 - lift), tail + Vector2(-6, -10 - lift)], dark, 3.0, true)
	for leg: Array in [[-4.0, swing], [4.0, -swing], [-2.0, -swing], [5.5, swing]]:
		look.draw_line(Vector2(leg[0], -5 - bob), Vector2(leg[0] + leg[1], -0.5), dark, 3.0)
	look.draw_circle(Vector2(-3, -7 - bob), 5.0, fur, true, -1.0, true)
	look.draw_circle(Vector2(3, -7 - bob), 5.0, fur, true, -1.0, true)
	var head := Vector2(4, -14 - bob)
	look.draw_colored_polygon([head + Vector2(-6, -2), head + Vector2(-5, -9), head + Vector2(0, -5)], fur)
	look.draw_colored_polygon([head + Vector2(1, -5), head + Vector2(6, -9), head + Vector2(6, -2)], fur)
	look.draw_circle(head, 6.0, fur, true, -1.0, true)
	look.draw_circle(head + Vector2(3, 2.5), 2.8, cream, true, -1.0, true)
	look.draw_rect(Rect2(head + Vector2(0, -2), Vector2(1.8, 3)), night)
	look.draw_rect(Rect2(head + Vector2(4, -2), Vector2(1.8, 3)), night)
	look.draw_rect(Rect2(head + Vector2(3, 1.2), Vector2(1.6, 1.2)), Color("e0566f"))
