extends RefCounted


# As a real key does it, so that both Input and _input() notice.
func _hold(action: String, pressed: bool) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = pressed
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _start(t) -> Node:
	t.tree.paused = false
	_hold("pause", false)
	return await t.scene("res://main.tscn")


func _press(t) -> void:
	_hold("pause", true)
	await t.frames(3)
	_hold("pause", false)
	await t.frames(3)


func _moves(t, main: Node) -> bool:
	var before: float = main.get_node("Ball").position.x
	await t.frames(20)
	return main.get_node("Ball").position.x > before + 5.0


func _menu(t, main: Node) -> Node:
	var menu := main.find_child("PauseMenu", true, false)
	t.ok(menu != null, "there is a node PauseMenu")
	return menu


func test_start(t) -> void:
	var main := await _start(t)
	var menu := _menu(t, main)
	if menu:
		t.ok(not menu.visible, "the menu is hidden at the start")
	t.ok(await _moves(t, main), "the ball moves")


func test_pause_and_go_on(t) -> void:
	var main := await _start(t)
	await _press(t)
	t.ok(not await _moves(t, main), "the ball stands still")
	await _press(t)
	t.ok(await _moves(t, main), "the ball moves again")
	t.tree.paused = false


func test_menu_follows(t) -> void:
	var main := await _start(t)
	var menu := _menu(t, main)
	if menu:
		await _press(t)
		t.ok(menu.visible, "visible while paused")
		await _press(t)
		t.ok(not menu.visible, "hidden afterwards")
	t.tree.paused = false


func test_resume_button(t) -> void:
	var main := await _start(t)
	var menu := _menu(t, main)
	if menu:
		await _press(t)
		var button := menu.find_child("Resume", true, false) as Button
		t.ok(button != null, "there is a button Resume")
		if button:
			t.eq(button.text, "Resume")
			t.ok(Rect2(0, 0, 640, 360).encloses(button.get_global_rect()), "inside the screen: %s" % button.get_global_rect())
			t.ok(button.size.x >= 80.0 and button.size.y >= 24.0, "large enough: %s" % button.size)
			t.ok(button.is_visible_in_tree() and button.can_process(), "it can be pressed while the game is paused")
			button.pressed.emit()
			await t.frames(3)
			t.ok(not menu.visible, "the menu goes away")
			t.ok(await _moves(t, main), "the ball moves again")
	t.tree.paused = false
