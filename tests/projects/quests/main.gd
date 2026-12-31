extends Node

var gold := 2
var player_name := "Mia"
var rain := false
var shown: Array = []

@onready var talk: BcTalk = $Talk
@onready var quests: BcQuests = $Quests
@onready var inventory: BcInventory = $Inventory


func _ready() -> void:
	quests.began.connect(func(quest: String) -> void: shown.append("began " + quest))
	quests.went_on.connect(func(quest: String) -> void: shown.append("went on " + quest))
	quests.finished.connect(func(quest: String) -> void: shown.append("finished " + quest))
	quests.failed.connect(func(quest: String) -> void: shown.append("failed " + quest))
	quests.happened.connect(func(what: String, with: Array) -> void: shown.append({what: with}))


## What was told since the last time.
func new() -> Array:
	var all := shown
	shown = []
	return all


func catch_fish() -> void:
	quests.tell("catch", "fish")


func arrive(place: String) -> void:
	quests.tell("reach", place) # Such as "mill" or "river".
