extends RefCounted
## The network of a game that runs together with others, for "play --players". See docs/multiplayer.md.
##
## A game makes its own connection, such as an ENetMultiplayerPeer. That one is put aside before it sends anything, and
## _Line takes its place. What the game sends goes to the command line with every frame, which passes it on to the other
## games when it is due. So all games are at the same frame, and the same seed gives the same network.

const LARGEST := 1392 # Bytes that ENet sends in one piece.

var tree: SceneTree
var line: _Line # What the game is connected with now, or nothing.
var own: MultiplayerPeer # The one the game made, for as long as `line` stands for it.
var synchronizers := {} # Each MultiplayerSynchronizer, with its intervals.
var warned := false
var began := 0 # The frame since when the bytes are counted.


## Is what the game sends to and gets from.
class _Line:
	extends MultiplayerPeerExtension
	var id := 1
	var status := CONNECTION_CONNECTING
	var target := 0
	var mode := TRANSFER_MODE_RELIABLE
	var channel := 0
	var refuses := false
	var others := {} # The ids at the other end.
	var news := [] # Whose connection came or went, for the next poll.
	var arrived := [] # [from, mode, channel, bytes]
	var written := [] # [to, mode, channel, bytes as text]
	var cut := [] # Ids that this game threw out.
	var largest := 0 # The largest packet that may get lost.
	var bytes := {"sent": 0, "received": 0}
	var asked_too_late: Callable

	func _poll() -> void:
		for item: Array in news:
			match str(item[0]):
				"joined":
					status = CONNECTION_CONNECTED
					others[1] = true
					peer_connected.emit(1)
				"came":
					others[int(item[1])] = true
					peer_connected.emit(int(item[1]))
				"left":
					_forget(int(item[1]))
				"closed": # By the server, or because nothing came back.
					if status == CONNECTION_CONNECTED:
						_forget(1)
					status = CONNECTION_DISCONNECTED
		news.clear()

	func _forget(other: int) -> void:
		if others.erase(other):
			arrived = arrived.filter(func(packet: Array) -> bool: return packet[0] != other)
			peer_disconnected.emit(other)

	func _get_available_packet_count() -> int:
		return arrived.size()

	func _get_packet_script() -> PackedByteArray:
		var packet: Array = arrived.pop_front()
		return packet[3]

	func _put_packet_script(buffer: PackedByteArray) -> Error:
		if status != CONNECTION_CONNECTED or target != 0 and not absi(target) in others:
			return ERR_UNCONFIGURED
		if mode != TRANSFER_MODE_RELIABLE:
			largest = maxi(largest, buffer.size())
		var text := Marshalls.raw_to_base64(buffer)
		for other: int in others:
			if target == other or target <= 0 and other != -target:
				written.append([other, mode, channel, text])
				bytes.sent += buffer.size()
		return OK

	# These three are about the packet that comes next.
	func _get_packet_peer() -> int:
		return arrived[0][0]

	func _get_packet_mode() -> TransferMode:
		return arrived[0][1]

	func _get_packet_channel() -> int:
		return arrived[0][2]

	func _get_max_packet_size() -> int:
		return 1 << 24

	func _set_transfer_channel(value: int) -> void:
		channel = value

	func _get_transfer_channel() -> int:
		return channel

	func _set_transfer_mode(value: TransferMode) -> void:
		mode = value

	func _get_transfer_mode() -> TransferMode:
		return mode

	func _set_target_peer(value: int) -> void:
		target = value

	func _is_server() -> bool:
		return id == 1

	func _is_server_relay_supported() -> bool:
		return true

	func _get_unique_id() -> int:
		if status == CONNECTION_DISCONNECTED: # As ENet does. The game would get this error in every frame.
			if asked_too_late.is_valid():
				asked_too_late.call()
			return 0
		return id

	func _get_connection_status() -> ConnectionStatus:
		return status

	func _set_refuse_new_connections(value: bool) -> void:
		refuses = value

	func _is_refusing_new_connections() -> bool:
		return refuses

	func _disconnect_peer(other: int, _force: bool) -> void:
		if other in others:
			cut.append(other)
			_forget(other)
			if id != 1:
				status = CONNECTION_DISCONNECTED

	func _close() -> void:
		status = CONNECTION_DISCONNECTED
		others.clear()
		arrived.clear()
		news.clear()


func _init(harness: SceneTree) -> void:
	tree = harness


## Once in every frame, before the game reads what came in. Tells what this game did, and takes what is due.
## Returns whether the step ends here, for all games.
func exchange(reached: bool) -> bool:
	var api := tree.get_multiplayer()
	var now := api.multiplayer_peer
	var message := {"event": "net", "reached": reached}
	if line:
		if now == line and own is ENetMultiplayerPeer and own.get_connection_status() == MultiplayerPeer.CONNECTION_DISCONNECTED:
			line.close() # The game kept its own, and closed that.
		message["out"] = line.written
		message["cut"] = line.cut
		message["refuses"] = line.refuses
		line.written = []
		line.cut = []
		if line.largest > LARGEST and not warned:
			warned = true
			tree._send({"event": "problem", "severity": "warning", "code": "net_large", "message": "The game sends %d bytes at once that may get lost." % line.largest, "hint": "More than %d bytes go in several pieces, and when one is lost all of it is. Send less at once, or send it reliably." % LARGEST})
		if now != line or line.status == MultiplayerPeer.CONNECTION_DISCONNECTED:
			message["closed"] = true
			line = null
			own = null
	var opens := now != null and now != line and not now is OfflineMultiplayerPeer and not now is _Line and now.get_connection_status() != MultiplayerPeer.CONNECTION_DISCONNECTED
	if opens:
		message["opens"] = "server" if now.get_unique_id() == 1 else "client"
	tree._send(message)

	var reply: Variant = _read()
	if reply == null:
		return true # The command line is gone. The next read notices it too.
	if opens:
		own = now
		line = _Line.new()
		line.id = int(reply.id)
		line.asked_too_late = _asked_too_late
		if line.id == 1:
			line.status = MultiplayerPeer.CONNECTION_CONNECTED
		api.multiplayer_peer = line
		_free_the_port()
	if line:
		line.news.append_array(reply.get("news", []))
		for packet: Array in reply.get("in", []):
			var bytes := Marshalls.base64_to_raw(packet[3])
			line.arrived.append([int(packet[0]), int(packet[1]), int(packet[2]), bytes])
			line.bytes.received += bytes.size()
	_keep_time()
	return reply.get("stop", false)


# Another run of this game may want to host as well. An ENetMultiplayerPeer doesn't notice, and the game may still ask it.
func _free_the_port() -> void:
	if own is ENetMultiplayerPeer:
		own.host.destroy()
	else:
		own.close()


# is_server(), is_multiplayer_authority() and get_unique_id() ask the connection, also when that has ended.
func _asked_too_late() -> void:
	tree._send({"event": "problem", "code": "net_ended", "message": "The game goes on using a connection that has ended.", "hint": "On server_disconnected and connection_failed, and after close(): multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()"})


# A line can be longer than what comes in at once, so it begins with its length.
func _read() -> Variant:
	var text := ""
	var length := -1
	var nothing := 0
	while length < 0 or text.length() < length:
		var part := OS.read_string_from_stdin(65536).replace("\n", "")
		if part.is_empty():
			nothing += 1 # On Windows the end of the line before can come by itself.
			if nothing > 3:
				return null
			continue
		text += part
		if length < 0:
			length = int(text.get_slice(" ", 0))
			text = text.substr(text.find(" ") + 1)
	return JSON.parse_string(text)


## Who is at the other end, and what the game sent and got in this step, in bytes per second.
func told() -> Dictionary:
	var result := {"id": line.id if line else 0, "connected": line.others.keys() if line else []}
	var frames: int = maxi(1, tree.frame - began)
	for way: String in ["sent", "received"]:
		result[way] = roundi(line.bytes[way] * 60.0 / frames) if line else 0
	return result


func count_again() -> void:
	began = tree.frame
	if line:
		line.bytes = {"sent": 0, "received": 0}


func meet(node: Node) -> void:
	if node is MultiplayerSynchronizer:
		synchronizers[node] = {"replication_interval": [-1.0, 0.0, 0], "delta_interval": [-1.0, 0.0, 0]}
		node.tree_exited.connect(func() -> void: synchronizers.erase(node), CONNECT_ONE_SHOT)


# A synchronizer waits by the clock of the computer, but here time goes as fast as the frames do. So each one that has an
# interval is opened in the frame in which it is due, and closed in all others.
func _keep_time() -> void:
	const NEVER := 1e9
	for node: MultiplayerSynchronizer in synchronizers:
		for interval: String in synchronizers[node]:
			var known: Array = synchronizers[node][interval] # [what we set, what the game wants, the frame when it is due]
			var value: float = node.get(interval)
			if value != known[0]:
				known[1] = value
			if known[1] <= 0.0:
				continue
			var frame := Engine.get_process_frames()
			known[0] = NEVER
			if frame >= known[2]:
				known[0] = 0.0
				known[2] = frame + maxi(1, roundi(known[1] * 60.0))
			node.set(interval, known[0])
