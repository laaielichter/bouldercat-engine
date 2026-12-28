class_name BcStateTree
extends Node
## Decides what a character does: a tree of BcState nodes, looked at from top to bottom. What Unreal calls StateTree, and
## what a behavior tree is used for. Put it below the character. See docs/gameplay.md.

## The path changed, for example from "Patrol/Walk" to "Fight/Shoot".
signal changed(before: String, now: String)

## The character. Empty: the parent of this node.
@export var actor: Node

var _path: Array[BcState] = []
var _held: BcState # The state that a "next" led to. It counts as wanted until it is done.
var _had: Array[BcState] = [] # The states that led there. They don't come back before that.


func _ready() -> void:
	if not actor:
		actor = get_parent()
	for state: Node in find_children("*", "", true, false):
		if state is BcState:
			(state as BcState).actor = actor


## What runs now, from the top down, such as "Fight/Shoot". Empty: nothing. Handy in agent_state().
func current() -> String:
	return "/".join(_path.map(func(state: BcState) -> String: return state.name))


## Goes to a state now, whether it is wanted or not. It stays until it is done, or until one above it is wanted.
func go_to(state: BcState) -> void:
	_go_to(state, null)


func _go_to(state: BcState, again: BcState) -> void:
	var goal: Array[BcState] = [state]
	while goal[0].get_parent() is BcState:
		goal.push_front(goal[0].get_parent())
	_held = state
	_had.erase(state)
	_go_down(state, goal, null)
	_switch(goal, again)


func _physics_process(delta: float) -> void:
	var goal: Array[BcState] = []
	_go_down(self, goal, null)
	if goal != _path:
		_switch(goal)
	for state: BcState in _path.duplicate():
		if not _path.has(state): # A state above it, or something it did, changed the path.
			return
		if state.run(delta) == BcState.DONE and _path.has(state):
			_finish(state)
			return


func _finish(state: BcState) -> void:
	if state.next:
		_had.append(state)
		_go_to(state.next, state)
		return
	if state == _held or _held and state.is_ancestor_of(_held):
		_held = null
		_had.clear()
	# It is done, so the others get their turn first. If nothing else is wanted it begins again in the next frame.
	var goal: Array[BcState] = []
	_go_down(self, goal, state)
	_switch(goal)


## Adds the wanted states below a node to the path. A held state counts as wanted, and so does every group above it.
func _go_down(from: Node, path: Array[BcState], not_this: BcState) -> void:
	for child in from.get_children():
		var state := child as BcState
		if not state or state == not_this or _had.has(state):
			continue
		var held := _held and (state == _held or state.is_ancestor_of(_held))
		if held or state.wanted():
			path.append(state)
			_go_down(state, path, not_this)
			return


## Leaves what isn't in the new path, from below, and enters what is new, from above.
## The state "again" begins anew, even if it stays in the path.
func _switch(goal: Array[BcState], again: BcState = null) -> void:
	var before := current()
	var same := 0
	while same < mini(goal.size(), _path.size()) and goal[same] == _path[same] and goal[same] != again:
		same += 1
	var old := _path
	_path = goal
	if _held and not goal.has(_held):
		_held = null
		_had.clear()
	for i in range(old.size() - 1, same - 1, -1):
		old[i].leave()
	for i in range(same, goal.size()):
		goal[i].enter()
	if current() != before:
		changed.emit(before, current())
