# Games for several players

A game over a network goes wrong in ways that one player never sees: a door that is open for one and closed for another, a
hit that counts twice, a player who comes later and finds an empty world. `play --players` starts several games at once that
play together over a network with delay and loss, and tells what each of them sees. It works with any game that uses the
multiplayer of Godot.

## Hosting and joining

`BcNet`, in the add-on that every game made with `new` has, makes the connection. This is a game that others can join:

```gdscript
extends Node


func _ready() -> void:
	BcNet.it.ended.connect(func(why: String) -> void: print(why, ", so you go on alone"))
	BcNet.it.from_command_line() # --host, --server or --join=192.168.1.20


func _on_host_pressed() -> void:
	if BcNet.it.host() == OK:
		print("Others at home can join at ", BcNet.addresses())


func _on_join_pressed(address: String) -> void:
	BcNet.it.join(address)
```

- It is the ordinary multiplayer of Godot, so `@rpc`, `MultiplayerSpawner` and signals such as `multiplayer.peer_connected` work
  with it. The game keeps the connection in `multiplayer.multiplayer_peer`.
- Without a connection `multiplayer.is_server()` is true. So a game that lets the server decide works for one player as well,
  with the same code.
- When the host leaves, `ended` comes after the nodes that the server had spawned are gone, and the game goes on alone.
  `BcNet.it.leave()` is for who wants to go. `BcNet.it.was` is then the id that this player had, for finding what was theirs.
- People at home reach each other as it is. Over the internet the host has to open UDP port 7777 in the router. That is free, and
  so is everything else here: there is no service in between.
- A browser can join but not host, and only reaches WebSockets: `BcNet.it.host(7777, 8, true)`, and `--join=ws://address:7777`.

`play --players 3` starts the game three times. The first gets `--host` and the others `--join=127.0.0.1`. A game with a
connection of its own reads those with `OS.get_cmdline_user_args()`. A person uses the same words:
`godot --path my_game -- --join=192.168.1.20`. Buttons work too: let one player press the one, and the others the other.

## Moving without waiting

If a key goes to the server first, a player only moves after the ping. If each game moves its own player, everybody can cheat,
and two games disagree about who fell. `BcSync` does what the big shooters do: your own game moves you at once, the server does
the same step a moment later, and when they differ the server is right.

It is a child of what it keeps the same. The player moves in one function, by what is in `input` alone:

```gdscript
extends CharacterBody3D

@onready var sync: BcSync = $Sync # Its values: position, velocity. Its looks: the mesh.


func _enter_tree() -> void:
	$Sync.player = str(name).to_int() # The server names each player after its id.


func net_input() -> Dictionary: # Only in the game of this player.
	return {"way": Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down"), "jump": Input.is_action_pressed("ui_accept")}


func net_step(input: Dictionary, delta: float) -> void: # Here, on the server, and once more after a correction.
	var way: Vector2 = input.way.limit_length(1.0) # What comes from somebody else can be anything.
	velocity.x = way.x * 6.0
	velocity.z = way.y * 6.0
	velocity.y -= 25.0 * delta
	if input.jump and is_on_floor():
		velocity.y = 9.0
	move_and_slide()
```

| Of `BcSync` | Meaning |
|---|---|
| `player` | whose input moves it: the id of a player, 1 for the host. 0: the server moves it in its own way, such as a door, a crate or a robot |
| `values` | the properties that are the same everywhere. All that `net_step()` changes and needs again has to be here, such as the time until the next jump |
| `looks` | the child that is drawn. After a correction it goes to its place smoothly |
| `margin` | how far the two may be apart before it is corrected |
| `corrections` | how often that was. Put it in `agent_state()`: when it grows while nobody is pushed, `net_step()` uses something that differs |
| `on_floor` | as `is_on_floor()`, and it is right for the others too |
| `leap()` | call it on the server after putting it somewhere else, such as for a new round. Then nobody sees it slide there |
| `seen_by(player)` | where it was on the screen of that player when it did this, so a shot that hit there is a hit |

- Don't read `Input` in `net_step()`, use no random numbers there and nothing that only one game knows. `BcNet.it.again` is true
  while it is done once more: play no sound then.
- What only the server may decide stands behind `if multiplayer.is_server()`, such as pushing somebody else.
- For something that happens at a moment, such as a bridge that falls, tell the tick beforehand:
  `BcNet.it.tick + 40`. Each game does it when its own `BcNet.it.tick` gets there, which is the same moment of the game for all.
- A `RigidBody` only falls and rolls on the server. The others see it move.
- The server uses each input once, in order, and not faster than time goes. So a changed game can't run faster. Input of other
  types than `net_input()` gives is thrown away.
- Others are shown a little in the past, the ping and about 50 ms, or it would be a guess. More when their line is bad.
- Each moving thing costs about 2 kB per second for each player. It is made for tens of them, not for thousands.

Tried with `play --players 3`: with a ping of 250 ms, 40 ms of jitter and 5% loss, running and jumping gave no correction at all.

## A finished one: Last Dry Cat

`./bouldercat new my_game --template multiplayer` is a small game to look at, or to go on from: up to eight cats on an island that
sinks piece by piece. Push the others into the sea, and stay dry yourself. One player presses "Play with others", and the rest
type the address that it shows. Who is alone plays against bots. It works with keys, a gamepad and fingers, and has no model,
picture or sound file in it.

| File | What to look at |
|---|---|
| `main.gd` | All that the server decides goes to everybody in one piece, `_tell()`, each time that something changes. So who comes later knows as much as the rest, and nothing can be missed |
| `cat.gd` | `net_step()` moves a cat for its player at once. Who is pushed is for the server to say. It asks `seen_by()`, so a push that hits on your screen is a hit |
| `island.gd` | The server tells 80 ticks beforehand when a tile sinks. All else follows from that tick, so it is sent once and not 60 times per second |
| `bot.gd` | Gives the same input as a player, on the server only. A bot takes the place of who leaves, and makes room for who comes |
| `tests/` | Three games with several players, made by `play`: somebody leaves and comes back, the host stops, and a line with a ping of 250 ms on which nothing needs correcting |

`agent_state()` tells where the other cats and the tiles around you are, and how long each tile still stands.

## Playing with several at once

```sh
./bouldercat play my_game --players 3 --steps '[{"frames": 60}, {"frames": 40, "players": {"1": {"actions": ["jump"]}, "2": {"actions": ["move_right"]}}}, {"frames": 30, "same": ["score"]}]'
```

All games stand still between the steps, and go on together, frame by frame. A step has the fields of `docs/playing.md`, and
these:

| Field | Meaning |
|---|---|
| `players` | what each player does or expects by itself: `actions`, `keys`, `mouse`, `gamepad`, `type`, `until`, `expect`, `image` and the like. What stands outside of it holds for all |
| `same` | what must be the same in every game after this step, see below |
| `net` | another connection from now on: `{"ping": 200, "jitter": 30, "loss": 5}`. Inside `players` for one of them |
| `join` | who begins now, such as `[3]`: somebody who comes in the middle of a game |
| `leave` | whose game ends now, such as `[2]`. `[1]` or `["server"]` ends that of the host |

An `until` ends the step when it holds for everybody who has one. The answer has `players` with an observation for each, and
in it `net`: the `id` of this game, who it is `connected` with, and the bytes it `sent` and `received` per second in this step.
`until` and `expect` can use those too: `{"net:sent": {"<": 20000}}`.

With `"image": true` there is also one picture with all screens at the same moment. That shows at a glance what the delay does.

`--server` starts one game more, with the name `server`, that gets `--server` instead of a player: for games with a server of
their own. `--stdio` and the MCP tools `play_start`, `play_step` and `fuzz` take the same.

## The network between them

| Switch | Meaning | Default |
|---|---|---|
| `--ping` | milliseconds from a player to the server and back | 80 |
| `--jitter` | milliseconds that something can be later than that | 10 |
| `--loss` | percent of the packets that get lost | 1 |

The default is a normal connection at home, because a game that was only tried without delay breaks on the first evening with
friends. Try 200, 50 and 5 as well, for a bad one.

- What a game sends reliably always arrives, in order. A packet that got lost comes later, and holds up the ones after it.
- What it sends unreliably can get lost, and can overtake something else. `unreliable_ordered` leaves out what comes too late.
- What a game sends in one frame shares packets of 1392 bytes, as in ENet, and those get lost as a whole.
- With `"loss": 100` the cable is out. After 5 seconds both sides notice.
- The same `--seed` gives the same delays and losses, so a game goes the same way each time. Each player has random numbers of
  its own, as on another computer: what is the same only by luck is not the same here.

The connection that the game makes, such as an `ENetMultiplayerPeer` or `WebSocketMultiplayerPeer`, is replaced before
anything is sent. So nothing goes over a real network, and time passes as fast as the computer can.

## The same for everybody

Most mistakes in such a game are of one kind: something changes in one game, and the others don't hear of it. Name what must be
the same, and give the network a moment to be quiet:

```json
{"frames": 60, "same": ["score", "doors"]}
```

These are names from `agent_state()`, or a part such as `ball:x`. `{"ball": 0.5}` allows a difference. A game that left the
others, or whose host has stopped, plays alone, so it isn't compared. One that lost its connection by a bad line is. Better
still, the game says itself what must be the same, and `"same": true` looks at all of it:

```gdscript
extends Node

var score := 0
var ball := Vector2.ZERO


func _ready() -> void:
	add_to_group("agent")


func agent_state() -> Dictionary:
	return {"score": score, "ball": ball}


func agent_same() -> Dictionary: # A list of names will do, when nothing may differ.
	return {"score": 0, "ball": 1.0}
```

With that, `fuzz` finds such mistakes by itself:

```sh
./bouldercat fuzz my_game --players 3
```

Everybody presses something of their own, connections get bad, players leave and come back. Now and then nobody does
anything for two seconds, and then everything in `agent_same()` must be the same. What isn't is made as short as possible and
becomes a test, such as: player 1 presses `open`, two seconds pass, and the door is still closed for player 2.

## As a test

A game with several players can be kept as any other, see `docs/testing.md`. The file remembers how many there were and how the
network was, and `test` plays it again:

```sh
./bouldercat play my_game --players 2 --steps '[{"until": {"net:connected": {"has": ""}}}, {"players": {"2": {"actions": ["jump"]}}, "frames": 60, "same": true}, {"cmd": "save", "name": "both_see_the_jump"}]'
```

The first `until` waits until everybody has a connection. A test function in GDScript has one game, so what needs more is
tested this way.

## What goes wrong most

| Mistake | What to do |
|---|---|
| A player changes the score or the world itself | It asks the server with `rpc_id(1, ...)`, the server decides and tells all. Look at `multiplayer.get_remote_sender_id()`, not at who the packet says it is |
| Who comes later misses what happened before | On `peer_connected` the server sends the new one how things are. `MultiplayerSpawner` and `MultiplayerSynchronizer` do that by themselves |
| Something is sent before there is a connection | Wait for `connected_to_server` |
| The game goes on after the host has left | `server_disconnected`, see `leave()` above. Otherwise you get `net_ended` |
| Random numbers differ | Only the server rolls the dice, or it sends the seed |
| A name differs, so an RPC doesn't find its node | Give nodes that are made in a script the same `name` everywhere, such as the id of the player |
| Everything is sent reliably, 60 times per second | Positions go `unreliable_ordered`: the next one is there before a lost one could be sent again |

## What is different from a real network

- Only the multiplayer of the whole scene tree is passed on. A second `MultiplayerAPI` for a part of it and your own sockets
  use the real network.
- Ask `multiplayer.get_unique_id()` after `connected_to_server`. Here the players are 1, 2 and 3, and the number from before
  that signal is another one.
- `replication_interval` counts in frames here, so it goes as fast as the game does. What the game measures with
  `Time.get_ticks_msec()` doesn't.
- A real connection can take up to 30 seconds to notice that the other side is gone. Here it is always 5.
