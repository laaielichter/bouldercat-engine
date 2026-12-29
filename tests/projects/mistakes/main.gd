extends Node2D
## A game with mistakes that only show when somebody does something unusual. For the tests of fuzz.

var coins := 1
var bought: Array[String] = []


func _ready() -> void:
	add_to_group("agent")
	$Hud/Shop.pressed.connect(_buy)


# The first time is fine. Whoever tests this by hand stops there.
func _buy() -> void:
	coins -= 1
	bought.append("hat")


func agent_state() -> Dictionary:
	return {"coins": coins, "player": $Player.position}


func agent_rules() -> Dictionary:
	return {"there is never a debt": coins >= 0}
