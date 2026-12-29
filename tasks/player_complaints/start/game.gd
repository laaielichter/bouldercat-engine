extends Node
## What the player has. Every screen looks here.

signal changed

const MOST_HEARTS := 3
const MOST_UPGRADES := 3

var coins := 0:
	set(value):
		coins = value
		changed.emit()
var hearts := MOST_HEARTS:
	set(value):
		hearts = value
		changed.emit()
var boots := 0
var sword := 0


func new_game() -> void:
	boots = 0
	sword = 0
	coins = 0
	hearts = MOST_HEARTS


func walking_speed() -> float:
	return 90.0 + 15.0 * boots


func damage() -> int:
	return 1 + sword
