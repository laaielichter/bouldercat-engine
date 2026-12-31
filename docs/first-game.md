# A first game

From nothing to a page that a friend can open, in ten commands. Nothing here needs an account, money or an editor, and you don't have
to know Godot. Every command and answer on this page is run by a test. On Windows write `py bouldercat` instead of `./bouldercat`.

## A game to begin with

```sh
./bouldercat setup                          # once: downloads the engine
./bouldercat new my_game --template 2d
./bouldercat shot my_game                   # a picture of it, after one second
```

The answer of `shot` names the picture: `my_game/.bouldercat/shot_0.png`. Look at it. A small cat stands in the middle and five coins lie around it.
To play it yourself, make the web version: that is the last step below.

`main.gd` has the rules, `player.gd` how the cat walks, `main.tscn` what is there, and `tests/` what must keep working.
`./bouldercat outline my_game` tells the same in few words, for any game.

## Somebody who chases you

Make `my_game/ghost.gd`:

```gdscript
extends Area2D
## Follows the player, slower than the player walks.

signal caught

const SPEED := 90.0

@export var target: Node2D


func _ready() -> void:
	body_entered.connect(_on_body_entered)


func _physics_process(delta: float) -> void:
	position = position.move_toward(target.position, SPEED * delta)


func _on_body_entered(body: Node2D) -> void:
	if body == target:
		caught.emit()
```

And put it in the scene: a place that notices bodies, its shape, how it looks, and who hears that it caught somebody.

```sh
./bouldercat scene my_game main.tscn --edit '[
  {"add": "Area2D", "name": "Ghost", "set": {"position": [40, 40], "script": "res://ghost.gd", "target": "../Player"}},
  {"add": "CollisionShape2D", "name": "Shape", "parent": "Ghost", "set": {"shape": {"type": "CircleShape2D", "radius": 12}}},
  {"add": "Polygon2D", "name": "Body", "parent": "Ghost", "set": {"color": "#b9a7ff", "polygon": [-11, 12, -11, -4, -6, -11, 6, -11, 11, -4, 11, 12, 5, 7, 0, 12, -5, 7]}},
  {"connect": "caught", "from": "Ghost", "to": ".", "method": "start"}
]'
```

`start()` is in `main.gd` already: it puts everything back. The ghost has to go back too, so add a line below `player.velocity = Vector2.ZERO`,
with a typing error in it:

```gdscript
	$Ghost.postion = AREA.position
```

## A mistake that nobody sees

The engine says nothing about that line until it runs. `check` does:

```sh
./bouldercat check my_game --text
```

```text
warning: res://main.gd:27: Nothing in this game or the engine has a "postion". [script_unknown_member]
  hint: Did you mean position?
```

Repair it yourself, or let `check` do what is clear:

```sh
./bouldercat check my_game --fix
```

## A mistake that only shows while playing

Make `my_game/tests/test_ghost.gd`. A test plays a piece of the game, and says what must be true:

```gdscript
extends RefCounted


func test_the_ghost_catches_who_stands_still(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	main.score = 3
	await t.until(func() -> bool: return main.score == 0)


func test_running_away_helps(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	main.player.position = Vector2(60, 340)
	await t.frames(120, ["move_right"])
	t.ok(main.get_node("Ghost").position.distance_to(main.player.position) > 100.0, "the ghost is slower")
```

```sh
./bouldercat test my_game --text
```

Both pass, and still there is a mistake:

```text
error: res://main.gd:35: Can't change this state while flushing queries. Use call_deferred() or set_deferred() to change monitoring state instead. [engine_error]
  hint: This runs during a collision, and physics can't change then. Use set_deferred("disabled", true) for a property and call_deferred() for a function.
```

The ghost touches the cat, `start()` removes the coins and makes new ones, and all that happens in the middle of a collision. So the ghost
tells it a moment later. In `ghost.gd`, instead of `caught.emit()`:

```gdscript
		caught.emit.call_deferred()
```

Run `test` again: `passed: 4`, and no problems.

## Look at it again

```sh
./bouldercat shot my_game --at 1 --describe --text
./bouldercat fuzz my_game --minutes 1
```

`--describe` tells in words what can be seen, where and in which color, for who can't look at a picture. Here it also says that nearly the whole
picture is one plain color: a good next change. `fuzz` plays the game at random for a minute of game time and looks for what goes wrong.

## Give it to somebody

```sh
./bouldercat export my_game --platform web --output my_game_web
```

This makes a folder with a web page, opens it in a browser without a window when there is one, and tells what went wrong there. Look at the
picture that the answer names. To play it yourself, start a small server and go to `http://localhost:8000`:

```sh
python3 -m http.server --directory my_game_web
```

For a friend it has to be on the web. Two places that cost nothing:

- [itch.io](https://itch.io): make a `.zip` of what is in the folder, upload it to a new project of the kind HTML, and choose that it is
  played in the browser.
- [GitHub Pages](https://docs.github.com/pages): put the folder in a public repository and turn Pages on in its settings.

`--platform windows`, `linux`, `macos` and `android` make a game that runs without a browser: `docs/export.md`.

## What now

- Another template begins further: `platformer`, `racing`, `shooter`, `multiplayer`, or `complete` with menus and settings.
- `docs/writing-games.md` tells how scenes and scripts go together, with the mistakes that are made most.
- `./bouldercat why my_game Ghost touches Player` answers when nothing happens and there is no error: `docs/debugging.md`.
- `./bouldercat docs how do I save a game` finds the page that you need.
