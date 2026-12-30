extends Node2D

var peer := ENetMultiplayerPeer.new()
var score := 0
var heard := []
var luck := randi()


func _ready() -> void:
	add_to_group("agent")
	multiplayer.peer_connected.connect(_came)
	multiplayer.peer_disconnected.connect(_left)
	multiplayer.connected_to_server.connect(func() -> void: heard.append("connected"))
	multiplayer.connection_failed.connect(_ended.bind("failed"))
	multiplayer.server_disconnected.connect(_ended.bind("server gone"))
	var role := (OS.get_cmdline_user_args() + PackedStringArray(["--host"]))[0]
	var port := 47310
	for argument in OS.get_cmdline_user_args():
		if argument.begins_with("--port="): # Several tests run at the same time.
			port = int(argument.get_slice("=", 1))
	if role.begins_with("--join"):
		peer.create_client(role.get_slice("=", 1), port)
		multiplayer.multiplayer_peer = peer
		return
	peer.create_server(port)
	multiplayer.multiplayer_peer = peer
	if role == "--host":
		_add(1)


func _came(id: int) -> void:
	heard.append("came %d" % id)
	if multiplayer.is_server():
		_add(id)
		if score:
			_set_score.rpc_id(id, score)


func _left(id: int) -> void:
	heard.append("left %d" % id)
	if multiplayer.is_server():
		$Players.get_node(str(id)).queue_free()


func _ended(why: String) -> void:
	heard.append(why)
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()


func _add(id: int) -> void:
	var player := preload("res://player.tscn").instantiate()
	player.name = str(id)
	$Players.add_child(player)


@rpc("any_peer", "call_local", "reliable")
func _ask_for_a_point() -> void:
	if multiplayer.is_server():
		_set_score.rpc(score + 1)


@rpc("authority", "call_local", "reliable")
func _set_score(value: int) -> void:
	score = value


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("point") and multiplayer.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED:
		_ask_for_a_point.rpc_id(1)
	if Input.is_action_just_pressed("mistake"):
		score += 1 # Nobody else hears of it.


func agent_same() -> Array:
	return ["score", "places"]


func agent_state() -> Dictionary:
	var places := {}
	for player in $Players.get_children():
		places[str(player.name)] = player.position.x
	return {"score": score, "places": places, "heard": heard, "luck": luck}
