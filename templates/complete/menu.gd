extends Control
## The first thing a player sees. The game itself is level.tscn: put your own scene there.

const GAME := "res://level.tscn"
const SLOT := "game" # The file of the saved game, see BcSave.

@onready var main: Control = $Main
@onready var settings: Control = $SettingsPanel
@onready var credits: Control = $CreditsPanel


func _ready() -> void:
	add_to_group("agent")
	$Main/Rows/Continue.visible = BcSave.slots().any(func(slot: Dictionary) -> bool: return slot.slot == SLOT)
	$Main/Rows/Quit.visible = not OS.has_feature("web")
	$Main/Rows/Continue.pressed.connect(_on_continue_pressed)
	$Main/Rows/NewGame.pressed.connect(func() -> void: get_tree().change_scene_to_file(GAME))
	$Main/Rows/Settings.pressed.connect(func() -> void: _show(settings))
	$Main/Rows/Credits.pressed.connect(func() -> void: _show(credits))
	$Main/Rows/Quit.pressed.connect(func() -> void: get_tree().quit())
	settings.closed.connect(func() -> void: _show(main, $Main/Rows/Settings))
	credits.closed.connect(func() -> void: _show(main, $Main/Rows/Credits))
	_show(main, $Main/Rows/Continue if $Main/Rows/Continue.visible else $Main/Rows/NewGame)


# One page at a time. Something always has the focus, or a gamepad can't choose anything.
func _show(page: Control, first: Control = null) -> void:
	for one: Control in [main, settings, credits]:
		one.visible = one == page
	if first:
		first.grab_focus()
	else:
		page.open()


func _on_continue_pressed() -> void:
	if BcSave.load_game(SLOT) != OK: # The file is broken, or of a newer version.
		$Main/Rows/Continue.hide()
		$Main/Rows/NewGame.grab_focus()


func agent_state() -> Dictionary:
	return {"page": "settings" if settings.visible else "credits" if credits.visible else "menu"}
