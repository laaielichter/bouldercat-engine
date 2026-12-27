extends Node2D

var won := false


func _on_goal_body_entered(body: Node2D) -> void:
	if body == $Player:
		won = true
		$Message.text = "You win"
