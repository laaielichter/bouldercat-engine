extends Node2D

var velocity := Vector2.ZERO
var from_enemy := false
var age := 0.0


func _physics_process(delta: float) -> void:
	position += velocity * delta
	age += delta
	if age > 2.0:
		queue_free()
		return
	var main := $"../.."
	if from_enemy:
		if position.distance_to(main.player.position) < 12.0:
			main.player.hit()
			queue_free()
		return
	for enemy: Node2D in main.get_node("Enemies").get_children():
		if not enemy.is_queued_for_deletion() and position.distance_to(enemy.position) < 14.0:
			enemy.hit()
			queue_free()
			return


func _draw() -> void:
	draw_circle(Vector2.ZERO, 3.0, Color.WHITE)
