extends RefCounted


# Everything in these tests is done as a player does it: with a button of the gamepad, a key or the mouse.
func pad(t, button: String) -> void:
	await t.step({"frames": 2, "gamepad": {"buttons": [button]}})
	await t.step({"frames": 2})


func menu(t) -> Control:
	return await t.scene("res://menu.tscn")


func level(t) -> Node:
	var main: Node = await t.scene("res://level.tscn")
	await t.frames(2)
	return main


# After each test the settings are as they were.
func after_each() -> void:
	for what: String in Settings.START:
		Settings.set_value(what, Settings.START[what])
	Settings.reset_controls()
	BcSave.remove("game")


func test_the_whole_way_with_a_gamepad(t) -> void:
	await menu(t)
	await t.layout()
	t.ok(not t.tree.current_scene.get_node("Main/Rows/Continue").visible, "there is nothing to go on with")
	await pad(t, "a")
	await t.until(func() -> bool: return t.tree.current_scene != null and t.tree.current_scene.name == "Level", 60)
	var game: Node = t.tree.current_scene
	game.player.position = game.things.get_child(0).position
	await t.frames(3)
	t.eq(game.stars, 1)
	await pad(t, "start")
	t.ok(t.tree.paused, "start stops the game")
	await t.layout()
	var before: Vector2 = game.saws.get_child(0).position
	await t.frames(10)
	t.eq(game.saws.get_child(0).position, before, "nothing moves")
	await pad(t, "dpad_down")
	await pad(t, "dpad_down")
	await pad(t, "a")
	await t.until(func() -> bool: return t.tree.current_scene != null and t.tree.current_scene.name == "Menu", 60)
	t.ok(not t.tree.paused, "it goes on")
	t.eq(t.tree.root.gui_get_focus_owner().name, &"Continue")
	await pad(t, "a")
	await t.until(func() -> bool: return t.tree.current_scene != null and t.tree.current_scene.name == "Level", 60)
	await t.frames(2)
	game = t.tree.current_scene
	t.eq([game.stars, game.things.get_child_count()], [1, 9], "as it was")


func test_every_page_goes_back_with_escape_and_b(t) -> void:
	var main := await menu(t)
	for page: String in ["Settings", "Credits"]:
		for way: Dictionary in [{"keys": ["Escape"]}, {"gamepad": {"buttons": ["b"]}}]:
			var button: Button = main.get_node("Main/Rows/" + page)
			var place := button.get_global_transform_with_canvas() * (button.size / 2.0)
			await t.step({"mouse": {"x": place.x, "y": place.y, "click": "left"}})
			await t.frames(2)
			t.ok(main.get_node(page + "Panel").visible, page)
			await t.layout()
			await t.step(way)
			await t.frames(1)
			t.ok(main.main.visible, "back from " + page)
			t.eq(t.tree.root.gui_get_focus_owner(), button)


func test_settings_are_kept(t) -> void:
	Settings.set_value("music", 0.3)
	Settings.set_value("shaking", 0.0)
	Settings.set_value("language", "nl")
	Settings.save()
	t.near(AudioServer.get_bus_volume_linear(AudioServer.get_bus_index("Music")), 0.3, 0.001)
	t.eq(BcShake.amount, 0.0)
	# As when the game starts again.
	Settings.values = Settings.START.duplicate()
	Settings._read()
	t.near(Settings.values.music, 0.3)
	t.eq([Settings.values.shaking, Settings.language()], [0.0, "nl"])
	t.eq(tr("Continue"), "Verder spelen")


func test_a_broken_file_does_no_harm(t) -> void:
	for text: String in ["[settings]\nmusic=\"loud\"\nfullscreen=3\n[controls]\nmove_up=[[1], [\"key\"], 5, [\"key\", 90]]\n", "nonsense ["]:
		var file := FileAccess.open(Settings.FILE, FileAccess.WRITE)
		file.store_string(text)
		file.close()
		Settings.values = Settings.START.duplicate()
		Settings._read()
		t.eq(Settings.values, Settings.START)
	t.eq(Settings.event_of("move_up", true).physical_keycode, KEY_Z, "what is right is used")


func test_another_key(t) -> void:
	var main := await menu(t)
	main.get_node("Main/Rows/Settings").pressed.emit()
	main.settings.pages.current_tab = 1
	await t.frames(2)
	await t.layout()
	var button: Button = main.settings.controls.get_node("move_up_key")
	for key: String in ["I", "D"]: # D is in use for going to the right.
		button.grab_focus()
		await t.step({"frames": 1, "keys": ["Enter"]})
		await t.step({"frames": 1})
		await t.step({"frames": 1, "keys": [key]})
		await t.step({"frames": 1})
		t.eq(button.text, key)
	t.eq(main.settings.controls.get_node("move_right_key").text, "I", "it got what the other had")
	await t.step({"frames": 1, "keys": ["D"]})
	t.ok(Input.is_action_pressed("move_up") and not Input.is_action_pressed("move_right"), "D goes up now")
	Settings._save_soon()
	Settings.save()
	InputMap.load_from_project_settings()
	Settings._read()
	t.eq([Settings.event_of("move_up", true).physical_keycode, Settings.event_of("move_right", true).physical_keycode], [KEY_D, KEY_I], "kept")
	t.eq(Settings.event_of("move_up", false).button_index, JOY_BUTTON_DPAD_UP, "the gamepad is as it was")


func test_the_end(t) -> void:
	var game := await level(t)
	BcSave.save_game("game")
	for star: Node2D in game.things.get_children():
		game._on_star_touched(game.player, star)
	await t.frames(2)
	t.ok(game.agent_done() and game.ending.visible and t.tree.paused, "it ends")
	t.eq(BcSave.slots().size(), 0, "there is nothing to go on with")
	await t.layout()
	await pad(t, "start")
	t.ok(not game.get_node("Pause").visible, "no menu over the end")
	var ended := game.get_instance_id()
	await pad(t, "a")
	await t.until(func() -> bool: return t.tree.current_scene != null and t.tree.current_scene.get_instance_id() != ended, 60)
	await t.frames(2)
	t.eq([t.tree.current_scene.stars, t.tree.paused], [0, false], "and begins again")


func test_all_texts_are_in_dutch(t) -> void:
	var dutch: Translation = load("res://texts/nl.po")
	for scene: String in ["res://menu.tscn", "res://level.tscn"]:
		var main: Node = await t.scene(scene)
		for node in main.find_children("*", "Control", true, false):
			var text: String = node.text if node is Label or node is Button else ""
			if text and node.auto_translate_mode != Node.AUTO_TRANSLATE_MODE_DISABLED and node.name != &"Score":
				t.ok(dutch.get_message(text) != &"", "'%s' is in nl.po" % text)
		main.free()
	var panel: Script = load("res://settings_panel.gd")
	for names: Array in panel.STICKS + [panel.PAD]:
		for text: String in names:
			t.ok(" " not in text or dutch.get_message(text) != &"", "'%s' is in nl.po" % text)
