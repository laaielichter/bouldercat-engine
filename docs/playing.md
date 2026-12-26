# Seeing and controlling a game

With `play` the game stands still between your steps. You hold input, let frames pass, and look at the result. Thinking for
a minute costs the game no time, so a slow model can play a fast game.

## A few steps in one go

```sh
./bouldercat play my_game --steps '[{"frames": 30, "actions": ["move_right"]}, {"frames": 1, "image": true}]'
```

The answer has one observation more than there are steps: the first is from before the first step.

## A conversation

`./bouldercat play my_game --stdio` writes one observation per line and reads one step per line. Keep it open and answer
each line. This works from any language. With MCP: `play_start`, `play_step`, `play_stop`.

## A step

| Field | Meaning |
|---|---|
| `frames` | how many frames of 1/60 s pass (default 1) |
| `actions` | input actions held during this step: `["jump"]`, or with a strength: `{"steer_left": 0.4}` |
| `keys` | keys held during this step: `["A", "Space"]` |
| `mouse` | `{"x": 100, "y": 40, "click": "left"}`; click is optional |
| `image` | `true`: also make a picture. The answer has its path. |
| `nodes` | `false`: leave out nodes and texts, for speed |
| `limit` | the most nodes and texts to list (default 40) |

Whatever isn't named in a step is let go. Other commands: `{"cmd": "reset", "seed": 3}`, `{"cmd": "state"}` and
`{"cmd": "quit"}`.

## An observation

| Field | Meaning |
|---|---|
| `state` | what the game tells about itself, see below |
| `reward`, `done` | since the last observation; whether the attempt is over |
| `nodes` | bodies, areas and cameras with position and velocity |
| `texts` | visible labels and buttons; a button has the place to click |
| `image` | path and size of the picture |
| `problems` | errors during this step |
| `actions` | only the first time: the input actions of the game |

## Letting a game talk to agents

Give one or more nodes these functions and add them to the group `agent`. All are optional, and none costs anything while a
person plays.

```gdscript
extends Node2D

var score := 0
var reward := 0.0


func _ready() -> void:
	add_to_group("agent")


func agent_state() -> Dictionary: # Numbers, booleans, texts and vectors.
	return {"score": score, "place": position}


func agent_reward() -> float: # Since the last time it was asked.
	var result := reward
	reward = 0.0
	return result


func agent_done() -> bool:
	return score >= 10


func agent_reset(_seed: int) -> void: # Start again. The random numbers are seeded already.
	score = 0
```

Without `agent_reset` a reset loads the whole scene again, which is slower. `agent_bench(progress)` is called each frame by
`bench`, from 0.0 to 1.0: move the camera along a fixed route there.

Positions relative to the player are easier for a small model than positions in the world.
