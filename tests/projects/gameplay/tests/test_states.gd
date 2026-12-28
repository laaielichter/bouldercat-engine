extends RefCounted

const Step := preload("res://tests/step.gd")

var log: Array = []


func step(parent: Node, name: String, ask: bool, frames := 0) -> BcState:
	var made := Step.new()
	made.name = name
	made.ask = ask
	made.frames = frames
	made.log = log
	parent.add_child(made)
	return made


func take() -> String:
	var said := " ".join(log)
	log.clear()
	return said


func test_the_first_wanted_state_wins(t) -> void:
	var main: Node3D = await t.scene("res://main.tscn")
	var tree := BcStateTree.new()
	var flee := step(tree, "Flee", false)
	var fight := step(tree, "Fight", false)
	var shoot := step(fight, "Shoot", true, 3)
	var reload := step(fight, "Reload", false, 2)
	shoot.next = reload
	var patrol := step(tree, "Patrol", true)
	main.add_child(tree)
	t.eq(shoot.actor, main)
	await t.frames(2)
	t.eq([take(), tree.current()], ["+Patrol", "Patrol"])
	fight.ask = true
	await t.frames(1)
	t.eq([take(), tree.current()], ["-Patrol +Fight +Shoot", "Fight/Shoot"])
	await t.frames(2) # Shooting takes three frames, reloading two, and then it begins again.
	t.eq([take(), tree.current()], ["-Shoot +Reload", "Fight/Reload"])
	await t.frames(1)
	t.eq(tree.current(), "Fight/Reload", "it isn't wanted, but it was next")
	await t.frames(1)
	t.eq([take(), tree.current()], ["-Reload +Shoot", "Fight/Shoot"])
	await t.frames(3)
	t.eq(tree.current(), "Fight/Reload")
	flee.ask = true
	take()
	await t.frames(1)
	t.eq(take(), "-Reload -Fight +Flee", "what is above wins, from below out of the old ones")
	flee.ask = false
	await t.frames(1)
	t.eq([take(), tree.current()], ["-Flee +Fight +Shoot", "Fight/Shoot"])
	fight.ask = false
	await t.frames(1)
	take()
	tree.go_to(reload)
	t.eq([take(), tree.current()], ["-Patrol +Fight +Reload", "Fight/Reload"])
	await t.frames(3)
	t.eq(tree.current(), "Patrol")
	patrol.next = patrol
	patrol.frames = 1
	take()
	await t.frames(1)
	t.eq(take(), "-Patrol +Patrol", "again from the start")
