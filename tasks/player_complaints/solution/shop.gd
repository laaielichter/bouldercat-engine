extends Control
## Between two nights.

signal closed

const PRICES := {"boots": 5, "sword": 8, "heart": 3}

@onready var _buttons: Dictionary[String, Button] = {"boots": $List/Boots, "sword": $List/Sword, "heart": $List/Heart}


func _ready() -> void:
	hide()
	for what: String in _buttons:
		_buttons[what].pressed.connect(_buy.bind(what))
	$List/Close.pressed.connect(_on_close_pressed)


func open() -> void:
	_refresh()
	show()


func _refresh() -> void:
	_buttons.boots.disabled = Game.coins < PRICES.boots or Game.boots >= Game.MOST_UPGRADES
	_buttons.sword.disabled = Game.coins < PRICES.sword or Game.sword >= Game.MOST_UPGRADES
	_buttons.heart.disabled = Game.coins < PRICES.heart or Game.hearts >= Game.MOST_HEARTS


func _buy(what: String) -> void:
	Game.coins -= PRICES[what]
	match what:
		"boots":
			Game.boots += 1
		"sword":
			Game.sword += 1
		"heart":
			Game.hearts += 1
	_refresh()


func _on_close_pressed() -> void:
	hide()
	closed.emit()
