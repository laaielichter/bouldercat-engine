# Neural networks

Three things work today: learning without any package, learning with your own library, and running a small network inside
the game.

## Learn to play, without installing anything

```sh
./bouldercat new balance_game --template balance
./bouldercat train balance_game --axes move_left:move_right --observe x,speed,angle,spin --goal 450
./bouldercat shot balance_game --at 6
```

This took 33 seconds on 4 processor cores without a graphics card, and the network then kept the pole up in 20 of 20 new
attempts. It writes `policy.json`, and with that file the game plays by itself.

`--axes` names what the network controls: `left:right` is one axis from -1 to 1, `jump` is a button that is pressed above
0. `--observe` names values from `agent_state()`. `--hidden 16,16` makes it larger, `--frames 4` lets it decide every four
frames. As many games run next to each other as the processor has threads; `--workers` changes that, and the result stays
the same. The game needs the functions in `docs/playing.md`.

### Stopping and going on

`policy.json` is written after every generation, so after Ctrl+C, a crash or `--limit 600` (seconds) there is a network that
plays. The same command with `--continue` goes on from there. It has to be the same network: other `--axes`, `--observe`,
`--hidden` or `--frames` is the error `policy_differs`. Without `--continue` it begins anew, and the earlier file is kept as
`policy.before.json`. `ended_by` in the answer tells why it stopped: `goal`, `generations`, `limit` or `interrupted`.

### When it doesn't learn

- Give a reward that comes early. With +1 for a coin and -1 for an enemy, most first attempts score nothing and there is
  nothing to choose from. Add a little for coming closer, as in the example below.
- Try `--hidden ""` first: without hidden layers there are far fewer weights to find.
- Let `agent_state()` give what matters, relative to the player and between about -1 and 1.
- In a test with a small game about catching things, these made the difference between learning nothing in 15 generations
  and a mean of 20 points after 22.

```gdscript
extends Node2D

var reward := 0.0
var last_distance := 0.0


func _physics_process(_delta: float) -> void:
	var distance := position.distance_to(Vector2(300, 200)) # The place of the coin.
	reward += (last_distance - distance) * 0.01
	last_distance = distance
```

### Your own game

The network is played by `addons/bouldercat/mlp.gd`. A game made with `new` has it. Copy the folder `addons/bouldercat` to a
game that you wrote from nothing. `"frames"` in `policy.json` is how many physics frames each decision took while learning:
decide just as often in the game, and hold the input in between.

The method is the cross-entropy method. It is good for up to a few hundred weights and rewards that come early. For
anything larger, use the next section.

## Learn with your own library

```python
import sys

sys.path.insert(0, "tools")
from bouldercat.env import Env

env = Env("balance_game", axes=["move_left:move_right"], observe=["x", "speed", "angle", "spin"])
observation, info = env.reset(seed=1)
for _ in range(100):
    observation, reward, terminated, truncated, info = env.step([0.0])
    if terminated or truncated:
        observation, info = env.reset(seed=2)
env.close()
```

`reset` and `step` mean the same as in Gymnasium. For a library that insists on a `gymnasium.Env`, wrap it in a class with
two `Box` spaces. With `image=True` every observation also has a picture. Start several `Env` objects to use more cores:
each is its own process.

While learning, the game has the environment variable `BOULDERCAT_TRAINING`. The template uses it to let go of an earlier
policy.

## Run a network inside a game

`addons/bouldercat/mlp.gd` is a small network in plain GDScript. It works in every export.

```gdscript
extends Node

var brain := BcMlp.load_file("res://policy.json")


func decide(distance: float, speed: float) -> float:
	return clampf(brain.run(PackedFloat32Array([distance, speed]))[0], -1.0, 1.0)
```

The file is `{"activation": "tanh", "layers": [{"weights": [[...]], "bias": [...]}]}`, one row of weights per output, so any
library can write it. `"relu"` works too. It runs on the processor, one multiplication at a time: fine for a few thousand
weights, not for a picture.

## Larger networks

Not part of this repository yet. These are made by others and have an MIT license. We have not tested them with this
engine:

- [Godot RL Agents](https://github.com/edbeeching/godot_rl_agents): training with Stable-Baselines3, Sample Factory, RLlib
  and CleanRL. Running ONNX files in the game needs the .NET version of Godot.
- [Godot Native RL](https://github.com/minigraphx/godot-native-rl): runs networks with ncnn, without .NET.
- [iree.gd](https://github.com/RechieKho/iree.gd): runs networks with IREE, also on the graphics card.

Our own plan is in `docs/ROADMAP.md`.

## A language model as a player or a character

Use `play --stdio` or MCP to let a model play. A model that talks inside the game is a server next to it: let the game send
an `HTTPRequest` to a local server, never block a frame on the answer, and treat what comes back as text, not as code.
