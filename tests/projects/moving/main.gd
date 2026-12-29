extends Node2D

var over := ""


func _ready() -> void:
	add_to_group("agent")
	BcNet.it.ended.connect(_on_ended)
	multiplayer.peer_connected.connect(_came)
	multiplayer.peer_disconnected.connect(_left)
	BcNet.it.from_command_line()
	if multiplayer.is_server():
		_came(1)


func _on_ended(why: String) -> void:
	over = why
	_came(1)


func _came(id: int) -> void:
	if multiplayer.is_server():
		var player := preload("res://player.tscn").instantiate()
		player.name = str(id)
		player.position = Vector2(20 + 80 * (id if id < 10 else 1 + $Players.get_child_count()), 400) # A real id is a very large number.
		$Players.add_child(player, true)


func _left(id: int) -> void:
	if multiplayer.is_server():
		$Players.get_node(str(id)).queue_free()


func agent_same() -> Dictionary:
	return {"places": 1.0, "crate": 1.0}


func agent_state() -> Dictionary:
	var state := {"places": {}, "jolt": {}, "saw": {}, "corrections": 0, "over": over, "was": BcNet.it.was, "tick": BcNet.it.tick, "crate": $Crate.position}
	for player: CharacterBody2D in $Players.get_children():
		if player.is_queued_for_deletion():
			continue
		state.places[str(player.name)] = player.position.snapped(Vector2.ONE * 0.01)
		state.jolt[str(player.name)] = snappedf(player.jolt, 0.1)
		state.saw[str(player.name)] = player.saw
		if player.sync.is_mine():
			state.corrections = player.sync.corrections
	return state
