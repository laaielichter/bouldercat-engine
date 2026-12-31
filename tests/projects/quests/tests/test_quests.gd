extends RefCounted


func open(t) -> Node:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(2)
	return main


func goals(main: Node, quest: String) -> Array:
	return main.quests.about(quest).goals.map(func(goal: Dictionary) -> String: return "%s %d/%d%s" % [goal.text, goal.now, goal.of, " done" if goal.done else ""])


func test_a_quest_from_begin_to_end(t) -> void:
	var main := await open(t)
	t.eq([main.new(), main.quests.list(), main.quests.state_of("lost_cat")], [[], [], "new"])
	main.arrive("mill") # Nobody asked for it yet.
	main.talk.start("res://anna.talk")
	main.talk.next()
	await t.frames(12)
	t.eq(main.new(), ["began lost_cat"])
	var about: Dictionary = main.quests.about("lost_cat")
	t.eq([about.title, about.text, about.state], ["The lost cat", "Anna misses her cat, Mia.\nIt was last seen near the old mill.", "open"])
	t.eq(about.goals, [{"text": "Look around the mill", "now": 0, "of": 1, "done": false, "optional": false}])
	main.arrive("river")
	t.eq(main.new(), [], "another place")
	main.arrive("mill")
	t.eq(main.new(), ["went on lost_cat", "went on lost_cat"]) # The goal, and then the next step.
	t.eq(goals(main, "lost_cat"), ["Catch fish 0/3", "Find a basket 0/1", "Ask the miller about it 0/1"])
	main.catch_fish()
	main.quests.tell("catch", "fish", 5)
	t.eq(goals(main, "lost_cat"), ["Catch fish 3/3 done", "Find a basket 0/1", "Ask the miller about it 0/1"])
	main.inventory.add("basket", 1)
	await t.frames(12)
	t.eq(main.new(), ["went on lost_cat", "went on lost_cat", "went on lost_cat", {"open_gate": [12, "left"]}, "began feast", "went on lost_cat", "finished lost_cat", "went on feast"])
	t.eq([main.gold, main.inventory.count("basket")], [12, 0])
	t.eq([main.quests.state_of("lost_cat"), main.quests.list("done").size(), main.quests.list("new").size()], ["done", 1, 1])
	main.talk.start("res://anna.talk")
	t.eq(main.talk.current().text, "Thank you!", "a conversation knows it")
	t.ok(not main.quests.begin("lost_cat"), "only once")


func test_conditions_can_become_false_again(t) -> void:
	var main := await open(t)
	main.quests.begin("feast")
	t.eq(goals(main, "feast"), ["Save some gold 0/1", "Come when it is dry 1/1 done"])
	main.rain = true
	main.gold = 20
	await t.frames(12)
	t.eq(goals(main, "feast"), ["Save some gold 1/1 done", "Come when it is dry 0/1"])
	t.eq(main.quests.state_of("feast"), "open")
	main.rain = false
	await t.frames(12)
	t.eq(main.quests.state_of("feast"), "done")
	t.ok(main.quests.begin("feast", true), "again")


func test_failing(t) -> void:
	var main := await open(t)
	main.quests.begin("lost_cat")
	main.talk.values.cat_gone = true
	await t.frames(12)
	t.eq([main.quests.state_of("lost_cat"), main.new()], ["failed", ["began lost_cat", "failed lost_cat"]])
	main.arrive("mill")
	t.eq([main.new(), main.quests.about("lost_cat").goals], [[], []])
	main.quests.begin("rats")
	main.quests.fail("rats")
	t.eq(main.quests.state_of("rats"), "failed")


func test_conversations_begin_and_tell(t) -> void:
	var main := await open(t)
	main.talk.start("res://anna.talk", "miller")
	t.eq(main.new(), ["began rats", "went on rats", "finished rats"])
	t.eq(main.quests.list("done")[0].title, "Rats: a plague")
	t.eq(main.quests.about("rats").text, "when the sun sets they come.")


func test_saving(t) -> void:
	var main := await open(t)
	main.talk.values.met_anna = true
	await t.frames(12)
	main.arrive("mill")
	main.catch_fish()
	var state: Dictionary = JSON.parse_string(JSON.stringify(main.quests.save_state()))
	var other := await open(t)
	other.quests.load_state(state)
	t.eq(goals(other, "lost_cat"), ["Catch fish 1/3", "Find a basket 0/1", "Ask the miller about it 0/1"])
	other.catch_fish()
	other.catch_fish()
	other.inventory.add("basket", 1)
	await t.frames(12)
	t.eq(other.quests.state_of("lost_cat"), "done")


func test_without_conversations(t) -> void:
	var quests := BcQuests.new()
	quests.file = "res://village.quests"
	var main := await open(t)
	main.add_child(quests)
	quests.game = main
	quests.begin("feast")
	main.gold = 15
	await t.frames(12)
	t.eq([quests.state_of("feast"), main.quests.state_of("feast")], ["done", "new"])
	t.eq(quests.save_state().values, {"quest_feast": "done"})
	t.ok("The lost cat" in BcQuests.texts_in("res://village.quests") and "Catch fish" in BcQuests.texts_in("res://village.quests"))
	quests.queue_free()
