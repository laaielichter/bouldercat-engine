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
