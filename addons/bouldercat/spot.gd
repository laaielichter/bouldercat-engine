class_name BcSpot
extends Node3D
## A place that one character at a time can use: a seat, a lever, a bed, a place behind a wall. What Unreal calls a Smart
## Object. Put it where the feet go, with its -Z the way to look. A bench for three has three. See docs/gameplay.md.

signal claimed(who: Node)
## Not in use anymore. It can be claimed again after "rest" seconds.
signal left(who: Node)

## What it is for, such as "sit". BcSearch.spots() and nearest() look for it.
@export var kind: StringName = &"":
	set(value):
		if is_inside_tree():
			remove_from_group(_group(kind))
			add_to_group(_group(value))
		kind = value
## Whether it can be claimed at all. Turning it off doesn't send away who is there.
@export var enabled := true
## So many seconds after someone left nobody can claim it.
@export_range(0.0, 3600.0) var rest := 0.0

## Who has it now. Empty: nobody.
var user: Node

var _wait := 0.0


static func _group(of: StringName) -> StringName:
	return StringName("bc_spot_" + of)


func _enter_tree() -> void:
	add_to_group(_group(kind))


func _ready() -> void:
	set_physics_process(_wait > 0.0)


func _exit_tree() -> void:
	if user:
		leave(user)


func _physics_process(delta: float) -> void:
	_wait -= delta
	if _wait <= 0.0:
		_wait = 0.0
		set_physics_process(false)


## Whether this one could claim it now. What someone has already is free for them.
func is_free(who: Node = null) -> bool:
	if user:
		return user == who
	return enabled and _wait <= 0.0


## Keeps it for this character, from before it walks there until leave(). False: someone else was first.
## When the character is removed from the game, the spot is free again by itself.
func claim(who: Node) -> bool:
	if not is_free(who):
		return false
	if user != who:
		user = who
		who.tree_exiting.connect(leave.bind(who), CONNECT_ONE_SHOT)
		claimed.emit(who)
	return true


## Gives it back. Does nothing when this character doesn't have it, so it is safe to call always.
func leave(who: Node) -> void:
	if not user or user != who:
		return
	user = null
	if who.tree_exiting.is_connected(leave.bind(who)):
		who.tree_exiting.disconnect(leave.bind(who))
	_wait = rest
	set_physics_process(_wait > 0.0)
	left.emit(who)


## For BcSave.
func save_state() -> Dictionary:
	return {"enabled": enabled, "wait": _wait, "user": BcSave.path_of(user)}


func load_state(state: Dictionary) -> void:
	leave(user)
	enabled = true
	_wait = 0.0
	var who := BcSave.node_at(state.get("user", ""))
	if who:
		claim(who)
	enabled = state.get("enabled", true)
	_wait = state.get("wait", 0.0)
	set_physics_process(_wait > 0.0)


## All of one kind that are in the game now.
static func all(of: StringName, tree: SceneTree) -> Array[BcSpot]:
	var spots: Array[BcSpot] = []
	spots.assign(tree.get_nodes_in_group(_group(of)))
	return spots


## The nearest that this character could claim, in a straight line. Empty: there is none.
static func nearest(of: StringName, who: Node3D, within := INF) -> BcSpot:
	var best: BcSpot = null
	var least := within
	for spot in all(of, who.get_tree()):
		var distance := spot.global_position.distance_to(who.global_position)
		if distance < least and spot.is_free(who):
			least = distance
			best = spot
	return best
