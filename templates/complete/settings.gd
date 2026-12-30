extends Node
## What the player chose, kept in user://settings.cfg. For one more setting: a line in START, what it does in _apply(), and a
## row in settings_panel.tscn.

const FILE := "user://settings.cfg"
const START := {
	"music": 0.6,
	"sound": 0.8,
	"shaking": 1.0, # Some players get sick of a camera that shakes.
	"fullscreen": false,
	"language": "", # As on the computer.
}
## The actions that the player can give another key or button.
const CONTROLS := ["move_up", "move_down", "move_left", "move_right", "pause"]

var values := START.duplicate()

var _is_changed := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	_read()
	get_window().size_changed.connect(_fit)
	_fit()


# On a phone that is held upright everything is made larger. No page is wider than this.
func _fit() -> void:
	var window := get_window()
	window.content_scale_size = Vector2i(490, 640) if window.size.x < window.size.y else Vector2i(640, 360)


func set_value(what: String, value: Variant) -> void:
	values[what] = value
	_apply(what)
	_save_soon()


## All languages the game has, English first: that is what the texts in the scenes are written in.
func languages() -> PackedStringArray:
	var result := PackedStringArray(["en"])
	for language in TranslationServer.get_loaded_locales():
		if language not in result:
			result.append(language)
	return result


func language() -> String:
	var now: String = values.language if values.language else TranslationServer.get_locale().get_slice("_", 0)
	return now if now in languages() else "en"


## Gives an action another key, or another button or stick. Whatever used that already gets the old one in its place.
func rebind(action: String, event: InputEvent) -> void:
	var old := event_of(action, event is InputEventKey)
	for other: String in CONTROLS:
		if other != action and InputMap.action_has_event(other, event):
			_remove(other, event is InputEventKey)
			if old:
				InputMap.action_add_event(other, old)
	_remove(action, event is InputEventKey)
	InputMap.action_add_event(action, event)
	_save_soon()


func reset_controls() -> void:
	InputMap.load_from_project_settings()
	_save_soon()


## The first key of an action, or its first button or stick. null when there is none.
func event_of(action: String, is_key: bool) -> InputEvent:
	for event in InputMap.action_get_events(action):
		if event is InputEventKey == is_key:
			return event
	return null


func _remove(action: String, is_key: bool) -> void:
	for event in InputMap.action_get_events(action):
		if event is InputEventKey == is_key:
			InputMap.action_erase_event(action, event)


func _apply(what: String) -> void:
	match what:
		"music", "sound":
			var bus := AudioServer.get_bus_index("Music" if what == "music" else "Sound")
			AudioServer.set_bus_volume_linear(bus, values[what])
		"shaking":
			BcShake.amount = values.shaking
		"fullscreen":
			var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if values.fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
			if (DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN) != values.fullscreen:
				DisplayServer.window_set_mode(mode)
		"language":
			TranslationServer.set_locale(language())


#region the file

func _read() -> void:
	var file := ConfigFile.new()
	file.load(FILE) # Without a file everything stays as in START.
	for what: String in START:
		var value: Variant = file.get_value("settings", what, START[what])
		if typeof(value) == typeof(START[what]): # The player may have changed the file.
			values[what] = value
		_apply(what)
	for action in CONTROLS:
		var events: Variant = file.get_value("controls", action, [])
		if events is Array and not events.is_empty():
			InputMap.action_erase_events(action)
			for numbers: Variant in events:
				var event := from_numbers(numbers) if numbers is Array else null
				if event:
					InputMap.action_add_event(action, event)


# A slider changes many times per second, so not every time.
func _save_soon() -> void:
	if not _is_changed:
		_is_changed = true
		await get_tree().create_timer(0.5).timeout
		save()


func _exit_tree() -> void:
	save()


func save() -> void:
	if not _is_changed:
		return
	_is_changed = false
	var file := ConfigFile.new()
	for what: String in values:
		file.set_value("settings", what, values[what])
	for action: String in CONTROLS:
		file.set_value("controls", action, InputMap.action_get_events(action).map(to_numbers))
	file.save(FILE)


# As numbers, so that the file holds no objects.
func to_numbers(event: InputEvent) -> Array:
	if event is InputEventKey:
		return ["key", event.physical_keycode if event.physical_keycode else event.keycode]
	if event is InputEventJoypadButton:
		return ["button", event.button_index]
	if event is InputEventJoypadMotion:
		return ["stick", event.axis, signf(event.axis_value)]
	return []


func from_numbers(numbers: Array) -> InputEvent:
	match numbers:
		["key", var code]:
			var key := InputEventKey.new()
			key.physical_keycode = int(code) as Key
			return key
		["button", var index]:
			var button := InputEventJoypadButton.new()
			button.button_index = int(index) as JoyButton
			return button
		["stick", var axis, var side]:
			var stick := InputEventJoypadMotion.new()
			stick.axis = int(axis) as JoyAxis
			stick.axis_value = float(side)
			return stick
	return null

#endregion
