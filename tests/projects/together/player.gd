extends Node2D


func _enter_tree() -> void:
	set_multiplayer_authority(str(name).to_int())


func _physics_process(_delta: float) -> void:
	if is_multiplayer_authority() and Input.is_action_pressed("right"):
		position.x += 1.0
