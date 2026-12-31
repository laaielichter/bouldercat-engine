# A game for every computer

One player has a laptop without a graphics card of its own, another a fast card with a slow processor. A list of cards is
always out of date, so a game measures instead.

## Let the game adapt itself

`addons/bouldercat/adapt.gd` does this for 3D games, in the official Godot too. A game made with `new --template 3d` has it.
For another game: copy the folder `addons/bouldercat`, and add this to `project.godot`:

```
[autoload]

Adapt="*res://addons/bouldercat/adapt.gd"
```

Twice per second it compares the time of the graphics card and of the processor with the time there is for a frame. That is
the refresh rate of the screen, up to 120 per second.

- **Graphics card too slow**: less resolution, simpler distant meshes and smaller shadow maps, in steps. The interface stays sharp.
- **Time left**: back up, to what the game itself asks for. A step that turned out too heavy isn't tried again for a while.
- **Processor too slow**: a worse image would not help, so the graphics card gets that time too. The game hears that it
  should do less, see below.

What fits is remembered in `user://`, for each graphics card and window size, so the next start begins right.

It changes nothing that needs new shaders, because that makes a game stutter. It does nothing for 2D, where resolution is
rarely the problem. And it does nothing in `test`, `shot`, `play` and `train`, so those give the same result everywhere.

## Settings

Set these in `_ready()` of the main scene.

| | |
|---|---|
| `Adapt.target_fps` | frames per second to aim for; 0 is the refresh rate of the screen |
| `Adapt.highest_fps` | the most it aims for by itself, 120 |
| `Adapt.lowest_scale` | never less resolution than this part, 0.5 |
| `Adapt.best_scale` | above 1.0 a strong card draws more pixels than the screen has, at most 2.0 |
| `Adapt.describe()` | what it measured and chose |

The environment variable `BOULDERCAT_ADAPT=0` turns it off.

## Less work for a slow processor

Only the game knows what it can leave out. `detail` is 1.0, 0.75, 0.5 or 0.25:

```gdscript
extends Node3D

@export var most_visitors := 200
var visitors := 200


func _ready() -> void:
	var adapt := get_node_or_null("/root/Adapt")
	if adapt:
		adapt.detail_changed.connect(func(detail: float) -> void: visitors = roundi(most_visitors * detail))
```

## Use all cores of the processor

The engine spreads drawing over the cores by itself. Scripts run on one, until you divide the work:

```gdscript
extends Node

var heights := PackedFloat32Array()


func compute_heights(count: int) -> void:
	heights.resize(count)
	var parts := OS.get_processor_count()
	var results: Array[PackedFloat32Array] = []
	results.resize(parts)
	var work := func(part: int) -> void:
		var own := PackedFloat32Array()
		@warning_ignore("integer_division") # Whole numbers are what is wanted here.
		for i in range(count * part / parts, count * (part + 1) / parts):
			own.append(sin(i * 0.01) * 3.0)
		results[part] = own # Each part writes only in its own place.
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(work, parts))
	heights.clear()
	for own in results:
		heights.append_array(own)
```

Nodes in the tree may only be changed on the main thread.

## What holds my game back?

`./bouldercat bench my_game` gives `limited_by`: `gpu` or `cpu`, with the median time of both. `bench --adapt` measures
with adapting on, and adds what was chosen. `limited_by` is empty when the processor imitates a graphics card,
and when both are done long before the next frame: then something else holds the game back, such as a limit in the driver.
