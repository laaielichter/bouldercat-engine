class_name BcState
extends Node
## One thing a character can be doing, in a BcStateTree. Extend it, and write only the functions you need. A state with
## states below it is a group: the first of them that is wanted runs with it. See docs/gameplay.md.

enum { RUNNING, DONE }

## The state to go to when this one is done. Empty: the tree chooses again from the top.
@export var next: BcState

## Who this is about: the owner of the tree, usually the character.
var actor: Node


## Whether this state should run now. The first wanted state wins, so put what matters most on top.
func wanted() -> bool:
	return true


func enter() -> void:
	pass


## Every physics frame. Give DONE when it is finished, otherwise RUNNING.
func run(_delta: float) -> int:
	return RUNNING


func leave() -> void:
	pass
