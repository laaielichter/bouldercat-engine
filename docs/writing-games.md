# Writing games as text

Everything in a Godot project is text, so no editor is needed. `./bouldercat check` tells whether it is right.

## The files

- `project.godot`: name, main scene, input actions, window size, autoloads.
- `*.tscn`: a scene, a tree of nodes.
- `*.gd`: a script in GDScript, attached to a node. C# can too: `docs/csharp.md`.
- `*.gdshader`: a shader.

Paths begin with `res://`, the folder of the project. Files the player writes go to `user://`.

## A game that you don't know yet

Reading every file of a game costs a lot of context, and what matters is easy to miss. These two need no engine and answer at once:

```sh
./bouldercat outline my_game              # the whole game in few words
./bouldercat outline my_game player.gd    # everything in one script, with the lines, and who uses it
./bouldercat find my_game hurt            # where it is made, and who uses it
```

`outline` gives the main scene, autoloads and input actions; of each script what it extends, what its first comment says, its signals,
exported variables and functions; and of each scene how many nodes, scripts and other scenes are in it. The shooter template, 2,700 lines, is
6,500 characters. What begins with `_`, tests and add-ons are left out; ask for one file to see them.

`find` takes the name of a function, variable, signal, class, node, group, input action or file. `made` is where it is, and `used` names every
line with the function it is in, also in scenes: a signal that is connected there, or a value that is set. `"sure": false` means that
it could belong to another script, or is a text that only looks the same.

So write a comment with `##` at the top of each script and above what isn't clear by its name. The next one who works on it gets that first.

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

## Changing a scene with a command

```sh
./bouldercat tree my_game                          # the nodes of the main scene, without all their numbers
./bouldercat tree my_game main.tscn --node Player  # everything of one node
./bouldercat scene my_game main.tscn --edit '[{"add": "Sprite2D", "name": "Hat", "parent": "Player", "set": {"position": [0, -20], "texture": "res://hat.png"}}]'
```

`scene` writes the resources, numbers and connections for you. All changes in the list happen or none: when a name, a path or
a value is wrong, or the engine can't load the result, the file stays as it was. The rest of the text isn't touched, so
`git diff` stays small. `--dry-run` only shows what would change, and `--edit -` reads the list from standard input.

| Change | |
|---|---|
| `{"add": "Timer", "name": "Clock", "parent": "Hud"}` | a class, a `class_name` of yours, or a scene such as `res://enemy.tscn`. Without `parent` below the root |
| `{"node": "Player", "set": {"speed": 300}}` | set properties; `null` goes back to the default. Works for nodes inside an instance too |
| `{"move": "Player/Hat", "to": "Enemy", "name": "Cap"}` | move, rename or both. Connections and paths in properties go along, paths in scripts and animations don't |
| `{"copy": "Enemy", "name": "Enemy2", "set": {"position": [300, 0]}}` | with everything below it and the signals it sends. Without `name` it gets the next number, and `to` puts it below another node. It uses the same resources, unless you say `"own": true` or `set` changes one |
| `{"remove": "Player/Hat"}` | with everything below it, its connections, and resources that nothing uses any more |
| `{"connect": "pressed", "from": "Menu/Start", "to": ".", "method": "_on_start"}` | and `disconnect` with the same fields. The function has to be in the script already |

`add`, `copy` and `node` also take `script` and `groups`, and `add`, `copy` and `move` take `before` with the name of the child that has to come
after it. A scene that doesn't exist yet is made; its first `add` is the root.

Values are JSON: `[10, 20]` for a vector, `"#ff8800"` for a color, `"res://hat.png"` for a file, `"../Player"` for a node, and
`{"type": "CircleShape2D", "radius": 10}` for a new resource. `"shape:radius"` changes a resource that is there already.

## Mistakes in a scene

Godot leaves out what it doesn't know in a `.tscn` or `.tres`, often without a word. `check` compares these files with the
classes of the engine and the scripts of the project, and gives the line and often the name that was meant:

| Code | What is wrong |
|---|---|
| `scene_unknown_type` | no such class; a `class_name` of a script can't be a `type` either |
| `scene_unknown_property` | neither the class nor its script has this property |
| `scene_wrong_value` | a text where a number belongs, or a resource of the wrong class |
| `scene_wrong_script` | the script extends a class that this node isn't |
| `scene_file_capitals` | `res://Main.gd` for a file that is called `main.gd`: works on Windows and a Mac, and not in the finished game |
| `scene_parent_missing`, `scene_no_type` | a node in a place that doesn't exist, or without `type` or `instance` |
| `scene_node_missing`, `scene_unknown_signal`, `scene_unknown_method` | a connection that leads nowhere |
| `texture_flickers` | a warning: a picture in a 3D material has no smaller copies for far away. The hint says what to write in its `.import` file |
| `scene_no_shape` | a warning: a `CollisionShape` without a shape, unless a script gives it one |
| `scene_never_touches` | a warning: an area, a body or a ray looks only at layers that nothing in the game is on, or a `RigidBody` should say `body_entered` without `contact_monitor`. The hint names the layers that are in use. Layers that scripts set count too; when those can't be read as numbers, it says nothing |
| `scene_empty_node` | a warning: a sprite without a texture, a mesh node without a mesh, particles without a material, or a sound that starts by itself without a stream. Not when a script, an animation or another scene gives that property to any node |

In scripts it looks at names that are written as plain text. The engine would only find these when that line runs, so here they
are warnings:

| Code | What is wrong |
|---|---|
| `script_node_missing` | `$Path`, `%Name` or `get_node("Path")` leads to no node in any scene that uses the script |
| `script_action_missing` | `Input.is_action_pressed("jmp")` and the like, with an action that is neither in the project nor made by a script |
| `script_file_missing` | `load()` or `change_scene_to_file()` with a file that isn't there |
| `script_unknown_member` | `foe.hrut(3)` or `event.scancode`: nothing in the game or the engine has that name. The compiler says so only when it knows what `foe` is |
| `script_never_called` | a function looks like one that the engine calls by itself, and isn't: `Update()`, `ready()` or `_phisics_process()`. It would never run, without an error |
| `script_warning` | the compiler has a doubt: a variable that is never used, a line that does nothing or is never reached, a variable that hides one of the class, or a whole number that loses its rest |

A game in more than one language gets warnings for texts that were not translated: `docs/complete-games.md`.

When a `script_warning` is meant that way, write `@warning_ignore("integer_division")` above the line: `./bouldercat api warnings`
has all the names. Or turn that kind off in `project.godot`. Folders in `addons/` don't get them.

It says nothing about what it can't be sure of: names that a script gives to a node, the root of a scene when scripts make
instances, properties with a `/` in the name or a number at the end (except `theme_override_`), nodes inside an imported model,
and scripts with their own `_set()` or that don't load.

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
is now. A name of Unity or Unreal, such as `Instantiate` or `BeginPlay`, gives `other_engine` and what to use here. The first time takes some seconds. `preload`, `range`, `@export` and the other things of GDScript itself have no
explanation, only their parameters. It doesn't know the classes of your own project.

## Mistakes that are easy to make

`check` and `run` say what was probably meant when a name in a script doesn't exist, also when it is one of Unity, Unreal, C# or
Python, and how a line goes here that is written as in another language.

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
| `node.material = m`, `m.shader = Shader.new()`, then `m.shader.code = "..."` | set `code` before the node gets the material. Otherwise Godot 4.8 keeps drawing it white, without a message |
| `loop_end = count` for an `AudioStreamWAV` made in a script | Godot also plays the value at `loop_end`, which is beyond the end then, and that ticks. Repaired in Bouldercat Engine; for the official Godot, add the first value once more at the end of `data` |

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

```sh
./bouldercat input my_game                                                     # what there is
./bouldercat input my_game jump --keys Space,W --mouse left --gamepad a        # make it, or replace it
./bouldercat input my_game left --keys A,Left --gamepad dpad_left,left_stick_left
./bouldercat input my_game jump --remove
```

A name that doesn't exist gives the nearest one. Keys go by their place on the keyboard, named as on an American one, so that
W, A, S and D are next to each other everywhere.

Menus go with `ui_left`, `ui_right`, `ui_up`, `ui_down`, `ui_accept` and `ui_cancel`, which are always there. The arrow keys and
a gamepad move the focus, but Godot gives the last two no button of a gamepad, so nothing can be chosen with one. This repairs
it:

```sh
./bouldercat input my_game ui_accept --keys Enter,Space --gamepad a
./bouldercat input my_game ui_cancel --keys Escape --gamepad b
```

By hand: actions are in `project.godot` under `[input]`. The physical key code is that of the key on a US keyboard: 65 is A, 68 is
D, 87 is W, 83 is S, 32 is Space, 4194319 to 4194322 are Left, Up, Right, Down.

```
jump={
"deadzone": 0.2,
"events": [Object(InputEventKey,"physical_keycode":32,"device":-1)]
}
```

Tests, `play` and learning use the names of the actions, not the keys.

## Moving or renaming a file

```sh
./bouldercat move my_game player.gd actors/hero.gd       # moves and renames it
./bouldercat move my_game levels/ worlds/first --dry-run # a whole folder; only shows what would change
./bouldercat move my_game icon.svg pictures/             # into a folder, with the same name
```

It repairs the paths in scenes, scripts, shaders, models (`.gltf`, `.obj`), `project.godot` and other texts, and
takes along what Godot keeps next to a file (`.uid`, `.import`). `data.changed` says where. Three things it can't do, so it
tells about them:

| Code | What it means, and what to do |
|---|---|
| `path_built` | a warning: a script makes a path from parts, such as `"res://levels/%d.tscn"`, that could have led to what moved. Look at that line |
| `path_in_binary` | a warning: a file that isn't text, such as `.scn`, `.res` or `.mesh`, leads to it. Save it as `.tscn` or `.tres` in Godot |
| `path_not_seen` | a warning: a file of Godot is compressed, so `move` can't look into it. `check` tells whether it leads nowhere now |
| `file_not_found`, `file_exists` | nothing was moved, because there is no such file, or the new place is taken |

## Renaming a function, variable or signal

```sh
./bouldercat rename my_game foe.gd hurt take_damage            # the function hurt of foe.gd, everywhere
./bouldercat rename my_game foe.gd life health --dry-run       # only shows what would change
```

It works for functions, variables, signals, constants and enums, and changes the scripts that extend this one, scenes, connections,
animations and names in texts such as `call("hurt")` along. For every `x.hurt()` the compiler of the engine says which class `x` is, so
the function with the same name of another script is left alone. All changes happen or none, and other files are not written.
`data.changed` has the lines, and `data.same_text` the texts that look the same but aren't a name, such as a key in a dictionary. `data.not_read` are scenes that Godot has compressed.

| Code | What it means, and what to do |
|---|---|
| `rename_unsure` | a warning: this line could be the same one, but nobody can know. The type isn't written there, and something else has that name too. It was left as it is, so look at it |
| `rename_failed` | nothing was changed: with the new name there would be new mistakes, or the compiler couldn't read a script that uses the name |
| `name_not_found` | the script, or for `find` the whole game, has nothing with that name. The hint says what it has |
| `name_taken`, `name_of_the_engine` | the new name is in use there already, or the old one belongs to the engine, such as `_ready` or `position` |

## Repairing mistakes with a command

`./bouldercat check my_game --fix` carries out what can only have been meant in one way, and tells every line in `data.fixed`:

```json
{"file": "res://player.gd", "line": 14, "was": "velocity = move_and_slide(velocity, Vector2.UP)", "now": "move_and_slide()"}
```

| What | Such as |
|---|---|
| a name with a typing error, or written in another way | `moveAndSlide()`, `get_nodee()`, `res://Player.gd` for `res://player.gd`, a property, signal or parent in a scene |
| a file that was moved | the only one with that name |
| Godot 3 | `export var`, `onready`, `yield`, `connect("hit", self, "_on_hit")`, `KinematicBody2D`, `rect_size`, `move_and_slide(velocity)` |
| Python, C# and JavaScript | `def`, `f"{score}"`, `None`, `else if`, `===`, `score++`, `a ? b : c`, `new Enemy()`, `// comment`, `float x = 1.0f;` |
| what the compiler asks for | a colon, tabs instead of spaces, `await`, `str(score)` in a text, the arguments of `_process()`, `=` where `:=` can't know the kind |

It checks after each repair. A line that is still wrong gets back what it was, and its mistake stays in `problems`. So read `data.fixed`,
repair the rest yourself, and then `test`: a script that loads can still do something else than you want.

## One style for all scripts

`./bouldercat format my_game` gives every script the style of the Godot guide: `a + b`, `x: int = 3`, two empty lines around a function, tabs,
`"text"`, `and` instead of `&&`. Only what makes no difference changes, and each script is compared with itself before it is written.
`--dry-run` tells what would change. For some files or folders: `./bouldercat format my_game player.gd enemies`. A script that can't be read
stays as it is, with the warning `format_skipped`.

## Files that nothing uses

`./bouldercat check my_game --unused` also looks for what was left behind: old tries, pictures that were replaced, scripts of a scene
that is gone. It begins at `project.godot`, follows every path, `uid://` and `class_name` from there, and removes nothing:

| In `data` | What it is |
|---|---|
| `unused` | nothing that is in use leads to it. `only_used_by` names the files that do, which are unused themselves |
| `maybe_unused` | no file names it, but a script could: it makes a path from parts, or goes through a folder. `because` says where |
| `only_in_tests` | only a `test_*.gd` leads to it, and it is not in a folder `tests` |

Files in `addons/` are never listed. A file that is opened by hand, such as a scene for trying something out, is listed: nothing leads to it.

## Keep it quick

- Many copies of the same thing: one `MultiMeshInstance3D`, not thousands of nodes.
- Many polygons or lines in `_draw()`: one `RenderingServer.canvas_item_add_triangle_array()` or `draw_multiline()` for all of
  them. In the `platformer` template that made 136 draw calls of 1,211, with the same picture. Rectangles go together by themselves.
- No `find_child()` or `get_nodes_in_group()` in `_process`. Look it up once and keep it.
- Heavy work doesn't belong in one frame. Spread it out, or use `WorkerThreadPool`. End what still runs there in
  `_exit_tree()`. Otherwise the official Godot can crash when the game is closed; Bouldercat Engine waits up to 3 seconds.
- Few lamps with shadows. Give every lamp a range.
- `visibility_range_end` on whatever is too small to see far away.
