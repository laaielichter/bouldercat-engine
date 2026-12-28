extends Node2D

const Bullet := preload("bullet.gd")
const SPEED := 220.0

var cooldown := 0.0
var safe := false # Just after a hit, nothing can hit it.


func _physics_process(delta: float) -> void:
	position.x = clampf(position.x + Input.get_axis("move_left", "move_right") * SPEED * delta, 10.0, 630.0)
	cooldown -= delta
	if Input.is_action_pressed("shoot") and cooldown <= 0.0:
		cooldown = 0.25
		var bullet := Bullet.new()
		bullet.position = position + Vector2(0, -12)
		bullet.velocity = Vector2(0, -400)
		$"../Bullets".add_child(bullet)


func hit() -> void:
	if safe:
		return
	$"..".lives -= 1
	safe = true
	await get_tree().create_timer(1.25, true, true).timeout
	safe = false


func _draw() -> void:
	draw_colored_polygon([Vector2(-10, 10), Vector2(0, -12), Vector2(10, 10)], Color.ORANGE)
