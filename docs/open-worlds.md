# Large open worlds

Nodes that make a world without an end, with only what is near in the game. They are in `addons/bouldercat`, so a game
made with `new` has them, and they work in the official Godot too. `./bouldercat new my_world --template world` is a small
game with the first four.

| Node | What it does |
|---|---|
| `BcTerrain` | ground with hills: fine near by, coarse far away, solid near the player |
| `BcScatter` | strews trees, stones or grass by rules |
| `BcWorld` | cuts everything else into cells, and has only the near ones in the game |
| `BcWater` | a sea or a lake with waves, on which things float |
| `BcCrowd` | thousands of figures that walk around walls and each other |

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

## Water

`BcWater` is a sea at its own height, everywhere or only in `area`. Where the ground is higher there is land. A
`RigidBody3D` floats when it has a `BcFloater`:

```gdscript
extends Node3D


func _ready() -> void:
	var sea := BcWater.new()
	sea.wave_height = 1.0
	sea.wave_length = 25.0
	add_child(sea)
	var boat := RigidBody3D.new()
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	boat.add_child(shape)
	var floater := BcFloater.new()
	floater.water = sea
	floater.under = 0.4 # 40 percent under water. Above 1 it sinks.
	boat.add_child(floater)
	add_child(boat)
```

- `depth_of(place)` tells how deep a place is under water, for swimming and drowning. `height_at(x, z)` is the surface, with
  the same waves as the picture. `time` is the moment of the waves: keep it in a saved game.
- Colors, `foam` and `clearness` are parameters of `material`, which uses `water.gdshader`. It shows the bottom through the
  water, foam at the shore, and mirrors the sky. It doesn't mirror trees; turn on `ssr_enabled` in the `Environment` for that.
- There is no view from below, no current, and waves don't get lower near the shore. For a river, let the ground go under a
  flat sea.

## Thousands of figures

`BcCrowd` lets a crowd walk between `goals`, around walls and out of each other's way:

```gdscript
extends Node3D


func _ready() -> void:
	var people := BcCrowd.new()
	people.count = 3000
	people.area = Rect2(-60, -60, 120, 120)
	people.goals = [Vector3(-50, 0, 0), Vector3(50, 0, 20), Vector3(0, 0, -50)]
	people.blocked = func(place: Vector3) -> bool: return absf(place.x) < 5.0 and absf(place.z) < 5.0 # A house.
	add_child(people)
```

The figures aren't nodes. Scripts on all cores decide ten times per second where each one goes, and the graphics card moves
them in between. The same `crowd_seed` gives the same walk each time.

| | |
|---|---|
| `near(place, distance)` | the numbers of the figures there |
| `place_of(number)`, `speed_of(number)` | where a figure is and goes |
| `send(number, goal)` | to another goal |
| `scare(place, distance, seconds)` | everyone runs away |
| `take(number)`, `put_back(number, where)` | out of the crowd and back, to put a real character there that can talk or fight |

- `blocked` is asked for each square of `square` meters in `area`. Make walls about `radius` wider than they are. Outside
  `area` nobody knows of walls. After a change call `find_ways()`, which waits until the ways are found.
- `mesh` is your own figure, with its feet in the origin and looking to `-z`. A mesh has no skeleton here, so `crowd.gdshader`
  swings the legs and arms that UV2 names; look at `figure()` for how. Set `uses_limbs` to false for a mesh without that. A shader
  of your own includes `crowd.gdshaderinc`.
- The figures have no collision. Take the near ones out when they need it.
- Measured on 4 cores of a 2.1 GHz server processor, all threads together: 1.2 ms for each frame with 1,000 figures, 7.5 ms
  with 5,000 and 17 ms with 10,000. Drawing comes on top, and wasn't measured on a graphics card.

## Limits

- Far from the origin places become less exact. At 8 km a step is half a millimeter, at 100 km almost a centimeter, and things begin
  to shake. Keep the world within some 10 km of the origin, or build Godot with `precision=double`.
- Paths for `NavigationAgent3D` aren't made for the ground. Let characters walk by `height_at`, or bake a region for each place.
- Speed was not measured on a real graphics card yet.
