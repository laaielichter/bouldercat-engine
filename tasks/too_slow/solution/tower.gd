extends Node2D
## What a tower is. Main lets it shoot.

var cell := Vector2i.ZERO
var damage := 3
var target := -1
## The numbers of the cells that it reaches.
var reached := PackedInt32Array()


func _draw() -> void:
	draw_rect(Rect2(-6, -6, 12, 12), Color.STEEL_BLUE)
