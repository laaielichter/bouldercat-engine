extends Node

var gold := 12
var player_name := "Mia"
var shown: Array = []

@onready var talk: BcTalk = $Talk


func _ready() -> void:
	talk.said.connect(func(who: String, text: String, mood: String) -> void: shown.append([who, text, mood] if mood else [who, text]))
	talk.asked.connect(func(choices: Array[String]) -> void: shown.append(choices))
	talk.happened.connect(func(what: String, with: Array) -> void: shown.append({what: with}))
	talk.ended.connect(func() -> void: shown.append("ended"))
	talk.happened.connect(_on_happened)


func _on_happened(what: String, _with: Array) -> void:
	if what == "fall_in":
		talk.start("res://talks/ferry.talk", "in_the_water")


## What was shown since the last time.
func new() -> Array:
	var all := shown
	shown = []
	return all
