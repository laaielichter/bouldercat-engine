# Writing games as text

Everything in a Godot project is text, so no editor is needed. `./bouldercat check` tells whether it is right.

## The files

- `project.godot`: name, main scene, input actions, window size, autoloads.
- `*.tscn`: a scene, a tree of nodes.
- `*.gd`: a script in GDScript, attached to a node.
- `*.gdshader`: a shader.

Paths begin with `res://`, the folder of the project. Files the player writes go to `user://`.

## A complete project.godot

```
config_version=5

[application]

config/name="My game"
run/main_scene="res://main.tscn"

[display]

window/size/viewport_width=640
window/size/viewport_height=360
window/stretch/mode="canvas_items"

[rendering]

renderer/rendering_method="gl_compatibility"
```

- The two sizes are what the game counts in. With `canvas_items` a larger window shows the same, only larger. Without that
  line a larger window shows more of the world.
- `gl_compatibility` runs on nearly everything and is enough for 2D. For good 3D leave that line out: then it is
  `forward_plus`, which needs Vulkan or Direct3D 12.
- Put `.godot/` and `.bouldercat/` in `.gitignore`. `new` does that for you.

## The start screen

A game made with `new` starts with the logo of Bouldercat. To show your own, change the line `boot_splash/image` under
`[application]` to a PNG of yours. A game without that line shows the logo of the engine it runs on, so that of Godot when
the engine came from `setup`. For an older game, copy `addons/bouldercat/splash.png` to the same place in it and add:

```
boot_splash/image="res://addons/bouldercat/splash.png"
```

`shot` begins after the start screen, so it isn't in its pictures.

## A scene

```
[gd_scene format=3]

[ext_resource type="Script" path="res://player.gd" id="1"]

[sub_resource type="CircleShape2D" id="shape"]
radius = 12.0

[node name="Player" type="CharacterBody2D"]
position = Vector2(100, 50)
script = ExtResource("1")

[node name="Shape" type="CollisionShape2D" parent="."]
shape = SubResource("shape")
```

The root has no `parent`. Its children have `parent="."`, grandchildren `parent="Child"` or `parent="Child/Grandchild"`.
External resources come first, then sub-resources, then nodes. A resource must stand above whatever uses it.

## Mistakes in a scene

Godot leaves out what it doesn't know in a `.tscn` or `.tres`, often without a word. `check` compares these files with the
classes of the engine and the scripts of the project, and gives the line and often the name that was meant:

| Code | What is wrong |
|---|---|
| `scene_unknown_type` | no such class; a `class_name` of a script can't be a `type` either |
| `scene_unknown_property` | neither the class nor its script has this property |
| `scene_wrong_value` | a text where a number belongs, or a resource of the wrong class |
| `scene_wrong_script` | the script extends a class that this node isn't |
| `scene_parent_missing`, `scene_no_type` | a node in a place that doesn't exist, or without `type` or `instance` |
| `scene_node_missing`, `scene_unknown_signal`, `scene_unknown_method` | a connection that leads nowhere |
| `scene_no_shape` | a warning: a `CollisionShape` without a shape, unless a script gives it one |

It says nothing about what it can't be sure of: properties with a `/` in the name or a number at the end (except `theme_override_`), nodes inside an
imported model, and scripts with their own `_set()` or that don't load.

## A script

```gdscript
extends CharacterBody2D

signal hit(damage: int)

@export var speed := 200.0
var health := 3


func _physics_process(_delta: float) -> void:
	velocity.x = Input.get_axis("ui_left", "ui_right") * speed
	move_and_slide()


func take(damage: int) -> void:
	health -= damage
	hit.emit(damage)
	if health <= 0:
		queue_free()
```

Use tabs. Write types: `check` then finds more errors, and the script is faster.

## Looking up a class or function

Don't guess a name. `api` asks the engine you use, without the internet:

```sh
./bouldercat api Timer                      # what a class has, with types and defaults
./bouldercat api Node.add_child             # one thing, also when it is inherited
./bouldercat api move_and_slide             # every class that has it
./bouldercat api play sound                 # search by words
```

A name that doesn't exist gives `nothing_found`, with the nearest one that does. A name of Godot 3 gives `old_name` and what it
is now. The first time takes some seconds. `preload`, `range`, `@export` and the other things of GDScript itself have no
explanation, only their parameters. It doesn't know the classes of your own project.

## Mistakes that are easy to make

| Wrong (often Godot 3) | Right |
|---|---|
| `KinematicBody2D`, `Spatial`, `Sprite` | `CharacterBody2D`, `Node3D`, `Sprite2D` |
| `move_and_slide(velocity)` | set `velocity`, then `move_and_slide()` |
| `export var`, `onready var` | `@export var`, `@onready var` |
| `yield(timer, "timeout")` | `await timer.timeout` |
| `connect("hit", self, "_on_hit")` | `hit.connect(_on_hit)` |
| `scene.instance()` | `scene.instantiate()` |
| `rand_range(a, b)` | `randf_range(a, b)` or `randi_range(a, b)` |
| `rotation_degrees` for math | `rotation`, in radians |
| `var x = null` and then `x := node.y` | give the variable a type |

- `get_node()` in a variable without `@onready` runs before the children exist.
- In 2D the y axis points down. In 3D up is `+y` and forward is `-z`.
- A `CollisionShape` without a `shape`, or a body without a collision shape, never touches anything.
- A `Control` that covers the screen catches the mouse. Set `mouse_filter = 2` on backgrounds.
- 3D needs a current camera, a light, and something in front of the camera. `shot` warns about a picture of one color.
- In a sky shader `COLOR` is linear in Forward+ and Mobile, but sRGB in Compatibility. Convert it there, or the sky is too dark:
  `#if CURRENT_RENDERER == RENDERER_COMPATIBILITY`, as in `addons/bouldercat/sky.gdshader`.
- `queue_free()` works at the end of the frame. The node still exists until then.
- Add a `class_name` and use it elsewhere: the next command refreshes the list of class names. New pictures and sounds are imported by it too.

## An input action

Actions are in `project.godot` under `[input]`. The physical key code is that of the key on a US keyboard: 65 is A, 68 is
D, 87 is W, 83 is S, 32 is Space, 4194319 to 4194322 are Left, Up, Right, Down.

```
jump={
"deadzone": 0.2,
"events": [Object(InputEventKey,"physical_keycode":32,"device":-1)]
}
```

Tests, `play` and learning use the names of the actions, not the keys.

## Keep it quick

- Many copies of the same thing: one `MultiMeshInstance3D`, not thousands of nodes.
- No `find_child()` or `get_nodes_in_group()` in `_process`. Look it up once and keep it.
- Heavy work doesn't belong in one frame. Spread it out, or use `WorkerThreadPool`. End what still runs there in
  `_exit_tree()`. Otherwise the official Godot can crash when the game is closed; Bouldercat Engine waits up to 3 seconds.
- Few lamps with shadows. Give every lamp a range.
- `visibility_range_end` on whatever is too small to see far away.
