# DLSS, DLAA, Frame Generation, Ray Reconstruction and Reflex

For Windows with an NVIDIA RTX card and the Forward+ renderer on Vulkan. Without the files below nothing of this happens and
everything is drawn as usual.

## Getting the files

NVIDIA's DLLs have their own license, so they are not in this repository and `build` doesn't download them. Get them
yourself:

1. Open the [releases of NVIDIA Streamline](https://github.com/NVIDIA-RTX/Streamline/releases) and take version 2.14.16.
2. Read the license that comes with it.
3. Make a folder `dlss` next to the executable of your game.
4. Copy these there from `bin/x64`: `sl.interposer.dll`, `sl.common.dll`, `sl.dlss.dll`, `sl.dlss_g.dll`, `sl.pcl.dll`,
   `sl.reflex.dll`, `nvngx_dlss.dll`, `nvngx_dlssg.dll`, `NvLowLatencyVk.dll`.
5. For Ray Reconstruction also `sl.dlss_d.dll` and `nvngx_dlssd.dll`.

Never commit them. Before you publish or sell a game with them, read NVIDIA's rules about distribution, notification and
naming. The header files that `build` downloads have an MIT license.

## From a script

```gdscript
extends Node


func _ready() -> void:
	if not Engine.has_singleton("BouldercatDLSS"):
		return
	var dlss := Engine.get_singleton("BouldercatDLSS")
	if dlss.can_dlss():
		dlss.set_mode(1)
	else:
		print(dlss.get_message())
```

| | |
|---|---|
| `can_dlss()`, `can_framegen()`, `can_reflex()` | works on this computer |
| `set_mode(mode)` | -1 automatic, 0 off, 1 DLAA, 2 Quality, 3 Balanced, 4 Performance |
| `set_framegen(count)` | extra frames per real frame: -1 automatic, 0 off; at most `framegen_max()` |
| `set_framegen_paused(true)` | for menus and loading screens |
| `set_reflex(mode)` | 0 off, 1 on, 2 on with boost |
| `set_target_fps(fps)` | limit including extra frames; by default just below the refresh rate |
| `get_real_fps()`, `get_presented_fps()` | without and with extra frames |
| `get_framegen_reason()` | `"on"`, or why no extra frames are made. NVIDIA makes none while the window is not in the foreground |
| `can_reconstruct_rays()`, `set_ray_reconstruction(true)` | see below |
| `get_rays_reason()` | `"on"`, or why Ray Reconstruction doesn't run |
| `get_message()` | why something doesn't work |

Say in your game which of the two frame rates you show. Extra frames look smoother, but don't make the game respond faster.

## Ray Reconstruction

Ray tracing gives a picture full of noise. The engine smooths that itself, or a network of NVIDIA does it while it makes the
picture larger. That is meant to keep more detail in reflections and light that moves.

1. Turn on ray tracing and an effect that uses it: `docs/engine/rays.md`.
2. Turn on DLSS or DLAA.
3. `./bouldercat graphics my_game --set rays=on,upscaler=quality,ray_reconstruction=on`, or the project setting
   `rendering/upscaling/ray_reconstruction`.

If something is missing, the engine smooths the rays itself. MSAA has to be off. A changing resolution makes the network begin
anew each time, so don't combine it with `adapt`.

**State: experimental.** The pictures that NVIDIA needs (color, shine, normal, roughness, distance of a reflection) were checked in
the cloud. The network itself has not run yet, because that takes an RTX card.
`BOULDERCAT_GUIDES_TEST=1` makes those pictures on any card with ray tracing, and shows the noise.
