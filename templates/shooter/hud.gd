class_name Hud
extends Control
## Everything on the screen over the game, and what comes in from the mouse and from fingers.
## It goes on while the game stands still, because it is also what stops it.

const HITS := 0.18 # Seconds that the cross for a hit is there.
const REACH := 70.0 # So far the finger on the left moves from where it was put down to run at full speed.
const RADAR := 62.0
const RADAR_METERS := 38.0

var touch := false

var _mark := 0.0
var _mark_color := Color.WHITE
var _hurts: Array[Array] = [] # Where hits came from: [place, seconds left].
var _stick := -1 # The finger that runs, and where it was put down.
var _stick_from := Vector2.ZERO
var _stick_now := Vector2.ZERO
var _look := -1 # The finger that looks around.
var _had_mouse := false
var _shown_health := 100.0

@onready var main: Node3D = owner
@onready var player: Player = $"../../Player"
@onready var health: Label = $"../Health"
@onready var ammo: Label = $"../Ammo"
@onready var wave: Label = $"../Wave"
@onready var points: Label = $"../Points"
@onready var paused: Label = $"../Paused"
@onready var buttons: Control = $"../Buttons"


func _ready() -> void:
	_use_touch(DisplayServer.is_touchscreen_available())
	get_window().size_changed.connect(_fit)
	_fit()
	if not touch and not OS.has_feature("web"): # A web page may only take the mouse after a click.
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif OS.has_feature("web"):
		_pause(true, "Click to play" if not touch else "Touch to play")


# On a phone that is held upright, buttons and texts stay large.
func _fit() -> void:
	var upright := get_window().size.y > get_window().size.x
	var wanted := Vector2i(680, 1200) if upright else Vector2i(1280, 720)
	if get_window().content_scale_size != wanted:
		get_window().content_scale_size = wanted
	player.camera.keep_aspect = Camera3D.KEEP_HEIGHT


func _use_touch(on: bool) -> void:
	touch = on
	buttons.visible = on


## You hit something. ended: it is broken.
func mark(ended: bool, weak: bool) -> void:
	_mark = HITS * (1.8 if ended else 1.0)
	_mark_color = Color(1.0, 0.25, 0.15) if ended else Color(1.0, 0.8, 0.2) if weak else Color.WHITE


func hurt(from: Vector3) -> void:
	_hurts.append([from, 1.0])


#region input

func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		main.help = 0.0
		if not get_tree().paused:
			player.turn(event.screen_relative * player.mouse * lerpf(1.0, 0.62, player.weapons.aiming))
	elif event is InputEventJoypadMotion and absf(event.axis_value) > 0.4:
		main.help = 0.6
	elif event is InputEventScreenTouch:
		_finger(event)
	elif event is InputEventScreenDrag:
		if event.index == _stick:
			_stick_now = event.position
		elif event.index == _look and not get_tree().paused:
			# Slower near a robot, and a quick swipe turns further than a slow one of the same length.
			var slow := clampf(1.4 - main.off_target / 0.09, 0.0, 1.0)
			var fast := clampf(event.velocity.length() / 1400.0, 0.0, 1.0)
			player.turn(event.relative * 0.0048 * lerpf(1.0, 1.7, fast) * lerpf(1.0, 0.5, slow))
	elif event is InputEventMouseButton and event.pressed and not touch and Input.mouse_mode != Input.MOUSE_MODE_CAPTURED and DisplayServer.get_name() != "headless":
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
		_pause(false)
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("pause") and not event.is_echo():
		_pause(not get_tree().paused)
		if not touch:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE if get_tree().paused else Input.MOUSE_MODE_CAPTURED


func _finger(event: InputEventScreenTouch) -> void:
	if not touch:
		_use_touch(true)
	main.help = 1.0
	if not event.pressed:
		if event.index == _stick:
			_stick = -1
		elif event.index == _look:
			_look = -1
		return
	if get_tree().paused:
		_pause(false)
		return
	for button: TouchScreenButton in buttons.find_children("*", "TouchScreenButton"):
		if button.is_visible_in_tree() and Rect2(button.global_position, button.texture_normal.get_size() * button.global_scale).has_point(event.position):
			return
	if event.position.x < size.x * 0.45 and _stick < 0:
		_stick = event.index
		_stick_from = event.position
		_stick_now = event.position
	elif _look < 0:
		_look = event.index


func _pause(on: bool, text := "Paused\nClick to go on") -> void:
	get_tree().paused = on
	paused.text = text if not touch else text.replace("Click", "Touch")
	paused.visible = on


func _exit_tree() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

#endregion
#region drawing

func _process(delta: float) -> void:
	var has_mouse := Input.mouse_mode == Input.MOUSE_MODE_CAPTURED
	if _had_mouse and not has_mouse and not get_tree().paused and not touch: # Escape in a browser gives the mouse back.
		_pause(true)
	_had_mouse = has_mouse
	player.touch_move = ((_stick_now - _stick_from) / REACH).limit_length(1.0) if _stick >= 0 else Vector2.ZERO
	_mark -= delta
	for i in range(_hurts.size() - 1, -1, -1):
		_hurts[i][1] -= delta
		if _hurts[i][1] <= 0.0:
			_hurts.remove_at(i)
	_shown_health = move_toward(_shown_health, player.health, delta * 60.0)
	var weapons := player.weapons
	health.text = str(ceili(player.health))
	var spare: float = weapons.spare[weapons.held]
	ammo.text = "%d" % weapons.loaded[weapons.held] + ("" if is_inf(spare) else " / %d" % int(spare))
	wave.text = "Wave %d/%d   %d left" % [main.wave, main.WAVES.size(), main.robots.size() + main.waiting.size()]
	points.text = str(main.score) + ("   x%d" % main.streak if main.streak > 1 else "")
	queue_redraw()


func _draw() -> void:
	var middle := size / 2.0
	var weapons := player.weapons
	# Red at the edges when you were hit or have little left.
	var red := maxf(0.35 - player.since_hit * 0.9, 0.0) + (0.22 if player.health < 30.0 else 0.0)
	if red > 0.0:
		for i in 5:
			draw_rect(Rect2(Vector2.ZERO, size).grow(-i * 14.0 - 7.0), Color(1.0, 0.08, 0.03, red * (1.0 - i / 5.0)), false, 14.0)
	if player.health > 0.0:
		# The gap of the cross is as wide as the bullets go.
		var degrees := weapons.spread(clampf(player.velocity.length() / Player.SPEED, 0.0, 1.0))
		var gap := maxf(tan(deg_to_rad(degrees)) / tan(deg_to_rad(player.camera.fov / 2.0)) * size.y / 2.0, 4.0)
		var color := Color(1.0, 0.35, 0.25) if main.target and main.off_target < 0.01 else Color.WHITE
		if weapons.held == "scatter":
			draw_arc(middle, gap, 0, TAU, 40, Color(0, 0, 0, 0.4), 4.0, true)
			draw_arc(middle, gap, 0, TAU, 40, color, 2.0, true)
		for way: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
			if weapons.held != "scatter":
				draw_line(middle + way * (gap - 1.0), middle + way * (gap + 9.0), Color(0, 0, 0, 0.4), 4.0)
				draw_line(middle + way * gap, middle + way * (gap + 8.0), color, 2.0)
		draw_circle(middle, 1.6, color)
		if weapons.loading > 0.0:
			draw_arc(middle, 26.0, -PI / 2.0, -PI / 2.0 + TAU * (1.0 - weapons.loading / float(Weapons.TABLE[weapons.held].load)), 40, Color(1, 1, 1, 0.8), 3.0, true)
	if _mark > 0.0:
		for way: Vector2 in [Vector2(1, 1), Vector2(-1, 1), Vector2(1, -1), Vector2(-1, -1)]:
			draw_line(middle + way * 9.0, middle + way * 17.0, _mark_color, 3.0, true)
	for hit: Array in _hurts:
		var to: Vector3 = hit[0] - player.position
		var angle := -PI / 2.0 - wrapf(atan2(-to.x, -to.z) - player.yaw, -PI, PI)
		draw_arc(middle, 120.0, angle - 0.28, angle + 0.28, 16, Color(1.0, 0.15, 0.08, hit[1]), 9.0, true)
	_bar(Rect2(26, size.y - 40, 220, 10), _shown_health / Player.MOST, Color(1.0, 0.3, 0.2) if player.health < 30.0 else Color(0.35, 0.95, 1.0))
	_bar(Rect2(size.x - 246, size.y - 40, 220, 10), float(weapons.loaded[weapons.held]) / Weapons.TABLE[weapons.held].fits, Color(1.0, 0.75, 0.3))
	_draw_radar(Vector2(size.x - RADAR - 24.0, RADAR + 24.0))
	if touch:
		var from := _stick_from if _stick >= 0 else Vector2(130.0, size.y - 200.0)
		draw_arc(from, REACH, 0, TAU, 48, Color(1, 1, 1, 0.25), 3.0, true)
		draw_circle(from + ((_stick_now - _stick_from).limit_length(REACH) if _stick >= 0 else Vector2.ZERO), 30.0, Color(1, 1, 1, 0.3))


func _bar(where: Rect2, part: float, color: Color) -> void:
	draw_rect(where.grow(2.0), Color(0, 0, 0, 0.45))
	draw_rect(Rect2(where.position, Vector2(where.size.x * clampf(part, 0.0, 1.0), where.size.y)), color)


# Robots around you, seen from above. Ahead is up.
func _draw_radar(middle: Vector2) -> void:
	draw_circle(middle, RADAR, Color(0, 0.02, 0.05, 0.42))
	draw_arc(middle, RADAR, 0, TAU, 48, Color(0.35, 0.95, 1.0, 0.5), 2.0, true)
	draw_colored_polygon(PackedVector2Array([middle + Vector2(0, -7), middle + Vector2(5, 5), middle + Vector2(-5, 5)]), Color.WHITE)
	for robot: Robot in main.robots:
		var to := (robot.position - player.position).rotated(Vector3.UP, -player.yaw)
		var at := Vector2(to.x, to.z) / RADAR_METERS * RADAR
		draw_circle(middle + at.limit_length(RADAR - 4.0), 6.0 if robot.kind == "brute" else 4.0, Color(1.0, 0.3, 0.15) if robot.state != "aims" else Color(1.0, 0.9, 0.4))

#endregion
