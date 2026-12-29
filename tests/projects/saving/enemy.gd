extends Node2D

var health := 10
var target: Node2D


func save_state() -> Dictionary:
	return {"position": position, "health": health, "target": BcSave.path_of(target)}


func load_state(state: Dictionary) -> void:
	position = state.position
	health = state.health
	target = BcSave.node_at(state.target)
