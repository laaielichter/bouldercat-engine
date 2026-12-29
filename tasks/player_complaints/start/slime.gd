extends Node2D

const TOUCH := 14.0
const PUSH := 24.0
const PUSH_TIME := 0.5

@export var kind: SlimeKind

var health := 1
var _busy := 0
var _push: Tween

@onready var _player: Node2D = get_tree().get_first_node_in_group("player")


func _ready() -> void:
	add_to_group("slimes")
	health = kind.health


func _physics_process(delta: float) -> void:
	if _busy == 0:
		position = position.move_toward(_player.position, kind.speed * delta)
	if position.distance_to(_player.position) < TOUCH:
		_player.hurt()


func hit(damage: int, from: Vector2) -> void:
	health -= damage
	if health <= 0:
		_die()
		return
	if _push:
		_push.kill()
	_busy += 1
	_push = create_tween()
	_push.tween_property(self, "position", position + from.direction_to(position) * PUSH, PUSH_TIME)
	await _push.finished
	_busy -= 1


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
