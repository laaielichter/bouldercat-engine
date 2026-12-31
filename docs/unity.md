# Coming from Unity

You know what it is called in Unity; this is what to use here. Everything works in the official Godot too, unless it says
Bouldercat Engine. A name of Unity can also be asked: `./bouldercat api Rigidbody` answers with `RigidBody3D`, and `check` says
it when such a name is in a script.

**There**: does the same job. **Partly**: does it less well, or a part of it. **Missing**: not here. The judgement comes from
documentation and our own tests, not from a side by side comparison of pictures or speed. Unity is a trademark of Unity
Technologies, and there is no connection with them. Nothing of theirs is in this repository.

## Another way of thinking

- A `GameObject` with components is here a small tree of nodes. The node on top is what the thing is (`CharacterBody3D`), and what
  was a component is a child node (`CollisionShape3D`, `AudioStreamPlayer3D`). A node has one script at most.
- A prefab and a scene are the same here: a `.tscn` file. A level, an enemy and a bullet are all scenes, and scenes can be in
  scenes.
- The script is on the node itself. There is no `transform.position` or `gameObject`, but `position` and `queue_free()`.
- `Assets/` doesn't exist. Every file has a path from `res://`. There are no `.meta` files; `.uid` and `.import` files do that job, and
  belong in Git.

## Staying with C#

That can: `./bouldercat setup --dotnet`, and every command works for scripts in C# too: `docs/csharp.md`. The names are still those of
Godot, so the lists below count for both languages. What follows here is GDScript.

## A script side by side

What is a class with `Start` and `Update` in Unity:

```gdscript
extends CharacterBody3D

@export var speed := 5.0 # Public or SerializeField there.
@export var bullet: PackedScene # A prefab there.

@onready var _muzzle: Marker3D = $Muzzle # GetComponentInChildren there.


func _ready() -> void: # Start
	add_to_group("player") # A tag


func _physics_process(delta: float) -> void: # FixedUpdate
	var input := Input.get_vector("ui_left", "ui_right", "ui_up", "ui_down")
	velocity.x = input.x * speed
	velocity.z = input.y * speed
	velocity.y -= 9.8 * delta
	move_and_slide() # Uses velocity, and multiplies by delta itself.
	if Input.is_action_just_pressed("ui_accept"):
		_shoot()


func _shoot() -> void:
	var shot := bullet.instantiate() as Node3D # Instantiate
	get_parent().add_child(shot)
	shot.global_transform = _muzzle.global_transform
	await get_tree().create_timer(2.0).timeout # A coroutine with WaitForSeconds
	if shot: # Also false for something that was removed, as there.
		shot.queue_free() # Destroy
```

## Mistakes when changing over

| What goes wrong | How it goes here |
|---|---|
| `func Start()` or `func Update()` never runs, without an error | `_ready()` and `_process(delta)`. `check` warns: `script_never_called` |
| things move backwards | forward is `-z` here, so `-global_basis.z`. In Unity it is `+z` |
| things turn wildly | `rotation` is in radians. `rotation_degrees` is in degrees |
| in 2D, up and down are reversed | y points down in 2D: jumping is a negative `velocity.y`. One unit is a pixel, not a meter |
| `move_and_slide(velocity * delta)` | set `velocity` in units per second, then `move_and_slide()` without anything |
| `position` of a `RigidBody3D` jumps back | the physics owns it. Push with `apply_central_impulse()`, or use a `CharacterBody3D` |
| a new object isn't there | `instantiate()` only makes it. `add_child()` puts it in the game |
| `body_entered` of a `RigidBody3D` never comes | set `contact_monitor = true` and `max_contacts_reported = 4`. For a trigger use an `Area3D` |
| the settings of one enemy change those of all | resources are shared, as with a `sharedMaterial`. Use `duplicate()`, or `resource_local_to_scene` in the scene |
| `PlayerPrefs` in a hurry | `BcSave` for a whole game, `ConfigFile` for settings: `docs/complete-games.md` |

## Drawing

| Unity | Here | State |
|---|---|---|
| Built-in, URP, HDRP | one choice in `project.godot`: Compatibility, Mobile or Forward+. Changing over later needs no other materials | There |
| Lit, Unlit | `StandardMaterial3D`, with `shading_mode` | There |
| Shader Graph | shaders as text, or `VisualShader` | There |
| ShaderLab, HLSL | the shading language of Godot, close to GLSL | There |
| Volumes, post processing | `WorldEnvironment` and `CameraAttributes`; a whole style with `BcLook`: `docs/looks.md` | There |
| VFX Graph, particle systems | `GPUParticles3D` with process shaders, `CPUParticles3D` | Partly |
| Lightmapper, light probes | `LightmapGI`, `LightmapProbe` | There |
| Adaptive Probe Volumes | `VoxelGI`, or `Environment.sdfgi_enabled` for large worlds | Partly |
| GPU Resident Drawer, occlusion culling | `MultiMeshInstance3D`, `OccluderInstance3D`; Bouldercat Engine skips hidden objects and instances by itself | Partly |
| LOD Group | made by itself on import, or `visibility_range_begin` | There |
| Dynamic resolution, STP | FSR 2 and TAA; DLSS, FSR 4.1 and XeSS 3 in Bouldercat Engine on Windows: `docs/every-computer.md` | There |
| Ray tracing in HDRP | only by hand through `RenderingDevice` | Missing |
| Sprite Atlas, Sprite Shape, Pixel Perfect Camera | `AtlasTexture`; `Polygon2D` and `Line2D`; `window/stretch/scale_mode="integer"` | Partly |
| 2D lights | `PointLight2D`, `LightOccluder2D` | There |

## Worlds and physics

| Unity | Here | State |
|---|---|---|
| Terrain, trees, details | `BcTerrain`, `BcScatter`: `docs/open-worlds.md`. Rules in a script, no painting by hand | Partly |
| Scene streaming, Addressables | `BcWorld`, `BcWorld2D`, `ResourceLoader.load_threaded_request()`; packs with `ProjectSettings.load_resource_pack()` | There |
| Splines | `Path3D`, and `BcRoad` for roads: `docs/open-worlds.md` | There |
| Water System in HDRP | `BcWater`, `BcFloater`, `BcFlow` | Partly |
| ProBuilder | `model`: things from a list of parts: `docs/models.md`; `CSGShape3D` | Partly |
| Tilemap, Rule Tiles | `TileMapLayer`, and terrains in its `TileSet` | There |
| PhysX, Rigidbody, joints | `RigidBody3D`, `Joint3D`. For many bodies set `3d/physics_engine="Jolt Physics"` under `[physics]` | There |
| Character Controller | `CharacterBody3D`, `CharacterBody2D` | There |
| Wheel Collider | `VehicleBody3D`, simple. For races the car of the `racing` template: `docs/racing-games.md` | Partly |
| Cloth | `SoftBody3D`, `SpringBoneSimulator3D` for hair and capes | Partly |
| DOTS, Entities | `BcCrowd` for thousands of figures; `MultiMeshInstance3D` and `WorkerThreadPool` for your own | Partly |

## Characters and sound

| Unity | Here | State |
|---|---|---|
| Animator Controller, blend trees | `AnimationTree` with state machines, `AnimationNodeBlendSpace2D` | There |
| Timeline | `AnimationPlayer` can move anything and call functions | Partly |
| Humanoid retargeting | retargeting on import, `RetargetModifier3D` | There |
| Animation Rigging | `TwoBoneIK3D`, `FABRIK3D`, `LookAtModifier3D` | Partly |
| Cinemachine | `BcCamera3D`, `BcCamera2D`, `BcShake`: `docs/gameplay.md` | There |
| NavMesh, agents, links | `NavigationRegion3D`, `NavigationAgent3D`, `NavigationLink3D`; `BcPaths` in an open world | There |
| Behavior, Behavior Designer | `BcStateTree`, `BcSearch`, `BcSpot`: `docs/gameplay.md` | There |
| ML-Agents | `train` and `Env`: `docs/neural-networks.md` | There |
| Audio Mixer, snapshots | buses with effects. No snapshots: change a bus with a `Tween` | Partly |

## Making and giving

| Unity | Here | State |
|---|---|---|
| C# | GDScript, or C# with the .NET version of Godot: `docs/csharp.md`. Not on the web | There |
| UnityEvent, C# events | `signal`, `emit()` and `connect()` | There |
| ScriptableObject | a script that extends `Resource`, with a `class_name` | There |
| Input System | input actions: `./bouldercat input`. No chords or combos | Partly |
| uGUI, UI Toolkit, TextMeshPro | `Control` nodes, themes, `RichTextLabel` | There |
| Localization | `tr()` and `.csv` files: `docs/complete-games.md` | There |
| Netcode for GameObjects | `MultiplayerSpawner`, `MultiplayerSynchronizer`, `@rpc` | Partly |
| Test Framework, play mode tests | `test`, `play`, `fuzz`: `docs/testing.md` | There |
| Profiler, Frame Debugger | `bench` and `bench --profile`: `docs/measuring.md`, and the profiler in the editor | Partly |
| Device Simulator | `shot --size 390x844 --touch` | Partly |
| Build Settings | `export` for Windows, Linux, macOS, Android and the web: `docs/export.md`. No iOS yet | Partly |
| Asset Store | `texture`, `model` and `sound` make materials, models, people and sounds, without a shop | Partly |
| Unity Cloud, Ads, IAP | not here | Missing |
| Consoles | through companies that port Godot games | Missing |

## Bringing files along

Models as glTF or FBX, pictures and sounds work as they are: put them in the folder of the game. Scenes, prefabs, materials and
animations of the editor don't, and neither do shaders. Look at the license of what came from the Asset Store: some of it may only be
used with Unity.
