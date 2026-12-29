extends Node2D

const CAMP := Vector2(240, 135)

var number := 0
var over := false

@onready var player: Node2D = $Player
@onready var slimes: Node2D = $Slimes
@onready var coins: Node2D = $Coins
@onready var night: Node = $Night
@onready var shop: Control = $Screen/Shop
@onready var hud: Control = $Screen/Hud


func _ready() -> void:
	player.died.connect(_on_player_died)
	begin()


func _process(_delta: float) -> void:
	if over and Input.is_action_just_pressed("again"):
		begin()


func begin() -> void:
	over = false
	number = 0
	Game.new_game()
	player.start(CAMP)
	for thing in slimes.get_children() + coins.get_children():
		thing.queue_free()
	hud.say("")
	night.ended.connect(func() -> void: shop.open())
	shop.closed.connect(func() -> void: _next_night())
	_next_night()


func _next_night() -> void:
	number += 1
	hud.night = number
	night.start(number)


func _on_player_died() -> void:
	over = true
	night.stop()
	shop.hide()
	hud.say("You held out until night %d. Press Enter" % number)


func agent_state() -> Dictionary:
	return {
		"night": number, "time_left": night.time_left(), "slimes": slimes.get_child_count(), "coins": Game.coins, "hearts": Game.hearts,
		"boots": Game.boots, "sword": Game.sword, "shop": shop.visible, "over": over,
	}
