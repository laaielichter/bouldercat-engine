class_name BcNet
extends Node
## Plays a game together over a network: hosting, joining, and the time that everybody shares. See docs/multiplayer.md.
##
## There is one, BcNet.it, and it makes itself. Each BcSync tells it what to keep the same.

const PORT := 7777
const SEND_EVERY := 2 # Ticks from one state of the world to the next: 30 per second.
const LARGEST := 1100 # Bytes in one packet. More would be cut in pieces, which get lost more often.
const REPEATED := 8 # A packet with input has that of so many ticks, so that one that gets lost does no harm.
const MOST_WAITING := 20 # Ticks of input that the server takes at once after a bad moment. More is lost, or it would be a way to cheat.
const FASTER := 1.002 # No two clocks run the same, so a player may do slightly more ticks than the server. Or its input would pile up.
const SILENCE := 15 # After so many ticks without news from a player the server goes on without.
const WINDOW := 40 # States that tell how evenly they arrive.

## The connection is over, because the server left, the line was cut or nobody answered. The game goes on alone. What the server had
## spawned is gone by now.
signal ended(why: String)

## Which physics frame of the server this is. On a client it is the one in which what you do now arrives there. So what is told
## to happen at a tick, such as a bridge that breaks, happens for each player at the same moment of what they do.
var tick := 0
## The id that this player had before the connection ended. Alone it is 1, so what belonged to this one becomes of player 1.
var was := 1
## A piece of the past is done once more, after a correction. Don't play sounds and the like while this is true.
var again := false

## The only one.
static var it: BcNet:
	get:
		if not is_instance_valid(it):
			it = BcNet.new()
			it.name = "BcNet"
			it._api = (Engine.get_main_loop() as SceneTree).get_multiplayer()
			(Engine.get_main_loop() as SceneTree).root.add_child.call_deferred(it)
		return it

var _api: MultiplayerAPI # Known before this node is in the tree.
var _id := 1
var _syncs := {} # Every BcSync, by its key.
var _clients := {} # On the server, by id: what is known of each.
var _number := 0 # On a client: of the input of this tick.
var _inputs := [] # The last ones: {key: input}.
var _frame := 0
var _arrivals := [] # How far the server was ahead of us when a state arrived.
var _behind := 0.0 # So far ahead of us, in ticks, is what we show of the others.
var _shows := false
var _shown := 0.0 # The tick of the world that is shown.
var _lead := 0 # What has to be added to the number of an input for the tick in which the server uses it.


## What the server knows of a player.
class _Client:
	var waiting := {} # Input that was not used yet, by number.
	var used := 0
	var used_at := 0
	var silent := 0
	var credit := 0.0
	var last := {}
	var seen := 0.0 # The tick of the world that this player looked at when it gave the input that is used now.
	var newest := 0 # The last input that arrived,
	var newest_seen := 0.0 # and what the player looked at then.
	var late := 0.0 # So many ticks after its number an input is used, when it comes late.


## After everything has moved.
class _Last:
	extends Node

	func _init() -> void:
		process_physics_priority = 1000

	func _physics_process(_delta: float) -> void:
		(get_parent() as BcNet)._after()


func _init() -> void:
	process_physics_priority = -1000
	add_child(_Last.new())


func _ready() -> void:
	_api.server_disconnected.connect(_over.bind("the server left"))
	_api.connection_failed.connect(_over.bind("nobody answered"))
	_api.connected_to_server.connect(_begin)
	_api.peer_disconnected.connect(func(id: int) -> void: _clients.erase(id))


## Others can join this game. With `browsers` it takes WebSockets, which players in a browser need, and then everybody uses those.
func host(port := PORT, most := 8, browsers := false) -> Error:
	if OS.has_feature("web"):
		return ERR_UNAVAILABLE # A page can't be a server.
	var peer: MultiplayerPeer = WebSocketMultiplayerPeer.new() if browsers else ENetMultiplayerPeer.new()
	return _use(peer, peer.create_server(port) if browsers else peer.create_server(port, most))


## The address is such as 192.168.1.20, or a name. With ws:// or wss:// in front, and always in a browser, it takes WebSockets.
func join(address: String, port := PORT) -> Error:
	if address.begins_with("ws://") or address.begins_with("wss://") or OS.has_feature("web"):
		var web := WebSocketMultiplayerPeer.new()
		return _use(web, web.create_client(address if "://" in address else "ws://%s:%d" % [address, port]))
	var peer := ENetMultiplayerPeer.new()
	return _use(peer, peer.create_client(address, port))


## Goes on alone.
func leave() -> void:
	was = _id
	var peer := _api.multiplayer_peer
	if not peer is OfflineMultiplayerPeer:
		_api.multiplayer_peer = OfflineMultiplayerPeer.new()
		peer.close()
	_begin()


## Does what --host, --server or --join=<address>, with or without --port=<number>, asks for. False when there is nothing.
func from_command_line() -> bool:
	var told := {}
	for argument in OS.get_cmdline_user_args():
		told[argument.get_slice("=", 0)] = argument.get_slice("=", 1)
	var port := int(told.get("--port", PORT))
	if told.has("--host") or told.has("--server"):
		return host(port) == OK
	return told.has("--join") and join(told["--join"], port) == OK


## The addresses of this computer that others at home can join with.
static func addresses() -> PackedStringArray:
	var result := PackedStringArray()
	for address in IP.get_local_addresses():
		if address.begins_with("192.168.") or address.begins_with("10.") or address.begins_with("172.") and int(address.get_slice(".", 1)) in range(16, 32):
			result.append(address)
	return result


## Of the server: the tick of the world that a player looks at, which is a little while ago. For BcSync.seen_by().
func seen_tick(player: int) -> float:
	return _clients[player].seen if player in _clients else float(tick)


func _use(peer: MultiplayerPeer, error: Error) -> Error:
	if error == OK:
		_api.multiplayer_peer = peer
		_begin()
	return error


func _begin() -> void:
	_clients.clear()
	_inputs.clear()
	_arrivals.clear()
	_number = 0
	_lead = 0
	_shows = false
	for sync: BcSync in _syncs.values():
		sync._begin()


func _over(why: String) -> void:
	leave()
	await get_tree().physics_frame # By then the nodes that came from the server are gone, and their names are free.
	ended.emit(why)


func _is_connected() -> bool:
	return _api.multiplayer_peer.get_connection_status() == MultiplayerPeer.CONNECTION_CONNECTED


func _physics_process(delta: float) -> void:
	_frame += 1
	if not _is_connected():
		return # It still tries to join.
	_id = _api.get_unique_id()
	if _api.is_server():
		tick += 1
		for sync: BcSync in _syncs.values():
			if sync.player == 1:
				sync._step(sync._ask(), delta)
		for id: int in _clients:
			_use_input(id, _clients[id], delta)
		return
	_number += 1
	# When input arrives earlier or later than it did, the time goes a little faster or slower for a while.
	tick += 1 + (clampi(_number + _lead - tick - 1, -1, 1) if absi(_number + _lead - tick - 1) < 30 else _number + _lead - tick - 1)
	var input := {}
	for key: int in _syncs:
		var sync: BcSync = _syncs[key]
		if sync.player == _api.get_unique_id():
			sync._correct(_number, delta)
			sync._soften()
			if sync._known:
				input[key] = sync._ask()
				sync._step(input[key], delta)
				sync._remember(_number, input[key])
	_inputs.append(input)
	if _inputs.size() > REPEATED:
		_inputs.pop_front()
	_hear_input.rpc_id(1, _number, _shown, _packed(_inputs))
	_shown = _clock()
	if _shows:
		for sync: BcSync in _syncs.values():
			if sync.player != _api.get_unique_id():
				sync._show(_shown)


# The tick of the world as it is shown: far enough back that there is always a state before it and one after it.
func _clock() -> float:
	if _arrivals.is_empty():
		return 0.0
	var wanted: float = _arrivals.min() - SEND_EVERY
	if not _shows or absf(wanted - _behind) > 15.0:
		_behind = wanted
		_shows = true
	else:
		_behind = move_toward(_behind, wanted, 0.05)
	return _frame + _behind


# The same input twice is told once: [how often, input].
static func _packed(inputs: Array) -> Array:
	var result := []
	for input: Dictionary in inputs:
		if result and result[-1][1] == input:
			result[-1][0] += 1
		else:
			result.append([1, input])
	return result


@rpc("any_peer", "call_remote", "unreliable")
func _hear_input(newest: int, seen: float, inputs: Array) -> void:
	if not _api.is_server():
		return
	var id := _api.get_remote_sender_id()
	if not id in _clients:
		_clients[id] = _Client.new()
	var client: _Client = _clients[id]
	if newest > client.newest and newest < client.newest + 10000 and is_finite(seen):
		client.newest = newest
		client.newest_seen = seen
	var list := []
	for part: Variant in inputs: # It comes from somebody else, so it can be anything.
		if part is Array and part.size() == 2 and part[0] is int and part[1] is Dictionary:
			for i in mini(part[0], REPEATED):
				list.append(part[1])
	for i in mini(list.size(), REPEATED):
		var number := newest - i
		if number > client.used and number < client.used + 10000 and client.waiting.size() < 100:
			client.waiting[number] = list[-1 - i]


func _use_input(id: int, client: _Client, delta: float) -> void:
	client.credit = minf(client.credit + FASTER, MOST_WAITING)
	client.silent += 1
	if client.silent > SILENCE and client.waiting: # It is back. What it did in the meantime is too long ago.
		var newest: int = client.waiting.keys().max()
		client.waiting = {newest: client.waiting[newest]}
		client.credit = 1.0
		client.late = tick - newest
	while client.waiting and client.credit >= 1.0:
		var next: int = client.waiting.keys().min()
		var input: Dictionary = client.waiting[next]
		client.waiting.erase(next)
		client.used = next
		client.seen = clampf(client.newest_seen - client.newest + next, tick - 60.0, tick)
		if client.waiting.size() >= MOST_WAITING:
			continue
		client.used_at = tick
		client.credit -= 1.0
		client.silent = 0
		client.last = input
		_step_all(id, input, delta)
	client.late = maxf(tick - client.used, client.late - 0.02)
	if client.silent > SILENCE: # Nobody floats in the air because the line is bad.
		client.credit = 0.0
		var nothing := {}
		for key: Variant in client.last:
			nothing[key] = _nothing(client.last[key])
		_step_all(id, nothing, delta)


func _step_all(id: int, input: Dictionary, delta: float) -> void:
	for key: Variant in input:
		var sync: BcSync = _syncs.get(key)
		if sync and sync.player == id and sync._is_input(input[key]):
			sync._step(input[key], delta)


# The same input with every key and stick let go.
static func _nothing(input: Variant) -> Variant:
	if input is Dictionary:
		var result := {}
		for key: Variant in input:
			result[key] = _nothing(input[key])
		return result
	if input is Array:
		return input.map(_nothing)
	return type_convert(null, typeof(input))


# On the server, after everything has moved: remembers how things are, and tells it.
func _after() -> void:
	if not _is_connected() or not _api.is_server():
		return
	for sync: BcSync in _syncs.values():
		var client: _Client = _clients.get(sync.player)
		sync._keep(tick, client.used + client.late if client else float(tick))
	if tick % SEND_EVERY or _clients.is_empty():
		return
	var parts: Array[Dictionary] = [{}]
	var size := 0
	for key: int in _syncs:
		var sync: BcSync = _syncs[key]
		if sync._rests(tick):
			continue
		var state := sync._told()
		size += var_to_bytes(state).size() + 12
		if size > LARGEST and parts[-1]:
			parts.append({})
			size = 0
		parts[-1][key] = state
	for id: int in _clients:
		var client: _Client = _clients[id]
		for part in parts:
			_hear_states.rpc_id(id, tick, client.used, client.used_at - client.used, part)


@rpc("authority", "call_remote", "unreliable_ordered")
func _hear_states(at: int, used: int, lead: int, states: Dictionary) -> void:
	_arrivals.append(at - _frame)
	if _arrivals.size() > WINDOW:
		_arrivals.pop_front()
	if used:
		_lead = lead
	for key: Variant in states:
		var sync: BcSync = _syncs.get(key)
		if sync:
			sync._hear(at, used, states[key])
