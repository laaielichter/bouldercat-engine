# Ray tracing

Rays find what isn't in the picture: a mirror shows what stands behind the camera, and a red wall colors the floor also when
you look away from it. This uses the ray tracing hardware of the graphics card. It is part of Bouldercat Engine, not of the
official Godot.

**State: experimental.** Tried in the cloud with software Vulkan only: a hall in the sun, and a closed room with lamps, a
mirror, a bending mesh, leaves and a MultiMesh. It has not run on a real graphics card yet, so nothing is known about its speed.

## Turning it on

1. In `project.godot`, then start the game again:

   ```ini
   [rendering]
   ray_tracing/enabled=true
   ```

2. In the `Environment`, turn on the effects you want. With ray tracing they come from rays:

| Setting | With rays |
|---|---|
| `ssao_enabled` | Dark corners. `ssao_radius` is how far a ray looks. |
| `ssil_enabled` | Light that bounces off everything around, and sky light that is kept out by walls and roofs. |
| `ssr_enabled` | Reflections, also of what is out of view. |

A card without ray tracing draws the usual SSAO, SSIL and SSR. So does any renderer other than Forward+ on Vulkan. The same
scene therefore works everywhere.

`BOULDERCAT_RAYS=1` or `0` as an environment variable, or `rays=on` in `bouldercat.cfg`, goes before the project setting.

## From a script

```gdscript
extends Node

func _ready() -> void:
	if Engine.has_singleton("BouldercatRays"):
		var rays = Engine.get_singleton("BouldercatRays")
		print(rays.is_available(), " ", rays.get_message())  # Why not, if not.
		rays.set_enabled(false)  # For a settings menu. Works at once.
```

`is_enabled()` tells the state, `get_surface_count()` how many things rays could hit in the last frame.

## What it costs

- One ray per pixel for each of the three effects, and more where a ray hits something out of view. With DLSS, FSR or XeSS
  there are fewer pixels to do it for.
- Memory for each mesh, and once more for each character that moves with a skeleton.
- Time of the processor for the list of things within reach. `rendering/ray_tracing/reach` (200 meters) makes that list
  shorter. What looks very small from the camera is left out by itself.

Measure it in your own game: `docs/measuring.md`.

## What rays don't see

- Glass and other see-through materials, particles, and custom shaders that use `discard`. Leaves and fences do work with
  `StandardMaterial3D` and alpha scissor, or a shader that uses the names `texture_albedo` and `alpha_scissor_threshold`.
- Vertex shaders: a waving tree stands still in a mirror.
- A MultiMesh whose places are only known to the graphics card.
- Things out of view have the color and picture of their material, sun, sky and one lamp per ray. They have no normal map and no
  reflections of their own. A custom shader is gray, unless it uses the names `albedo` and `texture_albedo`.
- VR, orthogonal cameras and reflection probes keep the usual effects.
- The sun and lamps keep their shadow maps.
