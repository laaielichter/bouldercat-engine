extends RefCounted
## Who has a BcSpot or a BcSpot2D now, and how long it rests after that. Not for use by itself.

## Who has it now. Empty: nobody.
var user: Node

var _spot: Node # A BcSpot or a BcSpot2D.
var _wait := 0.0


func _init(spot: Node) -> void:
	_spot = spot


static func group_of(kind: StringName) -> StringName:
	return StringName("bc_spot_" + kind)


## The nearest one that "who" could claim, or null.
static func nearest(spots: Array, who: Node, within: float) -> Node:
	var best: Node = null
	var least := within
	for spot: Node in spots:
		var distance: float = spot.global_position.distance_to(who.global_position)
		if distance < least and spot.is_free(who):
			least = distance
			best = spot
	return best


func step(delta: float) -> void:
	_rest(maxf(_wait - delta, 0.0))


func is_free(who: Node) -> bool:
	if user:
		return user == who
	return _spot.enabled and _wait <= 0.0


func claim(who: Node) -> bool:
	if not is_free(who):
		return false
	if user != who:
		user = who
		who.tree_exiting.connect(leave.bind(who), CONNECT_ONE_SHOT)
		_spot.claimed.emit(who)
	return true


func leave(who: Node) -> void:
	if not user or user != who:
		return
	user = null
	if who.tree_exiting.is_connected(leave.bind(who)):
		who.tree_exiting.disconnect(leave.bind(who))
	_rest(_spot.rest)
	_spot.left.emit(who)


func save_state() -> Dictionary:
	return {"enabled": _spot.enabled, "wait": _wait, "user": BcSave.path_of(user)}


func load_state(state: Dictionary) -> void:
	leave(user)
	_spot.enabled = true
	_wait = 0.0
	var who := BcSave.node_at(state.get("user", ""))
	if who:
		claim(who)
	_spot.enabled = state.get("enabled", true)
	_rest(state.get("wait", 0.0))


func _rest(seconds: float) -> void:
	_wait = seconds
	_spot.set_physics_process(_wait > 0.0)
