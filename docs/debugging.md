# Finding out why

`check` says what is wrong in a script, and `test` that something is wrong in the game. `debug` says why. It finds the line that
changes a value, shows how a value goes in time, and stops at a line to tell what every variable is there. No editor is needed, no
port is opened, and nothing is added to the game.

```sh
./bouldercat debug my_game --changes Player:health                # which line changes it, and who called that
./bouldercat debug my_game --watch Player:velocity.y --every 5    # how it goes, as a table
./bouldercat debug my_game --at player.gd:42                      # a line
./bouldercat debug my_game --at player.gd:jump --trace 10         # a function, and what its next lines change
./bouldercat debug my_game --at enemy.gd:hurt --when 'health < 1' # only when it matters
./bouldercat debug my_game --test test_jump --at player.gd:jump   # while a test runs that fails
./bouldercat debug my_game                                        # at the first script error
```

The same seed and the same input give the same game. So there is no conversation to keep open: look at the answer, and ask again
with another line or another name.

## Why can't I see it, click it, hear it or touch it

No error, and still nothing happens: a sprite is invisible, a collision or `body_entered` never comes, a button does nothing, a sound
doesn't play. `why` asks the game itself, at the moment that matters:

```sh
./bouldercat why my_game Player                      # everything that fits: can it be seen, does its script run
./bouldercat why my_game Player seen
./bouldercat why my_game Coin touches Player         # why they never notice each other
./bouldercat why my_game Menu/Start clicked --at 3
./bouldercat why my_game Music heard
./bouldercat why my_game Enemy runs --steps '[{"frames": 60, "actions": ["pause"]}]'
```

```json
{"data": {"node": "Main/Coin", "is": "Area2D", "other": "Main/Player", "touches": false, "closest": 0.0, "shapes_met_in_frame": 14},
 "problems": [{"severity": "error", "code": "never_touches", "message": "Main/Coin looks at layer 3 (collision_mask), and Main/Player is on layer 1 (collision_layer).", "file": "res://main.tscn", "line": 86}],
 "next": ["In the scene: ./bouldercat scene my_game main.tscn --edit '[{\"node\": \"Coin\", \"set\": {\"collision_mask\": 5}}]'"]}
```

| Question | What it looks at |
|---|---|
| `seen` | hidden, transparent, without a picture, text, mesh or size, outside of the picture, behind the camera, too far, on another layer. If none of that is so, it draws the scene and looks: what is in front of it, or does it have the color of what is around it. For something in a `SubViewport` it goes on with what shows that picture: `shown_by` |
| `touches` | shapes that are missing, disabled or in the wrong place, layers and masks, `monitoring`, a signal that never comes for this kind of node, one that goes over the other in a single step, and how near they came in the whole run |
| `clicked` | all that keeps it from being seen, what lies on top of it, `disabled`, a pause, and whether somebody listens |
| `heard` | no stream, never played, volume, buses, too far away, a pause |
| `runs` | no script, no `_process()`, switched off, a pause, and which node above it does that |

An error is certain. A warning may be the reason. `next` has the repair when the wrong value stands in the scene. When a script gave it
that value, `next` has the `debug --changes` that finds the line. The answer is about one moment, one second after the start: `--at` gives
another, and `--steps` plays first. A node is written as in `play`: `Main/UI/Start`, or `Start` when there is one.

## Which line changes it

For when a value is wrong and you don't know who does that:

```sh
./bouldercat debug my_game --changes Player:health                   # the first change
./bouldercat debug my_game --changes "Player:health < 1"             # the moment at which this begins to hold
./bouldercat debug my_game --changes "Player:position.x = nan"
./bouldercat debug my_game --changes Player:velocity.y --hits 3 --steps '[{"frames": 60, "actions": ["jump"]}]'
./bouldercat debug my_game --changes Enemy                           # who removes this node
```

```json
{"name": "Main/Player:health", "changes": [{"frame": 29, "from": 10, "to": 6, "by": [
  {"from": 10, "to": 6, "file": "res://player.gd", "line": 19, "text": "health -= amount", "function": "hit", "variables": {"amount": "4"},
   "called_from": ["bite (res://enemy.gd:15)", "_process (res://enemy.gd:9)"]}]}],
 "looked_at": {"lines": 9, "seconds": 0.8, "seconds_without": 0.4}}
```

`by` has every line of that frame that changed it, in the order in which they ran. `engine` instead of a line means that no script did it,
and says what could have: an animation with a track for it, a tween, the physics, or the container it is in. `"sure": false` is the last
line that ran before the change, when nothing better is known.

The game runs twice. The first time at full speed, to find the frame. The second time line by line, but only in that frame. `looked_at`
says how long both took together, and how long the first took. It sees a value twice in every frame, so what is changed and put back in
between goes by unseen, and so does what `_ready` did before the first frame: stop there with `--at`.

## A value through time

```sh
./bouldercat debug my_game --watch Player:velocity.y,Player:on_floor --every 5 --seconds 2
```

```json
{"table": ["frame | Main/Player:velocity.y | Main/Player:on_floor", "0 | 15 | false", "5 | 90 | false", "40 | 0 | true"],
 "ranges": {"Main/Player:velocity.y": "0 (frame 40) to 540 (frame 35)"}}
```

Only the rows in which something changed. `--all` gives the others too. At most 200 rows; `next` says which `--every` shows all of it.

A name is that of a node with a property, as in `until` of `play`: `Main/Player:position:y`. `Player:position.y` is fine too when there is
one node called Player, and so is a part of a part: `Player:weapon.ammo`. A node without a property is whether it is there. Any other name
comes from `agent_state()`. `-` is what isn't there at that moment.

## Getting there

| | |
|---|---|
| `--changes` | which line changes this value |
| `--watch` | without `--at`: values through time. With `--at`: what else to tell at the stop |
| `--every`, `--all` | for the table: once in so many frames, and also the rows without a change |
| `--at` | `player.gd:42`, or `player.gd:jump` for the beginning of a function. Several with commas. An empty line becomes the next one that does something |
| `--when` | only stop when this holds |
| `--steps` | input meanwhile, as for `play`: `[{"frames": 60, "actions": ["move_right"]}]` |
| `--test` | run the tests with this text in `file:function` meanwhile |
| `--seconds` | how much game time without `--steps` or `--test` (default 5) |
| `--hits` | how many times to stop, or how many changes to tell (default 1) |
| `--scene`, `--seed`, `--size` | as for `play` |

A script error always stops the game too, with the variables of every function that was running.

At a stop `--when` and `--watch` take names, parts of them, numbers, texts and signs, such as `velocity.x < 0 and state == "run"`. They only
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

## What why answers

| Code | What it means |
|---|---|
| `not_seen` | why the node isn't in the picture, or hard to find in it |
| `never_touches` | why the two never notice each other |
| `not_clickable` | why a click does nothing |
| `not_heard` | why there is no sound |
| `not_running` | why its script stands still |

## When debug finds nothing

| Code | What it means, and what to do |
|---|---|
| `line_not_reached` | the game never came there. The message says whether the function was called at all. If so, `--trace 20` at its beginning shows which way it goes |
| `condition_never_held` | it came there, but `--when` never held. The hint says so when a name in it doesn't exist there |
| `place_unknown` | no such script, function or line. The hint has the right ones |
| `watch_unknown` | the game never had this node or property. The hint has names that look like it |
| `never_changed` | the value stayed the same in the whole run, or the condition never began to hold. The message says between which values it went |
| `change_not_found` | the second run went another way than the first, because something in the game isn't the same each time, such as the clock |

A line in the middle of a statement that takes several lines may never be reached: name the first one.
