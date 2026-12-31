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
| `await t.scene(path)` | opens a scene, removed again after the test. After the game changes to another one, `t.tree.current_scene` is that one |
| `await t.frames(count, actions)` | lets the game run for that many frames of 1/60 s; these input actions are held in all of them |
| `await t.until(condition, frames, actions)` | goes on as soon as a function gives true, or something like `{"score": 1}` holds, and fails after that many frames (default 600). At least one frame passes |
| `await t.step({...})` | a step of `play` with the same fields: `frames`, `until`, `expect`, `actions`, `keys`, `mouse`, `touch`, `gamepad` and `type`, see `docs/playing.md` |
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

The file is plain JSON with one step on each line, so a step can be changed by hand. A game for several players is kept with
all of them: `docs/multiplayer.md`.

## Rules that always hold

A test looks at one moment. `agent_rules()` says what must be true in every frame: the game is not done when a coin was
counted twice, or when the player stood in a wall for a second. Add it to a node in the group `agent`:

```gdscript
extends Node2D

var coins := 0
var health := 3


func _ready() -> void:
	add_to_group("agent")


func agent_rules() -> Dictionary: # What must hold, in words, and whether it does.
	return {
		"there is never a debt": coins >= 0,
		"health is from 0 to 3": health >= 0 and health <= 3,
	}
```

`run`, `test`, `shot`, `play`, `fuzz` and games that were kept as a test ask this 60 times per second. A rule that doesn't hold
gives the error `rule_broken`, with the frame and the state at that moment, once for each attempt. A person who plays the game
doesn't notice it: nothing asks then. Good rules are about the whole game, such as a place that can't be reached, a number
that has limits, or two things that never happen together.

## Playing at random

```sh
./bouldercat fuzz my_game --minutes 10
```

This presses actions, keys and buttons at random, in a different style each attempt, in four games next to each other. It
remembers how it came to the least and the most of each number in `agent_state()` and to each new thing, and goes on from
there. So a level is explored further and further, instead of only its beginning. It reports what goes wrong:

| Code | What was found |
|---|---|
| `script_error` and others | any error, as in `run` |
| `rule_broken` | a rule of `agent_rules()` |
| `not_a_number` | a body at a place that is no number any more |
| `falls_forever` | a character that dropped out of the world, as a warning |
| `timeout`, `engine_stopped` | the game hangs or crashes |

For each mistake it looks for the shortest way there, and keeps that as `tests/found_....play.json`. So 40 seconds of random
play become something like this, and after the repair `test` watches that the mistake stays away:

```json
{"found": "Out of bounds get index '0'", "steps": [{"cmd": "reset", "seed": 7}, {"frames": 7, "actions": ["jump"]}, {"frames": 1, "actions": ["pause"]}]}
```

- The minutes are of the game, and pass much faster on a clock. The same `--seed` finds the same.
- `data.state` has the lowest and highest value of each number in `agent_state()`. What never changed was never reached: a
  door that stays closed, a score that stays 0. `data.never_used` names the actions and buttons that were not used.
- Warnings, and with `--no-keep` everything, go to `.bouldercat/found/`, which `test` leaves alone.
- `agent_rules()`, `agent_state()` and `agent_done()` make it find much more than errors alone.
- Give `agent_state()` what tells how far the game is: the place of the player, the room, the score. That is what it goes on
  from. Without it, it looks at the places of characters and at which texts there are.
- Chance is no player. Without `agent_play()` it came to 583, 686, 894 and 959 of 2400 pixels in 20 minutes of the `platformer`
  template, with four seeds. With it, it reached the flag 3 to 8 times in 10 minutes: "A game that plays itself" in
  `docs/playing.md`.

## Still the same after cleaning up

You split a function, rename nodes or take a newer add-on, and nothing may change for the player:

```sh
./bouldercat same my_game
```

This takes the game as it was in the last commit, and plays both versions with the same input: first the games you kept as a
test, then at random like `fuzz`. After each step it compares `agent_state()`, the reward, texts, errors and the places and speeds of bodies.
The first difference is made as short as possible and told with the input that leads to it:

```json
{"code": "not_the_same_as_before", "message": "After 3.28 s velocity:y is 150. Before it was -215."}
```

- `--before HEAD~3`, a branch or a tag takes another commit, and a folder works too. `data.folder_before` is where that version is.
- `--ignore score,Main/Hud` leaves out what you changed on purpose. `--steps` plays exactly those steps instead.
- A node that got another name or parent but is in the same place is still the same one.
- A game that isn't even the same twice, for example because it looks at the clock, gives the warning `not_repeatable`.
- `"repeats": false` with a difference: it only came after other games in the same run. Then something is left after `agent_reset()`.
- No difference is no proof: `data.compared` has what was reached. It doesn't compare sounds and pictures. For pictures
  there is `shot --baseline`.

## Saved games

Every run begins with an empty `user://` that is thrown away afterwards. So tests, `play` and `train` never touch the saved
games of the player, and one run doesn't change the next. A test that loads a saved game writes it first. This holds for
`run`, `shot` and `bench` too.

## Running some of them

`--filter jump` runs only tests with "jump" in `file:function`. `--seed 5` changes the random numbers; without it they are
the same each time. A test that never ends is stopped after `--timeout` seconds (default 120), and the answer names it. Time
runs as fast as the computer can: a test of ten seconds of play takes far less than that.

## With other random numbers

A game with random levels can go well with seed 1 and wrong with seed 7:

```sh
./bouldercat test my_game --seeds 20
```

This runs every test with seeds 1 to 20, several at once. `failed_with` of a test has the seeds with which it failed, and
`next` the command to do one of those again. Every test begins with the seed anew, so it goes the same way when it runs alone.
Games that were kept as a test have a seed of their own and are played once.

## What no test ever runs

A test can only find a mistake in lines that it runs:

```sh
./bouldercat test my_game --coverage
```

```json
{"coverage": {"percent": 96.8, "lines": 409, "reached": 396, "scripts": [{"file": "res://main.gd", "percent": 93.4, "lines": 181}],
 "never_called": [{"function": "agent_reward", "file": "res://main.gd", "line": 268, "lines": 3}],
 "not_reached": [{"function": "_physics_process", "file": "res://player.gd", "line": 82, "lines": 1, "behind": "if is_on_ceiling():"}]}}
```

`never_called` has the functions that no test calls, also not by way of the game. `not_reached` has the parts of the other functions
that never ran: `behind` is the condition that never held, and `after` the line after which it never went on, such as a `return`. What
is largest comes first, so begin there with the next test. `scripts` has only the scripts of which something is left. With `--filter`
it is about those tests alone. Games that were kept as a test count too; the folders `tests/` and `addons/` don't.

A line counts once it began. Of two things on one line, such as `if hurt: die()`, it can't tell that only the first one ran. That a line
ran doesn't say that a test looked at what it did.

## On GitHub and in other CI programs

`--junit report.xml` also writes a report that these programs understand, with the message, file and line of what failed. This
is a whole workflow for a game; save it as `.github/workflows/test.yml`:

```yaml
name: Test
on: [push, pull_request]
permissions:
  contents: read
jobs:
  test:
    runs-on: ubuntu-latest
    steps:
      - uses: actions/checkout@v7
      - uses: actions/setup-node@v7
        with:
          node-version: 24
      - run: npx --yes bouldercat setup
      - run: npx --yes bouldercat test . --seeds 5 --junit report.xml
      - uses: actions/upload-artifact@v7
        if: always()
        with:
          name: report
          path: report.xml
```

`test` ends with exit code 1 when something failed, so the workflow does too.
