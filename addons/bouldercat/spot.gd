class_name BcSpot
extends Node3D
## A place that one character at a time can use: a seat, a lever, a bed, a place behind a wall. What Unreal calls a Smart
## Object. Put it where the feet go, with its -Z the way to look. A bench for three has three. See docs/gameplay.md.
## For 2D games there is BcSpot2D.

@warning_ignore_start("unused_signal") # claiming.gd emits them.
signal claimed(who: Node)
## Not in use anymore. It can be claimed again after "rest" seconds.
signal left(who: Node)
@warning_ignore_restore("unused_signal")

const _Claiming := preload("claiming.gd")

## What it is for, such as "sit". BcSearch.spots() and nearest() look for it.
@export var kind: StringName = &"":
	set(value):
		if is_inside_tree():
			remove_from_group(_Claiming.group_of(kind))
			add_to_group(_Claiming.group_of(value))
		kind = value
## Whether it can be claimed at all. Turning it off doesn't send away who is there.
@export var enabled := true
## So many seconds after someone left nobody can claim it.
@export_range(0.0, 3600.0) var rest := 0.0

## Who has it now. Empty: nobody.
var user: Node:
	get:
		return _claiming.user

var _claiming := _Claiming.new(self)


func _enter_tree() -> void:
	add_to_group(_Claiming.group_of(kind))


func _ready() -> void:
	set_physics_process(_claiming._wait > 0.0)


func _exit_tree() -> void:
	leave(user)


func _physics_process(delta: float) -> void:
	_claiming.step(delta)


## Whether this one could claim it now. What someone has already is free for them.
func is_free(who: Node = null) -> bool:
	return _claiming.is_free(who)


## Keeps it for this character, from before it walks there until leave(). False: someone else was first.
## When the character is removed from the game, the spot is free again by itself.
func claim(who: Node) -> bool:
	return _claiming.claim(who)


## Gives it back. Does nothing when this character doesn't have it, so it is safe to call always.
func leave(who: Node) -> void:
	_claiming.leave(who)


## For BcSave.
func save_state() -> Dictionary:
	return _claiming.save_state()


func load_state(state: Dictionary) -> void:
	_claiming.load_state(state)


## All of one kind that are in the game now.
static func all(of: StringName, tree: SceneTree) -> Array[BcSpot]:
	var spots: Array[BcSpot] = []
	spots.assign(tree.get_nodes_in_group(_Claiming.group_of(of)).filter(func(spot: Node) -> bool: return spot is BcSpot))
	return spots


## The nearest that this character could claim, in a straight line. Empty: there is none.
static func nearest(of: StringName, who: Node3D, within := INF) -> BcSpot:
	return _Claiming.nearest(all(of, who.get_tree()), who, within)
