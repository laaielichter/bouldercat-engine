# Finding out why

`check` says what is wrong in a script, and `test` that something is wrong in the game. `debug` says why: it stops the game at a
line and tells what every variable is there. No editor is needed, no port is opened, and nothing is added to the game.

```sh
./bouldercat debug my_game --at player.gd:42                      # a line
./bouldercat debug my_game --at player.gd:jump --trace 10         # a function, and what its next lines change
./bouldercat debug my_game --at enemy.gd:hurt --when 'health < 1' # only when it matters
./bouldercat debug my_game --test test_jump --at player.gd:jump   # while a test runs that fails
./bouldercat debug my_game                                        # at the first script error
```

The same seed and the same input give the same game. So there is no conversation to keep open: look at the answer, and ask again
with another line or another name.

## Getting there

| | |
|---|---|
| `--at` | `player.gd:42`, or `player.gd:jump` for the beginning of a function. Several with commas. An empty line becomes the next one that does something |
| `--when` | only stop when this holds |
| `--steps` | input meanwhile, as for `play`: `[{"frames": 60, "actions": ["move_right"]}]` |
| `--test` | run the tests with this text in `file:function` meanwhile |
| `--seconds` | how much game time without `--steps` or `--test` (default 5) |
| `--hits` | how many times to stop (default 1) |
| `--scene`, `--seed`, `--size` | as for `play` |

A script error always stops the game too, with the variables of every function that was running.

`--when` and `--watch` take names, parts of them, numbers, texts and signs, such as `velocity.x < 0 and state == "run"`. They only
look: a call of a function is refused.

## The answer of debug

```json
{"stops": [{"why": "line", "frame": 31, "watch": {"velocity.y": "-310.0"},
  "calls": [{"function": "hurt", "file": "res://enemy.gd", "line": 27, "text": "health -= amount",
    "variables": {"amount": "2"}, "self": "Enemy:<CharacterBody2D#29>", "members": {"health": "3", "target": "null"}},
   {"function": "_on_touched", "file": "res://enemy.gd", "line": 14, "text": "hurt(2)", "self": "Enemy:<CharacterBody2D#29>"}],
  "then": [{"line": 27, "text": "health -= amount", "changed": {"health": "1"}}],
  "next_line": {"line": 28, "text": "if health < 1:"}}],
 "reached": {"res://enemy.gd:27": 1}}
```

| Field | Meaning |
|---|---|
| `why` | `line`, or `error` with a `message` |
| `frame` | as in `play`; not in a test, or when the script isn't on a node |
| `calls` | the functions that were running, the innermost first. The line in `text` has not run yet |
| `variables` | arguments and local variables. One that has no value yet is `null` |
| `self`, `members` | the object, and the variables of its script. What the engine itself has, such as `position`, comes with `--watch` |
| `then` | with `--trace`: each line that ran next, with what it changed. `calls` is a function it went into, with `--into` |
| `then_ended` | why there are fewer lines than asked for |
| `reached` | how often the game came to each place, also when `--when` didn't hold |

A value is text as the engine writes it, at most 200 characters.

## When debug doesn't stop

| Code | What it means, and what to do |
|---|---|
| `line_not_reached` | the game never came there. The message says whether the function was called at all. If so, `--trace 20` at its beginning shows which way it goes |
| `condition_never_held` | it came there, but `--when` never held. The hint says so when a name in it doesn't exist there |
| `place_unknown` | no such script, function or line. The hint has the right ones |

A line in the middle of a statement that takes several lines may never be reached: name the first one.
