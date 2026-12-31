# Models

`model` makes 3D things without a program for drawing and without the internet: a tree, a crate, a house, a knight, a horse. Each is
a scene that you can put in the game at once, with its mesh, its colors and what the physics needs. People and animals have bones, and
can walk, run and more.

```sh
./bouldercat model my_game                                              # all kinds
./bouldercat model my_game models/oak --make tree
./bouldercat model my_game models/pine --make pine --count 4            # four that differ, for a forest
./bouldercat model my_game models/crate --make crate --moves            # falls, and can be pushed
./bouldercat model my_game models/hero --make person --seed 4           # walks, runs, jumps, waves
```

What comes out is yours: no license, no name to mention.

![A village with houses, a well, trees and high grass, and people, a knight, a dog and a horse in it. Everything was made by commands](../site/img/village.webp)

![The 40 kinds of things next to each other](../site/img/models.webp)

What grows: `tree`, `birch`, `pine`, `palm`, `bush`, `grass`, `fern`, `flower`, `mushroom`, `cactus`, `rock`, `rocks`, `cliff`, `stump`,
`log`. Things: `crate`, `barrel`, `chest`, `pot`, `coin`, `gem`, `crystals`, `table`, `chair`, `bench`, `lamp`, `torch`, `campfire`,
`sign`, `ladder`. Buildings: `fence`, `stone_wall`, `well`, `pillar`, `arch`, `stairs`, `bridge`, `tent`, `house`, `tower`.
What lives: `person`, `knight`, `robot`, `zombie`, `dog`, `cat`, `horse`, `bird`, `fish`, `spider`, `slime`.

**Look at `data.picture`.** It shows the model from the front and from behind. `--seed 2` gives another one of the same kind, and
`--color '#c23b2a'` another main color: the leaves of a tree, the wood of a crate, the walls of a house.

## Use a model

`models/oak --make tree` gives `models/oak.tscn` and `models/oak.res`. The scene is a `StaticBody3D`, or a `RigidBody3D` with
`--moves`. Its origin is at its foot and its front is at +z, so put it on the ground as it is:

```sh
./bouldercat scene my_game main.tscn --edit '[{"add": "res://models/oak.tscn", "name": "Oak", "set": {"position": [4, 0, -2]}}]'
```

- For hundreds of trees or tufts of grass give the mesh to a `BcScatter`, as in `docs/open-worlds.md`: `scatter.mesh = load("res://models/oak.res")`.
- From far away the engine draws it with fewer triangles by itself. `triangles` in the answer is what it has close by.
- The shadows in the corners are in its colors. They cost nothing, also on a phone.
- Leaves and grass move in the wind. Their material is `mesh.surface_get_material()` with a `wind` in meters per second. In the `outside`
  of a `BcSky` they follow the weather, and get wet and white. For this the project needs `addons/bouldercat`; without it they stand still.
- You can walk into a `house`. `lamp`, `torch` and `campfire` glow and light nothing: add an `OmniLight3D`.

Real materials make a building look finished. `materials` in the answer says which parts can have one of their own, and `--use` puts
those of `./bouldercat texture` on it. A roof leans over, so its material needs `--moves`:

```sh
./bouldercat texture my_game textures/plaster --make plaster
./bouldercat texture my_game textures/roof --make roof --moves
./bouldercat model my_game models/house --make house --use wall=textures/plaster,roof=textures/roof
```

## People and animals

![A person, a knight, a robot, a zombie, a dog, a cat, a horse, a bird, a fish, a spider and a slime](../site/img/bodies.webp)

`models/hero --make person` gives the scene, the mesh, and `models/hero_clips.tres` with its movements. **Every `--seed` of a `person`
is somebody else**: skin, hair, clothes and height. `--color` is the shirt, the coat of an animal or the cloth of a knight.

Put the scene below a `CharacterBody3D`, with its feet where the feet of that are, and it moves by itself. In the `3d` template, where
the middle of the player is 0.9 m high, this gives the player a body:

```sh
./bouldercat scene my_game main.tscn --edit '[{"remove": "Player/Mesh"}]'
./bouldercat scene my_game main.tscn --edit '[{"add": "res://models/hero.tscn", "parent": "Player", "set": {"position": [0, -0.9, 0]}}]'
```

That is the work of `BcBody`, the script on the scene. It looks at the `velocity`, turns the body to where that goes, plays `idle`,
`walk`, `run`, `jump` or `fall`, and lets the clip go as fast as the feet need. So your script only moves the `CharacterBody3D`. Below
another node, such as a `PathFollow3D`, it looks at how far it was moved. All else you ask for:

```gdscript
extends CharacterBody3D

@onready var hero: BcBody = $Hero


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_accept") and not hero.is_acting():
		hero.act("attack")


func lose() -> void:
	hero.act("die", true) # true: it stays down, until stop_acting().
```

| Who | Clips |
|---|---|
| on two legs | `idle`, `walk`, `run`, `jump`, `fall`, `attack`, `hit`, `die`, `wave`, `sit` |
| on four legs | `idle`, `walk`, `run`, `jump`, `fall`, `attack`, `hit`, `die`, `eat` |
| `bird` | `idle`, `walk`, `fly`, `glide`, `hit`, `die` |
| `fish` | `idle`, `swim`, `die` |
| `spider` | `idle`, `walk`, `attack`, `hit`, `die` |
| `slime` | `idle`, `walk`, `run`, `jump`, `fall`, `attack`, `hit`, `die` |

- `clips` in the answer has how long each takes, and the `speed` in m/s at which the feet of `walk` and `run` don't slide. From the
  slowest to the fastest a clip is stretched up to 2.5 times: a person looks right up to about 9 m/s.
- `bones` has the names of the bones. To put something in a hand, add a `BoneAttachment3D` below `Hero/Skeleton` with
  `bone_name = "RightHand"`.
- It has no shape for the physics. That is the `CollisionShape3D` of the `CharacterBody3D`.
- For a crowd: `crowd.dress(load("res://models/hero.tscn"), {"idle": 0.0, "walk": 1.4, "run": 3.6})`, see `docs/open-worlds.md`.
- These are figures as in a cartoon. For people that look real take a `.glb` with a free license. `BcBody` moves that too, when its clips
  have these names, and `BcMotion` moves it by many recordings: `docs/gameplay.md`.

## Begin with a kind, and add to it

A recipe with `make` begins with one of the kinds. What you write next to it comes on top: `parts`, `materials`, `bones` and `clips`.
This is a person with a hat, who can dance:

```json
{"make": "person", "seed": 5,
 "parts": [
  {"shape": "cylinder", "radius": 0.19, "height": 0.02, "at": [0, 1.75, 0], "color": "#2b2624", "bone": "Head"},
  {"shape": "cylinder", "radius": [0.12, 0.13], "height": 0.2, "at": [0, 1.85, 0], "color": "#2b2624", "bone": "Head"}],
 "clips": {"dance": {"seconds": 1.2, "ground": true, "turn": {
  "Hips": [[0, 0, 8], [0, 12, 0], [0, 0, -8], [0, -12, 0]],
  "LeftUpperArm": [[0, 0, 60], [0, 0, 120]], "RightUpperArm": [[0, 0, -120], [0, 0, -60]],
  "LeftUpperLeg": [-10, -45, -10, 0], "LeftLowerLeg": [20, 80, 20, 0],
  "RightUpperLeg": [-10, 0, -10, -45], "RightLowerLeg": [20, 0, 20, 80]}}}}
```

`act("dance")` plays it. A clip with the name of one that is there takes its place.

## Clips and bones

| Field of a clip | What it does |
|---|---|
| `seconds`, `loop` | how long it takes; `false` for what happens once, such as an attack |
| `speed` | how fast the feet go, in m/s, for `BcBody`. With `ground` it is worked out from the soles |
| `turn` | for each bone a list of keys, spread evenly over the clip: `[x, y, z]` in degrees, or one number for around x |
| `move` | the same with meters from where the bone rests |
| `scale` | the same with how large it is: `[1.2, 0.8, 1.2]` is squashed |
| `ground` | true: the body goes up and down by itself, so that the lowest sole always stands on the ground |

A model looks to +z, and its left hand is at +x. Around x a leg goes **forward below 0** and backward above 0, a knee bends above 0, and
a back leans forward above 0. Around z the left arm goes up above 0, and the right arm below 0. The arms hang at rest.

Look at a clip before you use it. This shows six moments of the dance in one picture:

```sh
./bouldercat model my_game models/dancer --recipe dancer.json --clip dance
```

An own body needs `bones` as well: `{"Body": {"at": [0, 0.5, 0]}, "Head": {"at": [0, 0.9, 0], "parent": "Body"}}`. `at` is a place in the
model, not one from the bone above it. `soles` of a foot is a list of places below it that can touch the ground, for `ground`. Each part
says with `bone` which one it follows. With a list, such as `["LeftUpperArm", "LeftLowerArm"]`, it bends where the second begins, over
`blend` meters. That is for a `tube` or a `loft`, which have points in between. `recipe` in the answer of `--make dog` is a whole
example.

## A model of your own: the recipe

A recipe is a list of parts. This is a desk with a screen on it. Write it to `desk.json`, and make it with
`./bouldercat model my_game models/desk --recipe desk.json`:

```json
{"materials": {"screen": {"rough": 0.1, "glow": "#1d5fa8"}},
 "parts": [
  {"shape": "box", "size": [1.4, 0.05, 0.7], "at": [0, 0.74, 0], "round": 0.01, "color": "#b98d5a"},
  {"shape": "box", "size": [0.06, 0.72, 0.06], "at": [0.63, 0.36, 0.28], "mirror": "xz", "color": "#3a3d42"},
  {"at": [0, 0.765, -0.15], "parts": [
    {"shape": "cylinder", "radius": [0.12, 0.09], "height": 0.03, "at": [0, 0.015, 0], "color": "#24262a"},
    {"shape": "box", "size": [0.04, 0.2, 0.03], "at": [0, 0.12, -0.02], "color": "#24262a"},
    {"shape": "box", "size": [0.62, 0.38, 0.03], "at": [0, 0.35, 0], "round": 0.008, "color": "#24262a"},
    {"shape": "box", "size": [0.58, 0.33, 0.01], "at": [0, 0.355, 0.015], "color": "#7fb6e8", "material": "screen", "solid": false}]}]}
```

Lengths are in meters, y is up, and the ground is at y = 0. **`at` is the middle of a part, not its underside**, as with the meshes of
Godot. When a part hangs in the air, `model` warns with `part_floats`.

`recipe` in the answer is what a kind was made of, or the file with that when it is long. That is the easiest begin: make a `chair`,
change its recipe and give it back.

| `shape` | What it is | Its own fields |
|---|---|---|
| `box` | a plank, a wall, a stone | `size`, `round` (how far the edges are taken off), `taper` (0.5: half as wide at the top) |
| `cylinder` | a post, a wheel, a cone | `radius` or `[bottom, top]`, `height`, `sides`, `round` |
| `ball` | a head, and with `cuts` a rock | `radius` or `[x, y, z]`, `bumpy` (0 to 1), `bumps`, `cuts` (how many flat sides), `detail` (0 to 5) |
| `turned` | a pot, a barrel, a lamp post: a line that goes around | `line` of `[from the middle, height]`, `sides`, `ring` (a tire: the line is closed) |
| `loft` | a body, a head, a fish: ovals on top of each other | `line` of `[height, width, depth]`, with how far to the front as a fourth, `sides`, `steps` (3: round in between), `square` (0 to 1) |
| `plate` | a shape cut out of a board: a gable, an arrow, a star | `line` of `[x, y]` around it, `depth` |
| `tube` | a branch, a pipe, a rope | `line` of `[x, y, z]`, `radius` or a list of them, `sides`, `steps` (3: bent, without corners) |
| `leaves` | a ball of leaves | `radius`, `count`, `leaf` as `[length, width]`, `sway` |
| `fronds` | long leaves from a stem: grass, a fern, petals, the branches of a pine | `count`, `length`, `width`, `up` and `droop` in degrees, `bends`, `jagged`, `fold`, `begins`, `uneven`, `spread`, `rows` over a `height`, `sway` |

Every part can have:

| Field | What it does |
|---|---|
| `at`, `turn` | where its middle is, and how it is turned, in degrees around x, y and z |
| `color`, `vary` | one color, or a list from its underside to its top; how much lighter or darker each one may be, such as 0.1 |
| `repeat` | `{"count": 5, "step": [0.4, 0, 0]}` for a row, `{"count": 8}` for a ring around the middle, or a list of both |
| `mirror` | `"x"`, `"z"` or `"xz"`: also on the other side. For the four legs of a table |
| `scale` | how much larger, one number or `[x, y, z]`; `[-1, 1, 1]` is mirrored |
| `bone`, `blend` | which bone it follows, see above |
| `parts` | instead of a shape: parts that belong together, to put, turn and repeat as one |
| `material` | a name from `materials`: `rough` and `metal` from 0 to 1, `glow` as a color, `clear` (1 is invisible), `sways` in the wind |
| `flat` | every triangle shows, as in a game of few polygons |
| `solid`, `shown` | false: not for the physics; not to be seen |

A box, cylinder or ball becomes that shape for the physics, and anything else a shape around its points without dents. Many small parts
make many shapes, so give a fence one box with `"shown": false`, and its boards `"solid": false`. The kinds do that too.

## Look at one scene

`shot` with `--scene` shows any scene, also one enemy or one model that has no camera: then the tool brings a camera, light and a
floor, and `seen_with` in the answer says so. Each next picture is from another side, so this goes all around it:

```sh
./bouldercat shot my_game --scene res://models/desk.tscn --at 0.1,0.2,0.3,0.4 --strip
```
