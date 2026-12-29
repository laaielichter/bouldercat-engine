extends Node2D

const TOUCH := 14.0
const PUSH := 24.0
const PUSH_TIME := 0.5

@export var kind: SlimeKind

var faster := 0.0 # Than its kind. The kind itself is shared by all slimes, also those of the next game.
var health := 1
var _pushed := false
var _push: Tween

@onready var _player: Node2D = get_tree().get_first_node_in_group("player")


func _ready() -> void:
	add_to_group("slimes")
	health = kind.health


func _physics_process(delta: float) -> void:
	if not _pushed:
		position = position.move_toward(_player.position, (kind.speed + faster) * delta)
	if position.distance_to(_player.position) < TOUCH:
		_player.hurt()


func hit(damage: int, from: Vector2) -> void:
	health -= damage
	if health <= 0:
		_die()
		return
	if _push:
		_push.kill() # It never says that it is finished then.
	_pushed = true
	_push = create_tween()
	_push.tween_property(self, "position", position + from.direction_to(position) * PUSH, PUSH_TIME)
	_push.tween_callback(func() -> void: _pushed = false)


func _die() -> void:
	var coin := preload("res://coin.tscn").instantiate()
	coin.worth = kind.worth
	coin.position = position
	$"../../Coins".add_child(coin)
	queue_free()


func _draw() -> void:
	draw_circle(Vector2.ZERO, kind.size, kind.color)
	draw_circle(Vector2(-3, -2), 1.5, Color.BLACK)
	draw_circle(Vector2(3, -2), 1.5, Color.BLACK)
