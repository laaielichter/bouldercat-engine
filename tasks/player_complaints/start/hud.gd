extends Control

var night := 1:
	set(value):
		night = value
		_show()


func _ready() -> void:
	Game.changed.connect(_show)


func _process(_delta: float) -> void:
	if Input.is_action_just_pressed("pause"):
		get_tree().paused = not get_tree().paused
		$Paused.visible = get_tree().paused


func say(text: String) -> void:
	$Message.text = text


func _show() -> void:
	$Line.text = "Night %d    Hearts %d    Coins %d" % [night, Game.hearts, Game.coins]
