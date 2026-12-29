# DLSS, FSR, XeSS and ray tracing in a game

```sh
./bouldercat graphics my_game --set rays=on,upscaler=quality,extra_frames=1
./bouldercat graphics my_game
./bouldercat bench my_game --rounds 3 --compare rays
```

The first turns techniques on, plays the game for two seconds and tells what really runs. The second only looks. The third
measures one of them on and off. This needs Bouldercat Engine; with the official Godot only the choice is written.

## What you can choose

| `--set` | Choices | What it is |
|---|---|---|
| `upscaler` | `auto`, `off`, `every_pixel`, `quality`, `balanced`, `performance` | fewer pixels drawn and the rest rebuilt: DLSS on NVIDIA RTX, FSR or XeSS on other cards |
| `extra_frames` | `auto`, `0` to `5` | made-up frames after each real one, by DLSS or FSR. FSR makes one at most |
| `low_latency` | `auto`, `off`, `on`, `boost` | shorter time between the mouse and the picture: Reflex on NVIDIA, Anti-Lag 2 on AMD. `boost` is only for Reflex |
| `rays` | `off`, `on` | reflections, bounced light and dark corners by ray tracing: `docs/engine/rays.md` |
| `ray_reconstruction` | `off`, `on` | DLSS Ray Reconstruction: NVIDIA smooths the rays, in the place of the engine: `docs/engine/nvidia.md` |

The choices are lines in `project.godot`, so they go along with the game, and no script is needed: `rendering/upscaling/mode`,
`rendering/upscaling/extra_frames`, `rendering/upscaling/low_latency`, `rendering/upscaling/ray_reconstruction` and
`rendering/ray_tracing/enabled`. A script can still change them while playing: `docs/engine/nvidia.md` and `docs/engine/upscalers.md`.

The files of NVIDIA, AMD and Intel are not part of the engine. Those two pages tell where to download them.

## What comes back

```json
{"techniques": {"upscaler": {"on": true, "kind": "fsr", "version": "3.1.6", "why": "FSR 3.1.6, 400 x 225 to 600 x 338"},
 "rays": {"on": false, "why": "Off. Turn on the project setting rendering/ray_tracing/enabled and start again."}},
 "effects": {"ssao": false, "ssil": false, "ssr": false, "sdfgi": false}, "folders": ["fsr"], "graphics_card": true}
```

- `on` is what happened in the game, not what was asked. `why` tells more, also when it is on.
- `clusters` is there too: heavy meshes in groups of triangles, off by default. See `docs/engine/clusters.md`.
- `not_running` is a warning: you chose something that this computer can't do. On another computer it may work, so the choice stays.
- `nothing_for_rays`: ray tracing replaces the effects of the `Environment`, so turn on at least one of those.
- NVIDIA makes no extra frames while the window is not in front.
