extends Node3D
## Walk to the light. A small 3D world with a player, a goal and a camera that follows.

var _best := INF
var _reward := 0.0

@onready var player: CharacterBody3D = $Player
@onready var goal: Node3D = $Goal
@onready var hint: Label = $Hud/Hint


func _ready() -> void:
	add_to_group("agent")
	start()


func start() -> void:
	player.position = Vector3(0, 1, 0)
	player.velocity = Vector3.ZERO
	var direction := randf_range(PI * 1.2, PI * 1.8) # Somewhere in front of the camera.
	goal.position = Vector3(cos(direction), 0, sin(direction)) * 14.0
	_best = distance()
	_reward = 0.0


func distance() -> float:
	return Vector2(goal.position.x - player.position.x, goal.position.z - player.position.z).length()


func _physics_process(_delta: float) -> void:
	# Getting closer than ever before is worth something, so an agent notices early that it goes the right way.
	var now := distance()
	if now < _best:
		_reward += _best - now
		_best = now
	hint.text = "You are there" if agent_done() else "Goal: %.0f m" % now


func agent_state() -> Dictionary:
	return {"to_goal": goal.position - player.position, "velocity": player.velocity, "on_floor": player.is_on_floor()}


func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward


func agent_done() -> bool:
	return distance() < 1.5


func agent_reset(_seed: int) -> void:
	start()
