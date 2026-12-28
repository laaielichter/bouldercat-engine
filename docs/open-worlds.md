# Large open worlds

Three nodes that make a world without an end, with only what is near in the game. They are in `addons/bouldercat`, so a game
made with `new` has them, and they work in the official Godot too. `./bouldercat new my_world --template world` is a small
game with all three.

| Node | What it does |
|---|---|
| `BcTerrain` | ground with hills: fine near by, coarse far away, solid near the player |
| `BcScatter` | strews trees, stones or grass by rules |
| `BcWorld` | cuts everything else into cells, and has only the near ones in the game |

They follow what is in `follow`, usually the player. When that is empty they follow the current camera. Work is done on
other threads. What the player stands on is waited for, the rest arrives when it is ready.

In `test`, `play`, `train` and `shot` they wait for everything, so the same game goes the same way on every computer.
`bench` and a real game don't wait.

## Ground

```gdscript
extends Node3D

@onready var player: Node3D = $Player


func _ready() -> void:
	var ground := BcTerrain.new()
	ground.height = 60.0
	ground.follow = [player]
	add_child(ground)
	player.position = ground.on_ground(Vector3(100, 0, 50)) + Vector3.UP
```

Without more it makes hills from noise. There are three other ways to give it a form, and the first of these that is set wins:

- `shape`: a function `func(x: float, z: float) -> float` that gives the height. Use it for roads, rivers and flat places to
  build on. It runs on several threads at once, so it may only read.
- `height_map`: a picture, black is low and white is high, `map_size` meters wide around the origin. Use EXR or 16 bits; with
  8 bits the ground has steps.
- `noise`: noise of your own.

`height_at(x, z)`, `normal_at(x, z)` and `on_ground(place)` work everywhere, also where nothing is drawn. After a change call
`rebuild()`. Give `material` a shader for textures; without one the colors come from `low_color`, `high_color` and `steep_color`.

`quads` is how fine it is, `view_distance` how far it goes. Twice as far costs only a few pieces more, because a piece
twice as far away is twice as wide. Holes and caves are not possible: each place has one height.

## Trees and stones

```gdscript
extends Node3D


func plant(ground: BcTerrain, tree: Mesh, player: Node3D) -> BcScatter:
	var forest := BcScatter.new()
	forest.mesh = tree
	forest.terrain = ground
	forest.follow = [player]
	forest.spacing = 5.0
	forest.cover = 0.5 # Half of the places, in groups of about 40 m.
	forest.clump_size = 40.0
	forest.steepest = 28.0
	forest.only = func(place: Vector3, _up: Vector3) -> bool: return absf(place.x) > 4.0 # A road along x = 0.
	add_child(forest)
	return forest
```

The same `scatter_seed` always gives the same places. `collision_shape` makes the near ones solid. `far_mesh` is a simpler shape
beyond `far_from`. Each cell is one MultiMesh, so Bouldercat Engine draws only what is on screen.

`nearest(place, within)` finds a tree, `take(place, within)` takes it away for good, as when it is cut. What was taken is in
`gone`: keep it in the saved game, and set it again before the first frame.

## Everything else in cells

Put houses, enemies and lamps below a `BcWorld`, at their own places. What is further away than `load_distance` leaves the
game: it isn't drawn, moved or computed. When it comes back it is as it was, because the nodes are kept. An enemy that walked
to another cell belongs to that cell from then on. `put(node)` adds one later. Reach them through a variable or a signal: a
node that is away isn't found by `get_node()` or a group.

- Don't put the player, the ground or the sky in it, nor anything larger than a cell.
- Kept nodes still use memory. For a really large world, make a scene for each cell in a folder and set `folder`. Cell
  (3, -2) is `3_-2.tscn`, with places counted from the corner of the cell. These are loaded from disk and forgotten again, so
  remember what changed at `cell_unloading` and put it back at `cell_loaded`.
- With `far_distance` a scene `3_-2_far.tscn` takes the place of the cell further away: one simple mesh for a whole village.

After a jump to the other side of the world, call `load_now()` of each to have everything there at once.

## Limits

- Far from the origin places become less exact. At 8 km a step is half a millimeter, at 100 km almost a centimeter, and things begin
  to shake. Keep the world within some 10 km of the origin, or build Godot with `precision=double`.
- Paths for `NavigationAgent3D` aren't made for the ground. Let characters walk by `height_at`, or bake a region for each place.
- Speed was not measured on a real graphics card yet.
