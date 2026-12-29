extends Node3D

var is_open := false


func save_state() -> Dictionary:
	return {"is_open": is_open}
