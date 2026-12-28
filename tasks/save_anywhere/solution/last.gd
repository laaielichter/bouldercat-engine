extends Node
## Counts after all other nodes, as the timers of the scene tree do. Unlike those, this can be saved.


func _init() -> void:
	process_physics_priority = 1000


func _physics_process(delta: float) -> void:
	$"..".count(delta)
	$"../Player".count(delta)
