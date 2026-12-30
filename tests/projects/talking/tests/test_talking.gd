extends RefCounted

const FERRY := "res://talks/ferry.talk"


func begin(t, file := FERRY, place := "") -> Node:
	var main: Node = await t.scene("res://main.tscn")
	t.ok(main.talk.start(file, place))
	return main


func test_a_conversation_with_choices(t) -> void:
	var main := await begin(t)
	var talk: BcTalk = main.talk
	t.eq(main.new(), [["Joe", "Good morning, Mia!"]])
	talk.next()
	t.eq(main.new(), [["Joe", "Shall I take you across? That is 5 gold, and you have 12."], ["Here you are.", "That is a lot of money.", "Goodbye."]])
	t.eq(talk.current().choices.size(), 3)
	talk.next() # Does nothing: the player has to choose.
	t.eq(main.new(), [])
	talk.choose(1)
	t.eq(main.new(), [["Joe", "The water is cold, too."]])
	talk.next()
	t.eq(main.new(), [["", "if you wait any longer, it gets dark."]])
	talk.next()
	t.eq(main.new(), [["Joe", "You again, Mia.", "tired"]])
	talk.next()
	t.eq(main.new()[1], ["Here you are.", "Goodbye."]) # The other one was for once.
	talk.choose(0)
	t.eq(main.gold, 7)
	t.eq(main.new(), [{"pay": [5, "Joe"]}, ["The boat creaks", "this can't be right."]])
	talk.next()
	t.eq(main.new(), [{"open_gate": []}, ["", "Joe says: \"We are there.\""]])
	talk.next()
	t.eq(main.new(), ["ended"])
	t.ok(not talk.is_talking() and talk.current().is_empty())
	t.eq(talk.values, {"met_joe": true})


func test_conditions(t) -> void:
	var main := await begin(t)
	var talk: BcTalk = main.talk
	for value: Array in [["text", true], ["", false], [null, false], [0, false], [0.0, false], [2, true], [true, true], [false, false]]:
		t.eq(BcTalk._is_true(value[0]), value[1], var_to_str(value[0]))
	t.eq([BcTalk._is_same(null, "done"), BcTalk._is_same(null, ""), BcTalk._is_same("done", null)], [false, true, false]) # What was never set.
	talk.stop()
	talk.values.met_anna = true
	talk.start(FERRY)
	talk.next()
	t.eq(main.new()[-1], ["Here you are.", "That is a lot of money.", "I am a friend of Anna.", "Goodbye."])
	talk.choose(2)
	t.eq(main.new(), [["Joe", "Then it is free!", "glad"]])
	talk.stop()
	main.gold = 0
	talk.start(FERRY)
	talk.next()
	t.eq(main.new()[-1], ["", "He looks at your empty hands."])
	main.gold = 3
	talk.start(FERRY)
	talk.next()
	t.eq(main.new()[-1], ["Joe", "Come back when you have 5 gold."])
	# An event that begins another conversation.
	talk.start(FERRY, "jump")
	t.eq(main.new(), [{"fall_in": []}, ["Joe", "Look out!", "angry"]])


func test_saving_in_the_middle(t) -> void:
	var main := await begin(t)
	main.talk.next()
	main.gold = 8
	var asked: Array = main.new()[-1]
	BcSave.save_game("a")
	main.talk.stop()
	BcSave.load_game("a")
	await t.tree.scene_changed
	await t.tree.process_frame
	main = t.tree.current_scene
	t.eq(main.new(), [["Joe", "Shall I take you across? That is 5 gold, and you have 12."], asked])
	main.talk.choose(1)
	t.eq(main.new(), [["Joe", "The water is cold, too."]])


func test_formulas(t) -> void:
	var main := await begin(t)
	var talk: BcTalk = main.talk
	talk.values = {"a": 7, "b": 2.5, "c": "x", "yes": true}
	for pair: Array in [["a + b * 2", 12.0], ["(a + 1) * 2", 16], ["a - 1 - 1", 5], ["-a + 1", -6], ["a / 2", 3.5], ["a % 4", 3], ["c + \"y\"", "xy"], ["c == \"x\" and a > 6", true],
			["not yes or a <= 7", true], ["not a == 7", false], ["nothing", null], ["nothing == false", true], ["nothing + 1", 1], ["c == 1", false], ["yes && !nothing", true]]:
		var formula := BcTalk._Formula.new()
		t.eq(formula.read(pair[0]), "", pair[0])
		t.eq(talk._value(formula.made, 1), pair[1], pair[0])
	for text: String in ["", "a +", "(a", "a b", "a = 1", "quit()", "OS.execute(1)", "[1]", "a.b", "\"x", "not", "visits()", "((((((((((((((((((((((((((((((((((((1"]:
		t.ok(BcTalk._Formula.new().read(text) != "", text)


func test_values_are_not_properties_of_the_engine(t) -> void:
	var main := await begin(t)
	var file := FileAccess.open("user://strange.talk", FileAccess.WRITE)
	file.store_string("== start\nset name = \"Evil\"\nset script = 0\nset process_mode = 4\n: {name}\n-> end\n")
	file.close()
	main.talk.start("user://strange.talk")
	t.eq(main.name, &"Main")
	t.ok(main.get_script() != null)
	t.eq(main.talk.current().text, "Evil")


func test_translated(t) -> void:
	t.ok("Shall I take you across? That is 5 gold, and you have {gold}." in BcTalk.texts_in(FERRY))
	t.ok("Goodbye." in BcTalk.texts_in(FERRY) and "Joe" in BcTalk.texts_in(FERRY))
	var dutch := Translation.new()
	dutch.locale = "nl"
	dutch.add_message("Good morning, {player_name}!", "Goedemorgen, {player_name}!")
	TranslationServer.add_translation(dutch)
	var before := TranslationServer.get_locale()
	TranslationServer.set_locale("nl")
	var main := await begin(t)
	t.eq(main.new(), [["Joe", "Goedemorgen, Mia!"]])
	TranslationServer.set_locale(before)
	TranslationServer.remove_translation(dutch)
