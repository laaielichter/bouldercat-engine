# Seeing and controlling a game

With `play` the game stands still between your steps. You hold input, let frames pass, and look at the result. Thinking for
a minute costs the game no time, so a slow model can play a fast game.

## A few steps in one go

```sh
./bouldercat play my_game --steps '[{"frames": 30, "actions": ["move_right"]}, {"frames": 1, "image": true}]'
```

The answer has one observation more than there are steps: the first is from before the first step. The game begins as it
does for a person, with its start screen if it has one.

## A conversation

`./bouldercat play my_game --stdio` writes one observation per line and reads one step per line. Keep it open and answer
each line. This works from any language. With MCP: `play_start`, `play_step`, `play_stop`.

## A step

| Field | Meaning |
|---|---|
| `frames` | how many frames of 1/60 s pass (default 1, at most 36000); with `until`: the most (default 600) |
| `until` | stop as soon as this holds, see below |
| `expect` | must hold after this step; if not, that is a problem |
| `actions` | input actions held during this step: `["jump"]`, or with a strength: `{"steer_left": 0.4}` |
| `keys` | keys held during this step: `["A", "Space"]` |
| `mouse` | `{"x": 100, "y": 40, "click": "left"}`; click is `left`, `right` or `middle`, and optional. `"double": "left"` is a double click. `"hold": "left"` keeps the button down during this step, to drag or to keep firing. `"wheel": 3` turns the wheel three notches down, `-3` up. |
| `touch` | the fingers that are on the screen during this step: `[{"x": 100, "y": 200}]`. With `"to": [300, 200]` a finger slides there; see below |
| `gamepad` | `{"buttons": ["a"], "left": [0.5, -1], "right_trigger": 1}`, held during this step; see below |
| `type` | a text for whatever has the focus: `{"mouse": {"x": 90, "y": 40, "click": "left"}, "type": "Ann\n"}` fills in a field and presses Enter |
| `image` | `true`: also make a picture. The answer has its path. |
| `strip` | instead of `image`: this many pictures of the step in one, 2 to 16, to see movement |
| `describe` | `true`: also tell in words what can be seen, see below |
| `layout` | `true`: also report texts and buttons that can't be read or clicked, see below. Needs no window. |
| `nodes` | `false`: leave out nodes and texts, for speed |
| `limit` | the most nodes and texts to list (default 40) |
| `changes` | `true`: only what changed since the last observation, see below |

Whatever isn't named in a step is let go. A field that doesn't exist is an error, and then nothing happens. Other commands:
`{"cmd": "reset", "seed": 3}`, `{"cmd": "state"}`, `{"cmd": "save", "name": "..."}` and `{"cmd": "quit"}`. With MCP:
`play_step` with `"reset": 3` or `"save": "..."`.

The last answer has the event `ended`, with the `reason`: you asked for it, or the game quit by itself.

To press a button, pass on what `texts` says: `"click": {"x": 320, "y": 214}` becomes
`"mouse": {"x": 320, "y": 214, "click": "left"}`. These are the coordinates of the game, as in `size`, whatever the size of
the window.

A tap is a step with a finger and then one without. A finger that is named again stays down, and goes on from where it is when
`x` and `y` are left out. So this is a swipe, and then two fingers that move apart:

```json
[{"frames": 8, "touch": [{"x": 500, "y": 300, "to": [200, 300]}]}, {},
 {"frames": 20, "touch": [{"x": 300, "y": 300, "to": [100, 300]}, {"x": 340, "y": 300, "to": [540, 300]}]}, {}]
```

The place in the list is the number of the finger, and `null` is one that isn't down. The first finger also clicks, as Godot
does on a phone. A game that shows buttons on the screen only when there is a touch screen needs `play --touch` or
`shot --touch`: then `DisplayServer.is_touchscreen_available()` is `true`, and the mouse touches too. In a test,
`Input.emulate_touch_from_mouse = true` does the same for scenes that open after it.

The buttons of a gamepad are `a`, `b`, `x`, `y`, `back`, `guide`, `start`, `left_stick`, `right_stick`, `left_shoulder`,
`right_shoulder`, `dpad_up`, `dpad_down`, `dpad_left` and `dpad_right`. `left` and `right` are the sticks, each with x to the
right and y down from -1 to 1. `left_trigger` and `right_trigger` go from 0 to 1. The game gets them as events and through
`Input`, as those of the first gamepad. `Input.get_connected_joypads()` stays empty.

## Until something happens

Counting frames is guessing. `until` lets time pass until the game is where you want it, and `expect` says what must be so:

```json
{"actions": ["move_right"], "until": {"player:x": {">": 400}}, "expect": {"score": 0, "Main/Hud/Score:text": {"has": "Coins"}}}
```

| Name | Stands for |
|---|---|
| `score`, `player:x`, `items:0` | something from `agent_state()`, or a part of it |
| `done` | what `agent_done()` says |
| `Main/Player:position:y` | a property of a node, with the path as in `nodes` |
| `Main/Player:on_floor` | whether a body stands on the floor |
| `Main/Enemy` | whether that node is there: `true` or `false` |
| `sounds` | the files of the sounds that began in this step: `{"sounds": {"has": "jump.wav"}}`, or `[]` for silence |

A plain value must be equal. Otherwise use `=`, `!=`, `>`, `>=`, `<`, `<=`, or `has` for a piece of text, or for something in a list. Everything named must
hold at the same time. If `until` isn't reached, the problem `not_reached` tells what the values were.

Several players at once, with a network between them: `docs/multiplayer.md`. A game you played can become a test: see "Keeping a game as a test" in `docs/testing.md`.

## An observation

| Field | Meaning |
|---|---|
| `state` | what the game tells about itself, see below |
| `reward`, `done` | since the last observation; whether the attempt is over |
| `nodes` | bodies, areas and cameras with position and velocity; and what plays an animation, with its name and `progress` from 0 to 1 |
| `texts` | visible labels and buttons; a button has the place to click |
| `sounds` | what began to play in this step, only when there is something: node, file, volume and bus, and `silent` when nobody could hear it |
| `image` | path and size of the picture; for a `strip` also the `frames` in it |
| `problems` | errors during this step |
| `actions`, `size` | only the first time: the input actions of the game, and how large its screen is |

With `"changes": true` in a step, `state`, `nodes` and `texts` hold only what is new or different since the last observation. Of
a node that was known you get its `path` and the values that changed, of a new one everything. `gone` lists what is no longer
there, such as `{"nodes": ["Main/Coins/Coin2"]}`. What didn't change at all is left out. The first observation and the one after
a reset are always complete.

An agent can't hear, so look at `sounds`: a jump without a sound, or music that begins twice, shows there. Only
`AudioStreamPlayer`, `AudioStreamPlayer2D` and `AudioStreamPlayer3D` are followed. A sound plays in real time, also while the
game stands still, so don't count on the moment it ends.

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

`agent_reset` is called by the command `reset` and before each attempt while learning, not when the game starts. Let it
skip the start screen and begin a round. Without it a reset loads the whole scene again, which is slower.

`agent_rules()` says what must hold in every frame, see `docs/testing.md`.

`agent_bench(progress)` is called each frame by `bench`, from 0.0 to 1.0: begin a round there and move the camera along a
fixed route. Without it `bench` measures whatever the game shows by itself, such as its start screen.

When two nodes give the same name in `agent_state()`, only that of the first is used, and you get the warning `state_twice`.

Positions relative to the player are easier for a small model than positions in the world.

## Without a graphics card

Everything works in a container or on a server, and `docs/container.md` has one with everything in it. `check`, `run`,
`test`, `train` and `play` without pictures draw nothing. Pictures need a screen, or on Linux `xvfb`, which is used by
itself: `apt-get install xvfb mesa-vulkan-drivers`.

- With `mesa-vulkan-drivers` the processor imitates a graphics card with Vulkan. It is slow, but uses the
  real `forward_plus` renderer.
- Without Vulkan the engine goes on with OpenGL and you get the warning `no_graphics_card`. The picture is right, but 3D
  misses effects that only `forward_plus` has. `--renderer gl_compatibility` or that setting in `project.godot` chooses this
  on purpose, and then there is no warning.
- In a real window a game that asks where the mouse is (`get_global_mouse_position()`) gets the place of the real mouse, not
  that of the step. Without a window and with `xvfb` it gets that of the step.

## Movement in one picture

A strip shows a whole jump at the price of one picture. Read it from left to right, then the next row:

```sh
./bouldercat play my_game --steps '[{"frames": 48, "actions": ["jump"], "strip": 6}]'
./bouldercat shot my_game --at 0.2,0.4,0.6,0.8 --strip
```

The edges between the pictures are pink. With `until`, a strip ends early when the condition holds.

## A picture in words

`shot --describe`, or `"describe": true` in a step of `play`, tells what can be seen. A model that can't look at pictures can
work with this, and for one that can it is more exact:

```sh
./bouldercat shot my_game --describe
```

```json
{"seen": [{"path": "Main/Player/Body", "type": "Polygon2D", "part": 0.002, "x": 308, "y": 166, "width": 24, "height": 26, "color": "#e56b3d"}],
 "empty": 0.0, "not_seen": ["Main/Enemy"], "light": {"brightness": 0.15, "contrast": 0.2, "range": 0.7, "black": 0.0, "white": 0.0, "colorful": 0.16},
 "advice": ["No light casts a shadow, so things seem to float. Set shadow_enabled = true on the DirectionalLight3D."]}
```

| Field | Meaning |
|---|---|
| `seen` | each node with something in the picture, the largest first: its part of the screen from 0 to 1, where it is in the coordinates of the game, its mean color, and in 3D its distance from the camera |
| `count`, `at` | five or more of the same are one line, with the middle of each |
| `empty` | the part of the screen with only the sky or the background color |
| `not_seen` | characters of which nothing is visible: behind something, outside the picture, or without anything to draw |
| `light` | the whole picture from 0 to 1. `contrast` leaves out the darkest and the lightest twentieth, `range` hardly anything. `black` and `white` are the parts without any detail left |
| `advice` | what usually makes a game look better and isn't done here. It is taste, so never a problem |

This isn't recognized from the picture: the scene is drawn once more with a color for each node. What stands behind something
else isn't in it, however near it is. Glass counts as solid, particles are left out, and what a shader moves is taken at its
place without that shader. What an add-on made for itself, such as the ground of `BcTerrain`, is one line.

## What changed in a picture

Make a picture before a change, and compare after it:

```sh
./bouldercat shot my_game --describe --output before.png
./bouldercat shot my_game --baseline before.png
```

When more than 0.1% of the picture differs (`--tolerance`), the problem `picture_changed` says where, and which node is gone,
new or moved. `compared.places` has every place with what is there now, and `compared.marked` is a picture in which only the
changes have color. The same game at the same moment gives the same picture, so use this to see that something else did *not*
change. Compare on one computer: another graphics card or renderer draws a little differently, which gives `other_renderer`.

## The shapes for physics

Why does the player hang on that corner? A normal picture doesn't show what the physics sees. With `--shapes` it does:

```sh
./bouldercat shot my_game --shapes
./bouldercat play my_game --window --shapes --steps '[{"frames": 40, "actions": ["move_right"], "image": true}]'
```

Pink moves (characters and rigid bodies), blue stands still, and yellow only notices (areas). In 3D they are lines. The game goes the
same way as without.

## Several sizes of the window

A menu that is right at 1280x720 can be broken on a phone or on a very wide screen:

```sh
./bouldercat shot my_game --scene res://menu.tscn --size 1280x720,390x844,3440x1440
```

This makes a picture for each, with the size in its name. A problem that isn't there in all of them tells in which it is.
`other_window_size` is a warning that the window became another size than you asked, such as on a screen that is too small.

## Can everything be read and clicked?

`shot` always looks for these mistakes, `play` in a step with `"layout": true`, and a test with `await t.layout()`:

| Code | What is wrong |
|---|---|
| `layout_outside` | a text or button is partly or completely outside the screen |
| `layout_cut_off` | a text doesn't fit in its box, so a part isn't shown |
| `layout_overlap` | two texts or buttons lie over each other |
| `layout_button_covered` | something on top of a button catches the click |
| `layout_missing_letters` | the font has no such letter, for example `→` or `中`. It may look right here, and be an empty box in a browser or on another computer |
| `layout_contrast` | letters and what is behind them look too much alike |
| `layout_small_text` | letters are too small for the size of the window |

They are warnings, because a menu may slide in from outside. Texts that move with a camera, follow something in the world
or lie in a scrolling box are not checked for being outside. Text drawn with `draw_string` or inside a picture isn't seen.

The last two are measured in the picture, so they need a window; a test has none. The limits come from others:

- Contrast at least 4.5, or 3 for letters of 24 pixels and more. That is success criterion 1.4.3 of WCAG 2, the rules for
  websites, with its formula: 1 is no difference, 21 is black on white. An outline or shadow counts. Over a landscape or
  picture it must hold for half of what is behind the letters. Buttons that are disabled are left out.
- Letters at least 18 pixels high, from the lowest to the highest part, on a screen of 1920 x 1080. That is Xbox
  Accessibility Guideline 101 for a PC. A window of another size is counted as if it fills such a screen. For a
  television or a small phone take more.
