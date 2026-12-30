extends Control
## The settings, for the start menu and the pause menu. What they do is in settings.gd.

signal closed

const NAMES := { # Of the actions in Settings.CONTROLS.
	"move_up": "Up",
	"move_down": "Down",
	"move_left": "Left",
	"move_right": "Right",
	"pause": "Pause",
}
const PAD := ["A", "B", "X", "Y", "Back", "Guide", "Start", "L3", "R3", "LB", "RB", "D-pad up", "D-pad down", "D-pad left", "D-pad right"]
const STICKS := [["Stick left", "Stick right"], ["Stick up", "Stick down"], ["R-stick left", "R-stick right"], ["R-stick up", "R-stick down"], ["LT", "LT"], ["RT", "RT"]]

var _waits_for := "" # The action that gets another key.
var _waits_for_key := true

@onready var pages: TabContainer = %Pages
@onready var controls: GridContainer = %Controls
@onready var language: Button = %Language


func _ready() -> void:
	for what: String in ["music", "sound", "shaking"]:
		var slider: HSlider = get_node("%" + what.capitalize())
		slider.value = Settings.values[what]
		slider.value_changed.connect(func(value: float) -> void: _on_slider_changed(what, value))
	%Fullscreen.button_pressed = Settings.values.fullscreen
	%Fullscreen.toggled.connect(func(on: bool) -> void: Settings.set_value("fullscreen", on))
	language.pressed.connect(_on_language_pressed)
	%Reset.pressed.connect(_on_reset_pressed)
	pages.tab_changed.connect(func(tab: int) -> void: %Reset.visible = pages.get_tab_control(tab) == controls)
	%Back.pressed.connect(func() -> void: closed.emit())
	for action: String in Settings.CONTROLS:
		var name_ := Label.new()
		name_.text = NAMES[action]
		name_.size_flags_horizontal = SIZE_EXPAND_FILL
		controls.add_child(name_)
		for is_key: bool in [true, false]:
			var button := Button.new()
			button.name = action + ("_key" if is_key else "_pad")
			button.auto_translate_mode = AUTO_TRANSLATE_MODE_DISABLED
			button.custom_minimum_size.x = 120.0
			button.pressed.connect(_on_control_pressed.bind(action, is_key))
			controls.add_child(button)
	_show_values()


func open() -> void:
	show()
	pages.current_tab = 0
	pages.get_tab_bar().grab_focus()


func _notification(what: int) -> void:
	if what == NOTIFICATION_TRANSLATION_CHANGED and is_node_ready():
		_show_values()


func _show_values() -> void:
	language.text = TranslationServer.get_language_name(Settings.language())
	for action: String in Settings.CONTROLS:
		for is_key: bool in [true, false]:
			var button: Button = controls.get_node(action + ("_key" if is_key else "_pad"))
			var waits := _waits_for == action and _waits_for_key == is_key
			button.text = tr("Press ...") if waits else name_of(Settings.event_of(action, is_key))


## What is written on the key or button.
func name_of(event: InputEvent) -> String:
	if event is InputEventKey:
		var code: Key = event.physical_keycode
		if DisplayServer.get_name() in ["Windows", "macOS", "X11", "Wayland"]: # Where W is on this keyboard there may be a Z.
			code = DisplayServer.keyboard_get_keycode_from_physical(code)
		return OS.get_keycode_string(code)
	if event is InputEventJoypadButton:
		return tr(PAD[event.button_index]) if event.button_index < PAD.size() else tr("Button %d") % event.button_index
	if event is InputEventJoypadMotion:
		return tr(STICKS[event.axis][int(event.axis_value > 0.0)]) if event.axis < STICKS.size() else tr("Stick %d") % event.axis
	return "-"


func _on_slider_changed(what: String, value: float) -> void:
	Settings.set_value(what, value)
	Sounds.play("focus") # So that the player hears how loud it is.


func _on_language_pressed() -> void:
	var all := Settings.languages()
	Settings.set_value("language", all[(all.find(Settings.language()) + 1) % all.size()])


func _on_reset_pressed() -> void:
	Settings.reset_controls()
	_show_values()


func _on_control_pressed(action: String, is_key: bool) -> void:
	_waits_for = action
	_waits_for_key = is_key
	_show_values()


# Before the menu itself gets it, because the arrows and A may be what the player chooses.
func _input(event: InputEvent) -> void:
	if not is_visible_in_tree():
		return
	if _waits_for:
		var is_stick: bool = event is InputEventJoypadMotion and absf(event.axis_value) > 0.6
		if event is InputEventKey and event.pressed and event.physical_keycode == KEY_ESCAPE and _waits_for != "pause":
			_waits_for = ""
		elif _waits_for_key and event is InputEventKey and event.pressed and not event.echo or not _waits_for_key and (event is InputEventJoypadButton and event.pressed or is_stick):
			var chosen: InputEvent = Settings.from_numbers(Settings.to_numbers(event)) # Without what else was held.
			Settings.rebind(_waits_for, chosen)
			_waits_for = ""
		elif event is InputEventMouseMotion or event is InputEventJoypadMotion or not event.is_pressed():
			return
		_show_values()
		get_viewport().set_input_as_handled()
	elif event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		closed.emit()
