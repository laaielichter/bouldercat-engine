extends RefCounted


func character(t) -> BcAbilities:
	var main: Node3D = await t.scene("res://main.tscn")
	var one := BcAbilities.new()
	one.values = {"health": 100.0, "max_health": 100.0, "mana": 50.0, "speed": 6.0}
	main.add_child(one)
	return one


func effect(duration: float, add: Dictionary[StringName, float], tags: Array[StringName] = [], period := 0.0) -> BcEffect:
	var made := BcEffect.new()
	made.duration = duration
	made.add = add
	made.tags = tags
	made.period = period
	return made


func test_values_and_effects(t) -> void:
	var one: BcAbilities = await character(t)
	var heard := []
	one.value_changed.connect(func(which: StringName, before: float, now: float) -> void: heard.append([which, before, now]))
	t.eq(one.apply(effect(0.0, {"health": -30.0})), 0)
	one.change("health", 500.0)
	t.eq(heard, [[&"health", 100.0, 70.0], [&"health", 70.0, 100.0]], "never above the most")
	one.change("health", -999.0)
	t.eq(one.value("health"), 0.0, "never below 0")
	one.change("health", 100.0)
	var ice := effect(1.0, {"speed": -2.0}, ["state.slow"])
	ice.multiply = {"speed": 0.5}
	one.apply(ice)
	t.eq([one.value("speed"), one.has_tag("state"), one.has_tag("stat")], [2.0, true, false])
	await t.frames(59)
	t.eq(one.value("speed"), 2.0)
	one.apply(ice) # Once at most, so it begins again.
	await t.frames(59)
	t.eq(one.value("speed"), 2.0)
	await t.frames(3)
	t.eq([one.value("speed"), one.has_tag("state.slow")], [6.0, false], "over")
	var shield := effect(-1.0, {"max_health": 50.0}, ["shield"])
	var id := one.apply(shield)
	one.change("health", 50.0)
	t.eq(one.value("health"), 150.0)
	var poison := effect(3.0, {"health": -5.0}, [], 1.0)
	poison.most = 2
	poison.blocked_by = ["immune"]
	one.apply(poison)
	one.apply(poison)
	one.apply(poison)
	await t.frames(200)
	t.eq(one.value("health"), 120.0, "two at once, three times 5")
	t.ok(one.remove(id) and not one.remove(id), "removed once")
	t.eq(one.value("health"), 100.0)
	one.add_tag("immune")
	t.eq(one.apply(poison), -1)


func test_using_an_ability(t) -> void:
	var one: BcAbilities = await character(t)
	var other: BcAbilities = await character(t)
	var bolt := BcAbility.new()
	bolt.name = "bolt"
	bolt.cost = {"mana": 20.0}
	bolt.cooldown = 0.5
	bolt.blocked_by = ["state.stunned"]
	bolt.on_target = [effect(0.0, {"health": -25.0}), effect(1.0, {}, ["state.stunned"])]
	one.abilities = [bolt]
	other.abilities = [bolt]
	t.eq(one.why_not("bold"), "unknown")
	t.ok(one.use("bolt", other), "possible")
	t.eq([other.value("health"), one.value("mana")], [75.0, 30.0])
	t.eq([one.why_not("bolt"), other.why_not("bolt")], ["cooldown", "blocked"])
	t.ok(not one.use("bolt", other), "not twice")
	await t.frames(31)
	t.ok(one.use("bolt", other), "and again")
	await t.frames(31)
	t.eq(one.describe(), {"values": {&"health": 100.0, &"max_health": 100.0, &"mana": 10.0, &"speed": 6.0}, "tags": [], "abilities": {&"bolt": "not enough mana"}})


func test_saved_effects_go_on(t) -> void:
	var one: BcAbilities = await character(t)
	var dash := BcAbility.new()
	dash.name = "dash"
	dash.cooldown = 4.0
	dash.cost = {"mana": 10.0}
	one.abilities = [dash]
	var poison := effect(8.0, {"health": -3.0}, ["state.poisoned"], 0.7)
	poison.most = 2
	one.apply(poison)
	await t.frames(20)
	one.apply(poison)
	var shield := one.apply(effect(-1.0, {"health": 5.0}, ["state.shielded"]))
	one.use("dash")
	await t.frames(50)
	# As it comes out of a file.
	var state: Dictionary = JSON.to_native(JSON.parse_string(JSON.stringify(JSON.from_native(one.save_state()), "", false, true)))
	var other := BcAbilities.new()
	other.values = {"health": 1.0}
	other.abilities = [dash]
	one.add_sibling(other)
	other.load_state(state)
	var different := 0
	for i in 600:
		different += int(one.describe() != other.describe() or absf(one.cooldown_left("dash") - other.cooldown_left("dash")) > 1e-9)
		if i == 100: # The same effect again: no more than two at once, also after loading.
			one.apply(poison)
			other.apply(poison)
		if i == 200:
			t.ok(one.remove(shield) and other.remove(shield))
		await t.tree.physics_frame
	t.eq(different, 0)
	t.ok(one.value("health") < 90.0 and not other.has_tag("state.poisoned"))
