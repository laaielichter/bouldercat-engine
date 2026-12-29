# Testing a game

`./bouldercat test <project>` runs every function that begins with `test_` in every file named `test_*.gd`, and plays every
game that was kept as a test. No add-on is needed.

## A test

```gdscript
extends RefCounted


func test_sum(t) -> void:
	t.eq(1 + 1, 2)


func test_scene_opens(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(30, ["ui_right"])
	t.ok(main.is_inside_tree(), "the scene is still there")
	await t.until(func() -> bool: return Engine.get_physics_frames() > 40, 120, ["ui_right"])
	await t.step({"mouse": {"x": 100, "y": 40, "click": "left"}, "expect": {"Main:visible": true}})
```

`t` has:

| | |
|---|---|
| `t.ok(condition, message)` | is true |
| `t.eq(actual, expected, message)` | is equal |
| `t.near(actual, expected, margin, message)` | is about equal: numbers with decimals, vectors, colors, transforms and lists of numbers. The margin (default 0.001) holds for each number |
| `t.fail(message)` | always wrong |
| `await t.scene(path)` | opens a scene, removed again after the test |
| `await t.frames(count, actions)` | lets the game run for that many frames of 1/60 s; these input actions are held in all of them |
| `await t.until(condition, frames, actions)` | goes on as soon as a function gives true, or something like `{"score": 1}` holds, and fails after that many frames (default 600). At least one frame passes |
| `await t.step({...})` | a step of `play` with the same fields: `frames`, `until`, `expect`, `actions`, `keys`, `mouse`, `gamepad` and `type`, see `docs/playing.md` |
| `await t.layout()` | every text and button on the screen can be read and clicked, see `docs/playing.md` |

A test with a script error has failed, even if all its checks pass, because the rest of it was skipped. A test without checks
gives a warning. Input is sent as events, so `_input()` and `_unhandled_input()` get it too. After `t.frames` and `t.until`
everything is let go. What `t.step` holds stays held if the next step names it too, for dragging.

Waiting with `t.until` is better than guessing a number of frames: the test keeps working when a jump takes a little longer.

If the file has a function `before_each` or `after_each`, that runs before or after every test in it, with `t` when it takes an
argument. Both may use `await`. When `before_each` goes wrong, the test is skipped and counts as failed. `after_each` always
runs. Every test gets a new object of the script, so variables of the file begin empty.

After each test its scenes are removed, a pause ends and `Engine.time_scale` is as before. Autoloads keep what they know.

## Keeping a game as a test

Play the game, and save it when it went well. No test has to be written:

```sh
./bouldercat play my_game --steps '[{"actions": ["move_right"], "until": {"player:x": {">": 400}}}, {"expect": {"score": 0}}, {"cmd": "save", "name": "walks_right"}]'
```

This makes `tests/walks_right.play.json`, and from then on `test` plays it too, each time in a new game without a window. It
fails when a script gives an error, when `until` isn't reached, or when `expect` doesn't hold.

- What was played before the last `reset` is left out. So try things first, then reset and play it well.
- Before saving, the game is played again from the start. If it goes differently, nothing is saved and you get the reason.
- A game with a mistake in it isn't saved. `"replace": true` overwrites an earlier one with the same name.
- An `until` without `frames` gets twice the time it took. So small changes to the game are fine, and big ones are noticed.
- Without `until` or `expect` it only notices errors in scripts, and you get the warning `test_checks_nothing`.
- Ask for what matters, such as a score or a place that is reached. An exact position breaks at every small change.

The file is plain JSON with one step on each line, so a step can be changed by hand.

## Saved games

Every run begins with an empty `user://` that is thrown away afterwards. So tests, `play` and `train` never touch the saved
games of the player, and one run doesn't change the next. A test that loads a saved game writes it first. This holds for
`run`, `shot` and `bench` too.

## Running some of them

`--filter jump` runs only tests with "jump" in `file:function`. `--seed 5` changes the random numbers; without it they are
the same each time. A test that never ends is stopped after `--timeout` seconds (default 120), and the answer names it. Time
runs as fast as the computer can: a test of ten seconds of play takes far less than that.
