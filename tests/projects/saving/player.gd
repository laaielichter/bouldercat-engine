extends Node2D

var health := 100.0
var velocity := Vector2.ZERO
var bag: Dictionary[StringName, int] = {}
var way: Array[Vector2] = []


func save_state() -> Dictionary:
	return {"position": position, "health": health, "velocity": velocity, "bag": bag, "way": way, "rotation": rotation}
