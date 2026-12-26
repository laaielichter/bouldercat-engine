extends Node2D
## A pole on a cart. The classic first exercise for a learning agent: keep the pole up by pushing the cart left and right.
##
## Without a policy a player or an agent plays. "./bouldercat train" makes res://policy.json, and with that file a small
## network plays by itself, inside the game, without Python.

const POLICY := "res://policy.json"
const GRAVITY := 9.8
const CART_MASS := 1.0
const POLE_MASS := 0.1
const HALF_LENGTH := 0.5
const FORCE := 10.0
const LONGEST := 500 # Steps in one attempt.
const PIXELS := 120.0 # Per meter.

var x := 0.0
var speed := 0.0
var angle := 0.0 # Radians, 0 is upright.
var spin := 0.0
var steps := 0
var policy: BcMlp
var _reward := 0.0

@onready var cart: Node2D = $Cart
@onready var pole: Node2D = $Cart/Pole
@onready var info: Label = $Hud/Info


func _ready() -> void:
	add_to_group("agent")
	if FileAccess.file_exists(POLICY) and not OS.has_environment("BOULDERCAT_TRAINING"):
		policy = BcMlp.load_file(POLICY)
	start()


func start() -> void:
	x = randf_range(-0.05, 0.05)
	speed = randf_range(-0.05, 0.05)
	angle = randf_range(-0.05, 0.05)
	spin = randf_range(-0.05, 0.05)
	steps = 0
	_reward = 0.0


func _physics_process(delta: float) -> void:
	if agent_done():
		if policy:
			start()
		return
	var push := Input.get_axis("move_left", "move_right")
	if policy:
		push = clampf(policy.run(PackedFloat32Array([x, speed, angle, spin]))[0], -1.0, 1.0)
	var mass := CART_MASS + POLE_MASS
	var inner := (push * FORCE + POLE_MASS * HALF_LENGTH * spin * spin * sin(angle)) / mass
	var turning := (GRAVITY * sin(angle) - cos(angle) * inner) / (HALF_LENGTH * (4.0 / 3.0 - POLE_MASS * cos(angle) ** 2 / mass))
	var pushing := inner - POLE_MASS * HALF_LENGTH * turning * cos(angle) / mass
	x += speed * delta
	speed += pushing * delta
	angle += spin * delta
	spin += turning * delta
	steps += 1
	_reward += 1.0
	cart.position.x = 320.0 + x * PIXELS
	pole.rotation = angle
	info.text = "%d steps%s" % [steps, ", played by policy.json" if policy else ""]


func agent_state() -> Dictionary:
	return {"x": x, "speed": speed, "angle": angle, "spin": spin}


func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward


func agent_done() -> bool:
	return absf(x) > 2.4 or absf(angle) > 0.21 or steps >= LONGEST


func agent_reset(_seed: int) -> void:
	start()
