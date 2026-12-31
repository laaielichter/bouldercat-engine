extends Node2D
## Makes something three times per second, and forgets some of it. BC_WHAT says what.

class Pair:
	var other: Pair

var what := OS.get_environment("BC_WHAT")
var frames := 0


func _physics_process(_delta: float) -> void:
	frames += 1
	if frames % 20 != 0:
		return
	match what:
		"bullets":
			$Bullets.add_child((load("res://bullet.tscn") as PackedScene).instantiate())
		"lines":
			var node := Node2D.new()
			node.add_child(Line2D.new())
			add_child(node)
		"outside":
			var node := Node.new()
			add_child(node)
			remove_child(node)
		"pairs":
			var pair := Pair.new()
			pair.other = Pair.new()
			pair.other.other = pair
		"level": # Is filled in ten seconds, and then stays as it is.
			if frames < 600:
				add_child(Sprite2D.new())
		"waves": # Come for five seconds, and are gone five seconds later.
			if frames % 600 < 300:
				var node := Sprite2D.new()
				add_child(node)
				get_tree().create_timer(2.0).timeout.connect(node.queue_free)
