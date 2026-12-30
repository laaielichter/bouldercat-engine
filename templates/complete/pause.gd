extends CanvasLayer
## Stops the game and shows a menu. Put pause.tscn in the scene of your game; it needs nothing else.

const MENU := "res://menu.tscn"
const SLOT := "game"

@onready var menu: Control = $Menu
@onready var settings: Control = $SettingsPanel


func _ready() -> void:
	hide()
	$Menu/Box/Rows/Resume.pressed.connect(resume)
	$Menu/Box/Rows/Settings.pressed.connect(_on_settings_pressed)
	$Menu/Box/Rows/Leave.pressed.connect(_on_leave_pressed)
	settings.closed.connect(_on_settings_closed)
	Input.joy_connection_changed.connect(_on_joy_connection_changed)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("pause"):
		get_viewport().set_input_as_handled()
		if visible:
			resume()
		else:
			pause()


func pause() -> void:
	if get_tree().paused:
		return # Something else stopped the game, such as its end.
	get_tree().paused = true
	show()
	menu.show()
	settings.hide()
	$Menu/Box/Rows/Resume.grab_focus()


func resume() -> void:
	hide()
	get_tree().paused = false


func _on_settings_pressed() -> void:
	menu.hide()
	settings.open()


func _on_settings_closed() -> void:
	settings.hide()
	menu.show()
	$Menu/Box/Rows/Settings.grab_focus()


func _on_leave_pressed() -> void:
	BcSave.save_game(SLOT)
	get_tree().paused = false
	get_tree().change_scene_to_file(MENU)


# The battery of the gamepad is empty.
func _on_joy_connection_changed(_device: int, connected: bool) -> void:
	if not connected:
		pause()
