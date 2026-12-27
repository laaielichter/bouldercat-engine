# Testing a game

`./bouldercat test <project>` runs every function that begins with `test_` in every file named `test_*.gd`. No add-on is
needed.

## A test

```gdscript
extends RefCounted


func test_sum(t) -> void:
	t.eq(1 + 1, 2)


func test_scene_opens(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(30, ["ui_right"])
	t.ok(main.is_inside_tree(), "the scene is still there")
```

`t` has:

| | |
|---|---|
| `t.ok(condition, message)` | is true |
| `t.eq(actual, expected, message)` | is equal |
| `t.near(actual, expected, margin, message)` | is about equal; for numbers with decimals |
| `t.fail(message)` | always wrong |
| `await t.scene(path)` | opens a scene, removed again after the test |
| `await t.frames(count, actions)` | lets the game run for that many frames of 1/60 s while these input actions are held |

A test with a script error has failed, even if all its checks pass, because the rest of it was skipped. A test without checks
gives a warning. `t.frames` sends the actions as events, so `_input()` and `_unhandled_input()` get them too.

After each test its scenes are removed, a pause ends and `Engine.time_scale` is as before. Autoloads keep what they know.

## Saved games

Every run begins with an empty `user://` that is thrown away afterwards. So tests, `play` and `train` never touch the saved
games of the player, and one run doesn't change the next. A test that loads a saved game writes it first. This holds for
`run`, `shot` and `bench` too.

## Running some of them

`--filter jump` runs only tests with "jump" in `file:function`. `--seed 5` changes the random numbers; without it they are
the same each time. A test that never ends is stopped after `--timeout` seconds (default 120), and the answer names it. Time
runs as fast as the computer can: a test of ten seconds of play takes far less than that.
