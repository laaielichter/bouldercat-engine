extends Node


func _ready() -> void:
	get_parent().add_child(Node.new())
