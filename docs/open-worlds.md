# Large open worlds

Nodes that make a world without an end, with only what is near in the game. They are in `addons/bouldercat`, so a game
made with `new` has them, and they work in the official Godot too. `./bouldercat new my_world --template world` is a small
game with ground, trees, water, weather and lights in cells.

| Node | What it does |
|---|---|
| `BcTerrain` | ground with hills: fine near by, coarse far away, solid near the player |
| `BcCaves` | a part with caves and overhangs, in which can be dug |
| `BcScatter` | strews trees, stones or grass by rules |
| `BcWorld` | cuts everything else into cells, and has only the near ones in the game |
| `BcWater` | a sea or a lake with waves, on which things float |
| `BcFlow` | water that flows down hills, fills hollows and breaks through dams |
| `BcCrowd` | thousands of figures that walk around walls and each other |
| `BcSky` | sun, moon, clouds, fog, rain, snow and lightning, and the time of day |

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
twice as far away is twice as wide. Each place has one height; for holes and caves see below.

## Caves and digging

`BcCaves` takes over a part of the ground, and gives it any shape. The terrain leaves a gap there, and trees stay away from
the mouths of caves.

```gdscript
extends Node3D


func hollow(ground: BcTerrain, player: Node3D) -> BcCaves:
	var caves := BcCaves.new()
	caves.terrain = ground
	caves.area = AABB(Vector3(-48, -30, -48), Vector3(96, 80, 96)) # Above the highest hill in it.
	caves.follow = [player]
	add_child(caves)
	caves.dig(ground.on_ground(Vector3(6, 0, 4)), 4.0)
	return caves
```

- `cave_width` and `cave_spacing` say how wide the tunnels are, and how far apart. With `cave_width` 0 there is nothing but what
  you dig.
- `shape` is a form of your own, in place of the tunnels: `func(place: Vector3) -> float`, above 0 in the ground and below 0 in
  the air, about as many meters as it is to the surface. It runs on several threads at once, so it may only read.
- `dig(place, radius)` and `fill(place, radius)` change it in the game, also what is solid. `is_solid(place)` asks. The sides
  and the bottom always stay solid.
- `changes` holds all that was dug and filled. Keep it in the saved game, and set it again before the first frame.
- `square` is how fine it is. Half as large is eight times the work. The whole area is in memory, and isn't coarser far away, so
  use it for places and not for the whole world.
- Rays and bodies meet the surface from the air. From inside the rock they go through.
- Measured on 4 cores of a 2.1 GHz server processor: 1.1 seconds to make an area of 96 x 50 x 96 m at the start. A hole with a
  radius of 2 m takes 0.5 ms at once, and about 6 ms on other threads before it is seen.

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
- There is no view from below, no current, and waves don't get lower near the shore. For a river, use
  `BcFlow`.

### Water that flows

`BcFlow` lets water run over the ground of a part of the world. The amount is kept: what is poured somewhere has to go
somewhere.

```gdscript
extends Node3D


func brook(ground: BcTerrain) -> BcFlow:
	var water := BcFlow.new()
	water.terrain = ground
	water.area = Rect2(-32, -32, 64, 64)
	water.springs = [Vector4(20, 0, 10, 2.0)] # At x = 20, z = 10: 2 cubic meters each second.
	add_child(water)
	water.pour(Vector3(0, 0, 0), 50.0) # And 50 at once.
	return water
```

- `height_at`, `depth_of` and `flow_at` tell how high, how deep and how fast it is somewhere. A `BcFloater` with this as its
  `water` drifts along.
- When something is dug in `BcCaves` the water runs into it by itself. For a dam or a gate, give the shape of the ground as a
  function in `ground`, and call `ground_changed(place, radius)` when it gives something else.
- `rain` and `drying` add and take away everywhere. `open_sides` lets water leave at the edge of the area.
- For a saved game keep `get_depths()`, and give it to `put_depths()`.
- It is one layer that lies on the highest ground: no splashes, no falling drops, and no water in a tunnel under a roof.
- `square` is the width of a column of water. Measured on a 2.1 GHz server processor, all threads together: 4 ms for each frame
  with 64 x 64 columns and 23 ms with 128 x 128, all of them wet. Parts where nothing changes cost next to nothing.

## Sky, light and weather

One `BcSky` takes the place of a `WorldEnvironment` and a `DirectionalLight3D`. It works out the colors of the sky, the light and
the fog together, so they always fit.

```gdscript
extends Node3D

@onready var ground: BcTerrain = $Ground


func _ready() -> void:
	var sky := BcSky.new()
	sky.hour = 17.5
	sky.day_minutes = 20.0 # A whole day takes 20 minutes. 0: time stands still.
	sky.weather = "fair"
	sky.outside = [ground.material] # Gets wet in rain and white in snow.
	add_child(sky)
	sky.lightning.connect(func(meters: float) -> void: print("Thunder in %.1f seconds" % (meters / 340.0)))
	sky.change_weather("storm", 30.0) # Gradually, in 30 seconds.
```

- The weather is one of `clear`, `fair`, `cloudy`, `fog`, `rain`, `storm` and `snow`. `now("rain")` tells how much of it there
  is, from 0 to 1: `clouds`, `heavy`, `fog`, `rain`, `snow`, and `wind` in m/s. `wind()` is the wind as a vector.
- `outside` takes materials of any kind. Snow is a second layer over them, first on what lies flat. `wet` and `white` say how
  far it is, for slippery roads or footprints. For puddles that flow, give `now("rain") * 0.00001` to `rain` of a `BcFlow`.
- Rain and snow fall around the camera, and not below a roof or a tree. `dry_under_roofs = false` saves that work.
- `latitude` and `season` decide how high the sun comes and how long the day is. The sun rises at `+x`, north is `-z`.
- `night_light` is how bright a night is. The exposure follows the light there is, as eyes do.
- `environment`, `sun` and `moon` can be reached after it was added, for example to turn off `environment.ssao_enabled` on a slow
  computer. `BcSky` keeps setting the fog, the exposure and the lights itself.
- `sun_rays` gives rays of light between trees, only in Forward+, and costs time on the graphics card.
- It plays no sounds. For a saved game keep `save_state()`, and give it to `load_state()`.
- To see a whole day in one picture: set `day_minutes = 0.1`, then `./bouldercat shot my_world --at 1,2,3,4,5,6 --strip`.
- Clouds are a flat layer: a camera can't fly through them, and they throw no shadow on the ground.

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
- `dress()` lets them wear a model with a skeleton; see below.
- `mesh` is your own figure, with its feet in the origin and looking to `-z`. A mesh has no skeleton here, so `crowd.gdshader`
  swings the legs and arms that UV2 names; look at `figure()` for how. Set `uses_limbs` to false for a mesh without that. A shader
  of your own includes `crowd.gdshaderinc`.
- The figures have no collision. Take the near ones out when they need it.
- Measured on 4 cores of a 2.1 GHz server processor, all threads together: 1.2 ms for each frame with 1,000 figures, 7.5 ms
  with 5,000 and 17 ms with 10,000. Drawing comes on top, and wasn't measured on a graphics card.

### Figures with a skeleton

```gdscript
extends Node3D


func dressed(person: PackedScene) -> BcCrowd:
	var people := BcCrowd.new()
	people.dress(person, {"Idle": 0.0, "Walk": 1.4, "Run": 3.6})
	people.goals = [Vector3(-40, 0, 0), Vector3(40, 0, 0)]
	add_child(people)
	return people
```

`person` is a scene with a skeleton and an `AnimationPlayer`, such as an imported glTF file. Give one to four clips that loop,
each with the speed in m/s that fits its feet. In between two speeds the figure mixes both clips. A wrong name gives an error
that lists the names there are.

- At the start all movements are written into a picture, and all meshes and hats of the model become one mesh. The graphics card
  does the rest, so the scripts take as long as for figures without a skeleton.
- Further away than `far_from` meters a figure uses `far_mesh`, with fewer triangles. It is made by itself when that is possible.
- `colors` tints the whole figure, a little by default.
- What is lost: transparency, normal maps, shine, blend shapes, and every bone after the fourth that a vertex follows.
- Figures don't blend from one clip to another over time, only by speed, and all of them have the same clips.

## Limits

- Far from the origin places become less exact. At 8 km a step is half a millimeter, at 100 km almost a centimeter, and things begin
  to shake. Keep the world within some 10 km of the origin, or build Godot with `precision=double`.
- Paths for `NavigationAgent3D` aren't made for the ground. Let characters walk by `height_at`, or bake a region for each place.
- Speed was not measured on a real graphics card yet.
