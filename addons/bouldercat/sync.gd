class_name BcSync
extends Node
## Keeps its parent the same in every game of a network. The server decides, and still nobody waits for it. See docs/multiplayer.md.
##
## A parent that a player moves has two functions, and moves only in the second one:
##
##   func net_input() -> Dictionary: # What the player wants in this tick. Asked only in the game of that player.
##   func net_step(input: Dictionary, delta: float) -> void: # Moves by that input alone.
##
## The game of that player does the step at once. The server does the same step a little later, and is right when it differs.

## Whose input moves it: the id of a player, 1 for the one who hosts. 0: nobody, the server moves it in its own way.
## It can change while the game goes on, when somebody takes the place of a robot. The server tells everybody.
@export var player := 0:
	set(value):
		if value != player:
			player = value
			if _parent and is_inside_tree():
				_begin()
## What is kept the same: properties of the parent, such as position, velocity or rotation:y. Everything that net_step() changes and
## needs the next time has to be here.
@export var values := PackedStringArray(["position"])
## What is drawn: a child of the parent. After a correction it goes to its place smoothly.
@export var looks: Node
## So far may the game of the player and the server be apart before it is corrected. 0: 0.5 in 2D and 0.02 in 3D.
@export var margin := 0.0

const REMEMBERED := 60 # Ticks of the past that the server keeps for seen_by().
const RESTS_AFTER := 20 # What didn't change for so many ticks is told less often.
const SOFTEN := 0.85 # So much of a correction is left after each tick.

## How often the server put the player right since the connection began. In a good game this hardly ever grows.
var corrections := 0
## Whether the body stands on the floor. is_on_floor() knows that only on the server and for the player's own body.
var on_floor := false

var _parent: Node
var _is_body := false # A CharacterBody, which also has to know whether it stands on the floor.
var _known := true # False on a client until the server has told where it is.
var _hidden := false # Until then.
var _key := 0
var _paths: Array[NodePath] = []
var _turns: Array[bool] = [] # Which of the values are angles.
var _leaps := 0 # How often it went to another place at once.
var _past := [] # [tick, leaps, values], of the server for seen_by(), or of the others for showing them.
var _since := 0 # The first input after that.
var _done := {} # What the player did, by number: [input, values after it].
var _right := [] # What the server says of the player: [number, leaps, values].
var _place := -1 # Which of the values is the position.
var _ahead := 0.0
var _changed_at := 0
var _shape := {} # What net_input() gives, to compare what others send with.
var _home: Variant # Where `looks` belongs.
var _off: Variant # How far it is from there.


func _enter_tree() -> void:
	_parent = get_parent()
	_is_body = _parent is CharacterBody2D or _parent is CharacterBody3D
	_key = hash(str(_parent.get_path()))
	if _key in BcNet.it._syncs:
		push_error("Two BcSync have the same key: %s has more than one, or change its name." % _parent.get_path())
		return
	BcNet.it._syncs[_key] = self
	_paths.clear()
	_turns.clear()
	for value in values:
		var path := NodePath(value)
		if not str(path.get_name(0)) in _parent:
			push_error("%s has no '%s' for BcSync to keep the same." % [_parent.get_path(), value])
			continue
		_paths.append(path.get_as_property_path())
		if value == "position":
			_place = _paths.size() - 1
		_turns.append(value.get_slice(":", 0).ends_with("rotation"))
	if margin <= 0.0:
		margin = 0.02 if _parent is Node3D else 0.5
	if looks and _home == null:
		_home = looks.get(&"position")
		_off = _home * 0.0
	_begin()
	if not _known and _parent.get(&"visible"): # It came over the network, and nobody knows yet where it is.
		_hidden = true
		_parent.set(&"visible", false)


func _exit_tree() -> void:
	if BcNet.it._syncs.get(_key) == self:
		BcNet.it._syncs.erase(_key)


## Call this on the server after the parent was put somewhere else at once, such as for a new round. Then nobody sees it slide there.
func leap() -> void:
	_leaps += 1
	if _parent is Node2D or _parent is Node3D:
		_parent.reset_physics_interpolation()


## The values as this player saw them when it did what the server handles now, by name. So a shot that hit on the screen is a hit.
## In net_step() it gives nearly the same in both games, which makes it the way to look at others there.
func seen_by(who: int) -> Dictionary:
	var state := _at(BcNet.it.seen_tick(who)) if multiplayer.is_server() and who != player else _read()
	var result := {}
	for i in _paths.size():
		result[values[i]] = state[i]
	return result


## Whether the player at this computer moves it.
func is_mine() -> bool:
	return player != 0 and player == multiplayer.get_unique_id()


func _begin() -> void:
	_known = multiplayer.is_server()
	if _known:
		_unhide()
	if _parent is RigidBody2D or _parent is RigidBody3D: # Only the server lets it fall and roll.
		_parent.freeze_mode = 1
		_parent.freeze = not _known
	if _off:
		_off *= 0.0
		_draw()
	corrections = 0
	_past.clear()
	_done.clear()
	_right = []


func _read() -> Array:
	var state := _paths.map(func(path: NodePath) -> Variant: return _parent.get_indexed(path))
	return state + [_parent.is_on_floor()] if _is_body else state


func _write(state: Array) -> void:
	for i in _paths.size():
		_parent.set_indexed(_paths[i], state[i])
	on_floor = _is_body and state[-1]


func _unhide() -> void:
	if _hidden:
		_hidden = false
		_parent.set(&"visible", true)


# It is somewhere else at once, so nothing slides there.
func _put(state: Array) -> void:
	_write(state)
	_known = true
	_unhide()
	if _parent is Node2D or _parent is Node3D:
		_parent.reset_physics_interpolation()


func _ask() -> Dictionary:
	return _parent.net_input() if _parent.has_method("net_input") else {}


func _step(input: Variant, delta: float) -> void:
	if _parent.has_method("net_step"):
		_parent.net_step(input, delta)
	on_floor = _is_body and _parent.is_on_floor()


# Whether somebody else sent something that net_input() could have given. If not, it could stop the server.
func _is_input(input: Variant) -> bool:
	if _shape.is_empty():
		_shape = _ask()
	var own := _shape
	if not input is Dictionary or input.size() != own.size():
		return false
	for key: Variant in own:
		if typeof(input.get(key)) != typeof(own[key]):
			return false
		if own[key] is float and not is_finite(input[key]) or own[key] is Vector2 and not input[key].is_finite() or own[key] is Vector3 and not input[key].is_finite():
			return false
	return true


#region the player's own game

func _remember(number: int, input: Variant) -> void:
	_done[number] = [input, _read()]
	_done.erase(number - 300)


# Compares what the server says with what was done then. When it differs, the server is right: go there, and do again what the server
# doesn't know yet.
func _correct(number: int, delta: float) -> void:
	if _right.is_empty():
		return
	var used: int = _right[0]
	var state: Array = _right[2]
	var leapt: bool = _right[1] != _leaps
	_leaps = _right[1]
	_right = []
	var was: Array = _done.get(used, [])
	for old: int in _done.keys():
		if old < used: # Not this one: when input is late the next state is of the same.
			_done.erase(old)
	if _known and not leapt and (used < _since or was and _alike(was[1], state)):
		return
	var before: Variant = _parent.get(&"position")
	if not _known or leapt:
		if not _known:
			_since = number
		_put(state)
		leapt = true
	else:
		corrections += 1
		_write(state)
	if _is_body:
		_stand(state[-1])
	var net := BcNet.it
	var now := net.tick
	net.again = true
	for missing in range(used + 1, number):
		if missing in _done:
			net.tick = now - number + missing
			_step(_done[missing][0], delta)
			_done[missing][1] = _read()
	net.again = false
	net.tick = now
	if looks and not leapt:
		_off += before - _parent.get(&"position")
	elif looks:
		_off = _home * 0.0


# A body that was put somewhere still thinks of the floor that it had before.
func _stand(stands: bool) -> void:
	var place: Variant = _parent.position
	var speed: Variant = _parent.velocity
	_parent.velocity = _parent.up_direction * 0.001 # So that it doesn't look for a floor.
	_parent.move_and_slide()
	if stands:
		_parent.apply_floor_snap()
	_parent.position = place
	_parent.velocity = speed


func _soften() -> void:
	if looks and _off:
		_off = _off * SOFTEN if _off.length() > margin * 0.1 else _off * 0.0
		_draw()


func _draw() -> void:
	looks.set(&"position", _home + (_parent.transform.basis_xform_inv(_off) if _parent is Node2D else _parent.basis.inverse() * _off))


func _alike(a: Array, b: Array) -> bool:
	for i in a.size():
		var apart: Variant = null
		match typeof(a[i]):
			TYPE_FLOAT:
				apart = absf(angle_difference(a[i], b[i])) if _turns[i] else absf(a[i] - b[i])
			TYPE_VECTOR2, TYPE_VECTOR3:
				apart = a[i].distance_to(b[i])
		if a[i] != b[i] if apart == null else apart > margin:
			return false
	return true

#endregion
#region the server

# When input comes unevenly, a player does nothing in one tick and two steps in the next. So a state isn't of the tick in which it came
# about, but of `time`, which goes on by one with each step. All others see it by that time, and it moves evenly for them.
func _keep(tick: int, time: float) -> void:
	var state := _read()
	if _past.is_empty() or _past[-1][2] != state or _past[-1][1] != _leaps:
		_changed_at = tick
	_add(time, _leaps, state)
	if _past.size() > REMEMBERED:
		_past.pop_front()
	_ahead = snappedf(_past[-1][0] - tick, 1.0 / 64.0)
	if looks and player > 1 and _place >= 0: # On the screen of the host too.
		_off = _at(tick)[_place] - _past[-1][2][_place]
		_draw()


func _add(time: float, leaps: int, state: Array) -> void:
	if _past and time <= _past[-1][0]:
		_past[-1] = [_past[-1][0], leaps, state]
	else:
		_past.append([time, leaps, state])


# What stands still is told now and then, for who missed it.
func _rests(tick: int) -> bool:
	return tick - _changed_at > RESTS_AFTER and (tick / BcNet.SEND_EVERY + _key) % 10 != 0


func _told() -> Array:
	return [_leaps, _ahead] + (_past[-1][2] as Array)

#endregion
#region the others

func _hear(tick: int, used: int, state: Variant) -> void:
	if not state is Array or state.size() != _paths.size() + (3 if _is_body else 2):
		return
	if is_mine():
		_right = [used, state[0], state.slice(2)]
	else:
		_add(tick + state[1], state[0], state.slice(2))


func _show(clock: float) -> void:
	if _past.is_empty():
		return
	var leaps: int = _past[0][1]
	while _past.size() > 1 and _past[1][0] <= clock:
		_past.pop_front()
	if _known and leaps == _past[0][1]:
		_write(_at(clock))
	else:
		_put(_at(clock))


# How it was at a tick, also between two that are known.
func _at(tick: float) -> Array:
	if _past.is_empty():
		return _read()
	var next := _past.size() - 1
	while next > 0 and _past[next - 1][0] >= tick:
		next -= 1
	if next == 0 or _past[next][0] <= tick:
		return _past[next][2]
	var from: Array = _past[next - 1]
	var to: Array = _past[next]
	if from[1] != to[1]:
		return from[2]
	# What stands still is told now and then, so it began to move just before the state that differs.
	var begin := maxf(from[0], to[0] - BcNet.SEND_EVERY * 3)
	return _between(from[2], to[2], clampf((tick - begin) / (to[0] - begin), 0.0, 1.0))


func _between(a: Array, b: Array, part: float) -> Array:
	var result := []
	for i in a.size():
		match typeof(a[i]):
			TYPE_FLOAT:
				result.append(lerp_angle(a[i], b[i], part) if _turns[i] else lerpf(a[i], b[i], part))
			TYPE_VECTOR3 when _turns[i]:
				result.append(Vector3(lerp_angle(a[i].x, b[i].x, part), lerp_angle(a[i].y, b[i].y, part), lerp_angle(a[i].z, b[i].z, part)))
			TYPE_VECTOR2, TYPE_VECTOR3, TYPE_COLOR:
				result.append(a[i].lerp(b[i], part))
			TYPE_QUATERNION, TYPE_BASIS:
				result.append(a[i].slerp(b[i], part))
			_:
				result.append(a[i] if part < 1.0 else b[i])
	return result

#endregion
