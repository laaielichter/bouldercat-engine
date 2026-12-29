extends Node2D
## Collect the coins. Shows how a game lets an agent look at it: see the agent_ functions and docs/playing.md.

const AREA := Rect2(20, 20, 600, 320)
const COINS := 5

@export var coin_scene: PackedScene

var score := 0
var _reward := 0.0

@onready var player: CharacterBody2D = $Player
@onready var coins: Node2D = $Coins
@onready var score_label: Label = $Hud/Score


func _ready() -> void:
	add_to_group("agent")
	start()


func start() -> void:
	score = 0
	_reward = 0.0
	player.position = AREA.get_center()
	player.velocity = Vector2.ZERO
	for coin in coins.get_children():
		coins.remove_child(coin)
		coin.queue_free()
	for i in COINS:
		var coin := coin_scene.instantiate() as Area2D
		coin.position = Vector2(randf_range(AREA.position.x, AREA.end.x), randf_range(AREA.position.y, AREA.end.y))
		coin.body_entered.connect(_on_coin_touched.bind(coin))
		coins.add_child(coin)
	_show_score()


func _on_coin_touched(body: Node2D, coin: Area2D) -> void:
	if body != player or coin.is_queued_for_deletion():
		return
	coin.queue_free()
	score += 1
	_reward += 1.0
	_show_score()


func _show_score() -> void:
	score_label.text = "Coins %d / %d" % [score, COINS]


## What an agent gets to know, besides the picture. Positions relative to the player are the easiest to learn from.
func agent_state() -> Dictionary:
	var nearest := Vector2.ZERO
	for coin: Area2D in coins.get_children():
		if not coin.is_queued_for_deletion():
			var offset := coin.position - player.position
			if nearest == Vector2.ZERO or offset.length() < nearest.length():
				nearest = offset
	return {"player": player.position, "nearest_coin": nearest, "score": score}


## The reward since the last time this was asked.
func agent_reward() -> float:
	var reward := _reward
	_reward = 0.0
	return reward


func agent_done() -> bool:
	return score >= COINS


func agent_reset(_seed: int) -> void:
	start()
