extends Control
## Who made it. Godot may be used for free, but its license has to be somewhere in the game: this is that place.

signal closed

const MADE_BY := """[b]Stars and saws[/b]

Made by you

[b]Engine[/b]

Bouldercat Engine, based on Godot 4.8
"""

@onready var text: RichTextLabel = %Text


func _ready() -> void:
	%Back.pressed.connect(func() -> void: closed.emit())


func open() -> void:
	show()
	if text.get_parsed_text().is_empty():
		text.append_text(MADE_BY)
		text.add_text("\n" + Engine.get_license_text() + "\n")
		_add_the_parts_of_godot()
	text.scroll_to_line(0)
	%Back.grab_focus()


func _add_the_parts_of_godot() -> void:
	for part in Engine.get_copyright_info():
		text.add_text("\n%s\n" % part.name)
		for piece: Dictionary in part.parts:
			text.add_text("© %s\n%s\n" % ["\n© ".join(piece.copyright), piece.license])
	var licenses := Engine.get_license_info()
	for license: String in licenses:
		text.add_text("\n%s\n\n%s\n" % [license, licenses[license]])


func _process(delta: float) -> void:
	if is_visible_in_tree(): # The arrows or the stick scroll. There is only one button, so they have nothing else to do.
		var way := Input.get_axis("ui_up", "ui_down")
		if way:
			text.get_v_scroll_bar().value += way * 500.0 * delta


func _input(event: InputEvent) -> void:
	if is_visible_in_tree() and event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		closed.emit()
