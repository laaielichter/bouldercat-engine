extends Node2D
## What a monster is. Main lets it walk.

var number := 0
var place := 0 # The number of its cell.
var health := 10:
	set(value):
		health = value
		queue_redraw()


func _draw() -> void:
	draw_circle(Vector2.ZERO, 5.0, Color.CRIMSON.lerp(Color.LIGHT_PINK, health / 40.0))
