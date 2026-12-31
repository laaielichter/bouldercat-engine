# Coming from Unreal Engine 5

You know what it is called in Unreal; this is what to use here. Everything works in the official Godot too, unless it says
Bouldercat Engine. Look up a class with `./bouldercat api <name>`.

**There**: does the same job. **Partly**: does it less well, or a part of it. **Missing**: not here. The judgement comes from
documentation and our own tests, not from a side by side comparison of pictures or speed. Unreal Engine is a trademark of Epic
Games. Nothing of theirs is in this repository; what is alike was written from what is publicly known about the techniques.

## Drawing

| Unreal | Here | State |
|---|---|---|
| Nanite | meshes get coarser with distance by themselves on import; Bouldercat Engine splits heavy meshes into clusters, and picks and skips them on the graphics card: `docs/engine/clusters.md`. No streaming from disk, not for shadows, off by default, and not yet tried on a real card | Partly |
| Lumen | `Environment.sdfgi_enabled` for large worlds, `VoxelGI` for rooms, `LightmapGI` baked; `ssr_enabled`, `ssil_enabled`. Coarser, and slower to follow changes | Partly |
| MegaLights | clustered lights in Forward+: many lamps, but few with shadows | Partly |
| Virtual Shadow Maps | cascades; Bouldercat Engine leaves out what casts no visible shadow | Partly |
| Hardware ray tracing | Reflections, bounced light and dark corners: `docs/engine/rays.md`. Not yet for shadows, and not yet tried on a real card | Partly |
| TSR | FSR 2 and TAA; DLSS, FSR 4.1 and XeSS 3 in Bouldercat Engine on Windows | There |
| Virtual textures | `TextureStreaming` loads less of a texture that is far away. No runtime virtual textures | Partly |
| Material Editor | shaders as text, or `VisualShader` | There |
| Substrate | one layer of `StandardMaterial3D` with clearcoat and subsurface scattering | Partly |
| Volumetric fog, decals, post process | `Environment`, `FogVolume`, `Decal`, `CompositorEffect` | There |
| Post process materials for a style | `BcLook`: film, cartoon, comic, ink, paint, pixels: `docs/looks.md`; your own as a shader on a `ColorRect` | There |
| Niagara | `GPUParticles3D` with process shaders, `Trail3D` | Partly |
| Movie Render Graph | `--write-movie`, frame by frame. No layers | Partly |

## Worlds

| Unreal | Here | State |
|---|---|---|
| World Partition, Level Streaming | `BcWorld`, and `BcWorld2D` for 2D: `docs/open-worlds.md` | There |
| HLOD | `far_distance` of `BcWorld`, with scenes you make yourself | Partly |
| Landscape, its materials | `BcTerrain`, with up to four materials by slope and height: `docs/open-worlds.md`. No painting by hand, holes with `BcCaves` | Partly |
| Landscape Splines | `BcRoad`: roads over hills, crossings and river beds: `docs/open-worlds.md`. No bridges or tunnels | Partly |
| Mesh Terrain | `BcCaves`: caves, overhangs and digging in a part of the ground. No painting by hand, not coarser far away | Partly |
| PCG, Foliage | `BcScatter`: rules in a script instead of a graph | Partly |
| Large World Coordinates | only when Godot is built with `precision=double` | Partly |
| Water | `BcWater` and `BcFloater`, and `BcFlow` for brooks and rivers with a current: `docs/open-worlds.md`. No view from below, and waves don't get lower near the shore | Partly |
| Sky Atmosphere, volumetric clouds, weather | `BcSky`, and `BcSky2D` for 2D: time of day, seven kinds of weather, wet and white ground: `docs/open-worlds.md`. Clouds are a flat layer | Partly |
| Modeling tools | `model`: things from a list of parts; `CSGShape3D`, `GridMap`, `SurfaceTool`; models from Blender through glTF | Partly |
| Fab, Megascans | `texture`, `model` and `sound` make them: 28 materials, 40 things, 11 people and animals, and 33 sounds, without a shop. No scans of real things | Partly |

## Physics

| Unreal | Here | State |
|---|---|---|
| Chaos rigid bodies, joints, ragdoll | `RigidBody3D`, `Joint3D`, `PhysicalBoneSimulator3D`. For many bodies set `3d/physics_engine="Jolt Physics"` under `[physics]` | There |
| Chaos Destruction | `BcBreakable`: `docs/gameplay.md`. Convex shapes, one level of pieces | Partly |
| Chaos Cloth | `SoftBody3D`, `SpringBoneSimulator3D` for hair and capes | Partly |
| Chaos Vehicles | `VehicleBody3D`, simple. For races the car of the `racing` template: `docs/racing-games.md` | Partly |
| Fluids | `BcFlow`: brooks, floods and dams, in columns: `docs/open-worlds.md`. No smoke or splashes that flow | Partly |

## Characters

| Unreal | Here | State |
|---|---|---|
| Animation Blueprint, blend spaces, montages | `AnimationTree` with state machines, `AnimationNodeBlendSpace2D`, one shots | There |
| Control Rig, IK | `TwoBoneIK3D`, `FABRIK3D`, `LookAtModifier3D`, in a game; no rig editor | Partly |
| IK Retargeter | retargeting on import, `RetargetModifier3D` | There |
| Motion Matching | `BcMotion`, and `BcBvh` for recorded clips: `docs/gameplay.md`. Tested with 11 minutes of recordings; no editor for its table | Partly |
| MetaHuman | `model --make person`: somebody else for every seed, with bones and clips, as in a cartoon. For real faces bring a glTF | Partly |
| Sequencer | `AnimationPlayer` can move anything and call functions | Partly |

## Games

| Unreal | Here | State |
|---|---|---|
| Blueprints | GDScript, plain text; for an agent that is easier than a graph | There |
| Gameplay Ability System | `BcAbilities`: `docs/gameplay.md`. No prediction over a network | Partly |
| Spring Arm, Camera Shake | `BcCamera3D` and `BcCamera2D`: `docs/gameplay.md` | There |
| SaveGame | `BcSave`: `docs/gameplay.md`. It finds by itself what has to be saved | There |
| Quests, inventory (from the shop) | `BcQuests`, `BcInventory`, `BcTalk`: text files and scripts: `docs/gameplay.md` | There |
| StateTree, Behavior Tree | `BcStateTree`: `docs/gameplay.md` | There |
| Navigation, crowd avoidance | `NavigationRegion3D`, `NavigationAgent3D` | There |
| Navigation Invokers, dynamic navigation | `BcPaths`: ways around the player that follow what is built, broken and dug: `docs/open-worlds.md` | There |
| EQS, Smart Objects | `BcSearch` and `BcSpot`, and `BcSearch2D` and `BcSpot2D`: `docs/gameplay.md`. No editor to see a search in | Partly |
| Mass, for tens of thousands of characters | `BcCrowd`: `docs/open-worlds.md`. Thousands, not tens of thousands. `dress()` gives them a model with a skeleton | Partly |
| Learning Agents | `train` and `Env`: `docs/neural-networks.md` | There |
| Enhanced Input | input actions in `project.godot`. No chords or combos | Partly |
| Replication, Character Movement over a network | `BcSync`: moves at once, the server corrects, others move evenly, lag compensation: `docs/multiplayer.md`. RPC and spawning from Godot. For tens of moving things, no Iris | There |
| Play as Client, Network Emulation | `play --players 3 --ping 200 --loss 5`: `docs/multiplayer.md` | There |
| MetaSounds, Quartz | `AudioStreamInteractive`, `AudioStreamSynchronized`, `AudioStreamGenerator`; no graph | Partly |
| UMG, Slate | `Control` nodes and themes | There |
| Scalability, Dynamic Resolution | `docs/every-computer.md` | There |
| Automation tests, Gauntlet | `test`, `play` and tasks: `docs/testing.md` | There |
| Unreal Insights | `bench`: `docs/measuring.md`, and the profiler in the editor | Partly |
| MCP plugin | `docs/mcp.md`. No editor has to be open | There |
| Consoles | through companies that port Godot games | Missing |

## What comes next

Better light as in Lumen, without a card that has ray tracing, is a change to the engine itself. It takes far more work and
needs measurements on real graphics cards first. So do shadows for triangle clusters. See `docs/ROADMAP.md`.
