# Large open worlds

Nodes that make a world without an end, with only what is near in the game. They are in `addons/bouldercat`, so a game
made with `new` has them, and they work in the official Godot too. `./bouldercat new my_world --template world` is a small
game with ground, trees, water, weather and lights in cells.

| Node | What it does |
|---|---|
| `BcTerrain` | ground with hills: fine near by, coarse far away, solid near the player |
| `BcCaves` | a part with caves and overhangs, in which can be dug |
| `BcRoad` | a road or a river bed along a line, over the hills |
| `BcScatter` | strews trees, stones or grass by rules |
| `BcPaths` | lets enemies and others find their way over all of it |
| `BcWorld` | cuts everything else into cells, and has only the near ones in the game |
| `BcWorld2D` | the same for a 2D game, with tiles by a rule and digging |
| `BcWater` | a sea or a lake with waves, on which things float |
| `BcFlow` | water that flows down hills, fills hollows and breaks through dams |
| `BcCrowd` | thousands of figures that walk around walls and each other |
| `BcSky` | sun, moon, clouds, fog, rain, snow and lightning, and the time of day |
| `BcSky2D` | the same for a 2D game |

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

- `shape`: a function `func(x: float, z: float) -> float` that gives the height. Use it for islands and flat places to
  build on. It runs on several threads at once, so it may only read.
- `height_map`: a picture, black is low and white is high, `map_size` meters wide around the origin. Use EXR or 16 bits; with
  8 bits the ground has steps.
- `noise`: noise of your own.

`height_at(x, z)`, `normal_at(x, z)` and `on_ground(place)` work everywhere, also where nothing is drawn. After a change call
`rebuild()`. Without a `material` the colors come from `low_color`, `high_color` and `steep_color`.

`quads` is how fine it is, `view_distance` how far it goes. Twice as far costs only a few pieces more, because a piece
twice as far away is twice as wide. Each place has one height; for holes and caves see below.

## Textures on the ground

One command makes a material with grass on flat ground, rock where it is steep, snow high up, and dirt in patches:

```sh
./bouldercat texture my_world textures/land --ground grass,rock,snow,dirt
./bouldercat scene my_world main.tscn --edit '[{"node": "Ground", "set": {"material": "res://textures/land.tres"}}]'
```

![Grass in a valley between cliffs, with patches of dirt, and snow on the mountain behind it](../site/img/ground.webp)

Any of the kinds in `docs/materials.md` will do, in that order: flat, steep, high, patches. For a desert take
`sand,rock,sand,gravel`; leave out what you don't need, from the end. Change where they are in `land.tres`, or in a script with
`material.set_shader_parameter("high_from", 40.0)`:

| `shader_parameter/` | What it does |
|---|---|
| `steep_from` | degrees from which it is steep (32). 90: never |
| `high_from`, `high_over` | meters from which the third begins (25), and over how many it comes in (12) |
| `patches`, `patch_width` | how much of the flat ground has the fourth, 0 to 1 (0.35), and how wide the patches are in meters (14) |
| `wet` | `BcSky` sets it in rain, when the material is in its `outside` |

- Give `BcCaves` the same `material`, and there is no edge between the two.
- What stands out goes over the edge first, so stones come through the grass. The pictures are turned and mixed from place to place, so
  that no pattern shows from a hill.
- It works with every renderer. It takes 3 of the 16 pictures that a material can have, whatever the number of kinds, but for each
  pixel it looks 9 to 30 times at them. Where that is too much, `low_color` and the others cost nothing. How much it costs on a real
  graphics card hasn't been measured.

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
- `changes` holds all that was dug and filled.
- `square` is how fine it is. Half as large is eight times the work. The whole area is in memory, and isn't coarser far away, so
  use it for places and not for the whole world.
- Rays and bodies meet the surface from the air. From inside the rock they go through.
- Measured on 4 cores of a 2.1 GHz server processor: 1.1 seconds to make an area of 96 x 50 x 96 m at the start. A hole with a
  radius of 2 m takes 0.5 ms at once, and about 6 ms on other threads before it is seen.

## Roads

`BcRoad` goes through a list of places. The ground becomes flat along it, trees of `BcScatter` stay away, and it has asphalt with lines.

```gdscript
extends Node3D


func pave(ground: BcTerrain) -> BcRoad:
	var road := BcRoad.new()
	road.terrain = ground
	road.width = 7.0
	road.through([Vector2(-200, 40), Vector2(-60, -30), Vector2(50, 60), Vector2(180, 0)]) # x and z
	add_child(road)
	return road
```

`through(places, true)` closes it, as for a race track. You can also draw its curve in the editor.

- It cuts through hills and stands on banks, so that it never goes up more than `steepest` degrees. `smoothing` takes the bumps
  out, `banking` lets it lean in bends, and `lowest` keeps it above the sea.
- Where roads cross, the one that was added first stays as it is, and the other comes to its height. Hairpins on a hill work too. A
  road can't cross itself: make it two.
- With `depth` it is the bed of a river, that many meters deep. Put water in it with `BcWater` or `BcFlow`.
- `lines` and `color` change its look, `material` replaces it.

What a game needs to know of it, in meters:

- `at(along, side)` is a place on the road, looking along it. `find(place)` is the other way around: how far along and how far to
  the right a place is. `length()` is the whole.
- `bend_at(along)` is how sharp a bend is: 1 / radius, above 0 to the right. `covers(x, z)` says whether a place is on the road.
- `strip(from, to, left, right)` makes a mesh along it, for a kerb, a rail or a start line.

The [racing template](racing-games.md) uses all of it.

![A red and a blue car slide through a hairpin on an island with a mountain](../site/img/racing-still.webp)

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
	forest.only = func(place: Vector3, _up: Vector3) -> bool: return place.length() > 20.0 # An open spot around the origin.
	add_child(forest)
	return forest
```

The same `scatter_seed` always gives the same places. `collision_shape` makes the near ones solid. `far_mesh` is a simpler shape
beyond `far_from`. Each cell is one MultiMesh, so Bouldercat Engine draws only what is on screen.

`nearest(place, within)` finds a tree, `take(place, within)` takes it away for good, as when it is cut. What was taken is in
`gone`.

## Finding the way

With one `BcPaths` in the scene every `NavigationAgent3D` finds its way: over hills, around cliffs, trees and houses, over bridges
and through caves. Nothing has to be baked. It finds `BcTerrain`, `BcCaves`, `BcScatter` and every `StaticBody3D`, `CSGShape3D`
and `GridMap` with collision by itself.

```gdscript
extends Node3D

@onready var player: Node3D = $Player


func _ready() -> void:
	var paths := BcPaths.new()
	paths.follow = [player]
	add_child(paths)
```

And an enemy, with a `NavigationAgent3D` below it:

```gdscript
extends CharacterBody3D

@export var target: Node3D
@onready var agent: NavigationAgent3D = $NavigationAgent3D


func _physics_process(delta: float) -> void:
	agent.target_position = target.global_position
	var way := Vector3.ZERO
	if not agent.is_navigation_finished():
		way = (agent.get_next_path_position() - global_position) * Vector3(1, 0, 1)
	velocity = way.normalized() * 4.0 + Vector3.UP * (velocity.y - 9.8 * delta)
	move_and_slide()
```

- There are ways within `distance` meters of everything in `follow`, 64 at first. Whoever goes further walks to the edge of them, and on
  when `follow` has come along. An enemy that travels far from the player belongs in `follow` itself.
- `radius`, `height`, `step` and `steepest` are those of the largest one that walks here. For a giant take a second one with
  `own_map = true`, and call `agent.set_navigation_map(paths.map())`.
- Nobody walks over ground below `lowest`. Set it to the height of the sea.
- What is built, broken, moved, dug or cut is noticed by itself, within a second or so. `ways_changed` tells it. Things that move by
  themselves, `RigidBody3D` and `AnimatableBody3D`, are not in the way.
- `way(from, to)` gives the places of a way, `can_reach(from, to)` tells whether there is one, and `is_made(place)` whether it is known
  there yet: in a real game that takes a moment after the start. `BcSearch.reachable()` uses it too: `docs/gameplay.md`.
- To see it, turn on Debug, Visible Navigation in the editor.
- Measured on 4 cores of a 2.1 GHz server processor, with trees and 600 small houses: 10 ms on another thread for each piece of 32 x 32
  m, and on the main thread 0.3 ms per frame while walking at 15 m/s, 4 ms at most. The navigation server of Godot takes 1 ms more.

## Everything else in cells

Put houses, enemies and lamps below a `BcWorld`, at their own places. What is further away than `load_distance` leaves the
game: it isn't drawn, moved or computed. When it comes back it is as it was, because the nodes are kept. An enemy that walked
to another cell belongs to that cell from then on. `put(node)` adds one later. Reach them through a variable or a signal: a
node that is away isn't found by `get_node()` or a group.

- Don't put the player, the ground or the sky in it, nor anything larger than a cell.
- Kept nodes still use memory. For a really large world, make a scene for each cell in a folder and set `folder`. Cell
  (3, -2) is `3_-2.tscn`, with places counted from the corner of the cell. These are loaded from disk and forgotten again. What was
  taken away in one stays away, and nodes with `save_state()` get their state back. `remember = false` turns that off.
- With `far_distance` a scene `3_-2_far.tscn` takes the place of the cell further away: one simple mesh for a whole village.

To save a game with all of this in it, use `BcSave`: `docs/gameplay.md`.

After a jump to the other side of the world, call `load_now()` of each to have everything there at once.

A race that always stays on one road can have everything along it from the start, so nothing has to come while driving: put a
`Marker3D` every 60 m along the road in `follow` instead of the car, as `track.gd` in the racing template does.

## A 2D world without an end

`BcWorld2D` makes the tiles around the screen by a rule of yours, on other threads, and forgets them when they are far away. What can
be seen is always waited for, so there is never a hole. It works from the side and from above.

```sh
./bouldercat texture my_game tiles/moss --make moss --pixels 64     # the same for dirt and rock
```

```gdscript
extends Node2D

var hills := FastNoiseLite.new()
var caves := FastNoiseLite.new()


func _ready() -> void:
	var world := BcWorld2D.new()
	hills.seed = world.world_seed
	caves.seed = world.world_seed + 1
	caves.frequency = 0.04
	world.tile_set = BcWorld2D.tiles_from([load("res://tiles/moss.png"), load("res://tiles/dirt.png"), load("res://tiles/rock.png")], 16)
	world.rule = tile
	add_child(world)


func tile(place: Vector2i) -> int: # y goes down. The numbers are those of the pictures, and -1 is nothing.
	var depth := place.y - roundi(hills.get_noise_1d(place.x) * 40.0)
	if depth < 0 or depth > 2 and absf(caves.get_noise_2d(place.x, place.y)) < 0.1:
		return -1
	return 0 if depth == 0 else 1 if depth < 7 else 2
```

![Hills of moss, dirt and rock with dark caves, made by this rule and a second world behind it](../site/img/endless-2d.webp)

- `tiles_from()` makes every picture solid, and gives tiles next to nothing a dark line and round corners. `open` names the pictures that
  nothing stops at, `one_way` those to jump through from below. A picture of 64 points goes on over 4 x 4 tiles of 16.
- For a `TileSet` of your own the rule gives a `Vector2i`, a tile of its first source. Tiles are square; hexagons don't work.
- The rule runs on several threads at once, so it may only read. After a change of it call `rebuild()`.
- `set_tile(place, -1)` digs and `set_tile(place, 1)` builds. `tile_place(global_position)` is the tile where something is,
  `tile_at()` and `is_solid()` work everywhere, also far from the screen.
- `fill` puts coins and enemies in a cell when it comes: `func(cell: Vector2i, things: Node2D, random: RandomNumberGenerator)`. `random` gives
  the same for the same cell. A `folder` with scenes `3_-2.tscn` works as with `BcWorld`, and so do `put()` and children of the node.
- What was dug, built and taken away stays so, and `BcSave` saves it: `docs/gameplay.md`. Enemies that have to remember more need `save_state()`.
- Things far from the screen need ground too: put them in `follow`.
- A wall behind the caves is a second one before it in the tree, with a darker `modulate`. In a `Parallax2D` it is an endless background.
- Measured on a 2.1 GHz server processor, at 600 points per second: 0.8 ms on another thread for each cell of 16 x 16 tiles, and on the main
  thread mostly nothing and at most 2.6 ms in a frame that puts one in. `cell_tiles` = 32 makes that 6 ms.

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
  the same waves as the picture. `time` is the moment of the waves.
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
- `get_depths()` gives all water, and `put_depths()` sets it.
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

### Sky, light and weather in 2D

`BcSky2D` takes the place of a background and a `CanvasModulate`. It has the kinds of weather, `hour`, `day_minutes`, `change_weather()`,
`now()`, `wet`, `white` and `lightning` of `BcSky`.

```gdscript
extends Node2D


func _ready() -> void:
	var sky := BcSky2D.new()
	sky.hour = 18.0
	sky.day_minutes = 20.0
	sky.point = 2.0 # The size of the points of the game.
	add_child(sky)
	sky.change_weather("storm", 30.0)
	if not sky.is_dry(Vector2(200, 100)):
		print("The fire goes out.")
```

![The same hill with a house at sunset, in a storm, in snow and at night with a lamp](../site/img/weather-2d.webp)

- Rain and snow fall behind and in front of the game, stop at the ground and stay out from under roofs: everything solid in `mask`, but not
  what moves by itself. The wind blows them in from the side. Snow stays on what lies flat.
- Above the screen it looks for roofs up to `look_up` points away. For caves deep below a `BcWorld2D` give it the height of the ground:
  `sky.surface = func(x: float) -> float: return top_of(x)`.
- For a game seen from above set `from_above`. There is no sky then, drops make rings on the ground, and houses go in `dry`, as `Rect2`.
- What is in the same canvas gets darker at night. Lamps are `PointLight2D`. Texts in a `CanvasLayer` stay as they are. `tint = false`
  turns that off, and `draw_sky = false` leaves the background to you.
- `wind_direction` is 0 to the right and 180 to the left.
- Measured on a 2.1 GHz server processor with a camera that moves: 0.2 ms per frame in rain. In clear weather nothing falls and nothing is
  drawn for it. What it costs a graphics card hasn't been measured. It was looked at in Chromium too.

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
- Speed was not measured on a real graphics card yet.
