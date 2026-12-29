# Games for several players

A game over a network goes wrong in ways that one player never sees: a door that is open for one and closed for another, a
hit that counts twice, a player who comes later and finds an empty world. `play --players` starts several games at once that
play together over a network with delay and loss, and tells what each of them sees. It works with any game that uses the
multiplayer of Godot.

## A game that hosts and joins

`play --players 3` starts the game three times. The first gets `--host` and the others `--join=127.0.0.1`, which a game reads
with `OS.get_cmdline_user_args()`. This is all it takes:

```gdscript
extends Node

const PORT := 7777


func _ready() -> void:
	multiplayer.server_disconnected.connect(leave)
	multiplayer.connection_failed.connect(leave)
	for argument in OS.get_cmdline_user_args():
		if argument in ["--host", "--server"]:
			host()
		elif argument.begins_with("--join="):
			join(argument.trim_prefix("--join="))


func host() -> void:
	var peer := ENetMultiplayerPeer.new()
	if peer.create_server(PORT, 8) == OK:
		multiplayer.multiplayer_peer = peer


func join(address: String) -> void:
	var peer := ENetMultiplayerPeer.new()
	if peer.create_client(address, PORT) == OK:
		multiplayer.multiplayer_peer = peer


func leave() -> void: # Without this, is_server() and the like give an error in every frame.
	multiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()
```

A person uses the same words: `godot --path my_game -- --join=192.168.1.20`. A game with buttons to host and join works too:
let one player press the one, and the others the other.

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

These are names from `agent_state()`, or a part such as `ball:x`. `{"ball": 0.5}` allows a difference. Better still, the game
says itself what must be the same, and `"same": true` looks at all of it:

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
