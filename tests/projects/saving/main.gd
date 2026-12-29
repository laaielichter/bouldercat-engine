extends Node2D

var crates := Node2D.new() # Without a name, as is often done.


func _ready() -> void:
	add_child(crates)
	for i in 3:
		make_enemy(Vector2(i * 100, 50))
	for i in 2:
		var crate := preload("res://enemy.gd").new()
		crate.position = Vector2(i * 10, 500)
		crates.add_child(crate)


func make_enemy(place: Vector2) -> Node2D:
	var enemy: Node2D = preload("res://enemy.tscn").instantiate()
	enemy.position = place
	add_child(enemy)
	return enemy
