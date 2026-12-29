# FSR, XeSS and DLSS: one choice per graphics card

An upscaler draws fewer pixels and rebuilds the rest from earlier frames. At full resolution it only smooths edges. Every
maker of graphics cards has its own. Bouldercat Engine picks the one that belongs to the card of the player:

| Card | Used | Files in |
|---|---|---|
| NVIDIA RTX | DLSS, see [nvidia.md](nvidia.md) | `dlss` |
| Intel | XeSS 3 | `xess` |
| AMD, and all others | FSR 4.1; the library itself falls back to FSR 3.1 on a card that can't run it | `fsr` |

If only one of `fsr` and `xess` is there, every card without DLSS uses that one. Without files, or after an error, nothing
changes: Godot's own FSR 2 and the other choices of the project keep working.

This is for Windows, the Forward+ renderer on Vulkan, and a driver with Vulkan 1.2, for XeSS 1.3.

## Getting the files

The files have licenses of AMD and Intel, so they are not in this repository and `build` doesn't download them. Make the
folders next to the executable of your game.

- `fsr`: open the [releases of the FSR SDK](https://github.com/GPUOpen-LibrariesAndSDKs/FidelityFX-SDK/releases), take version
  2.4.0, and copy `amd_fidelityfx_loader_vk.dll` and `amd_fidelityfx_upscaler_vk.dll` from `Kits/FidelityFX/signedbin`. For
  frame generation also `amd_fidelityfx_framegeneration_vk.dll`.
- `xess`: open the [releases of XeSS](https://github.com/intel/xess/releases), take version 3.0.2, and copy `libxess.dll` from
  `bin`.

Never commit them. Read the licenses before you publish a game with them.

## The resolution

The upscaler follows the project: with `scaling_3d_scale` at 1 it draws every pixel, at 0.67 it draws two thirds of the width
and height. So [`Adapt`](../every-computer.md) works with it too. `scaling_3d_mode` and `fsr_sharpness` don't matter while it
runs, and TAA is off. Above 1 the project draws extra pixels itself and FSR and XeSS stay out of it.

## Frame generation

FSR can show a made-up frame between every two real ones. It is off until a script turns it on:

```gdscript
extends Node

func _ready() -> void:
	if not Engine.has_singleton("BouldercatUpscaler"):
		return  # The official Godot.
	var upscaler = Engine.get_singleton("BouldercatUpscaler")
	if upscaler.has_method("set_generate_frames") and upscaler.can_generate_frames():
		upscaler.set_generate_frames(true)
```

Movement looks smoother, but the game doesn't react faster: a made-up frame can only be shown once the real one after it is
done. So offer it as a choice, and let the game reach about 60 real frames per second first. Texts and buttons stay sharp,
because the library also gets the image without them.

- It works on cards that use FSR here. An RTX 40 or newer has [its own](nvidia.md). An RTX 20 or 30 with DLSS, and an Intel card
  with XeSS, get no extra frames yet. The library of Intel only makes them for DirectX 12.
- The graphics driver has to give the engine two extra queues. If it doesn't, `get_frames_message()` says so.
- `set_frames_paused(true)` stops it for a menu or a loading screen. A frame without a 3D camera is always shown alone.
- `Engine.get_frames_per_second()` and `bench` count the real frames. `get_presented_fps()` counts all of them.

The switch `fsr_framegen` turns it off completely. The engine then also asks the driver for no extra queues.

## From a script

```gdscript
extends Node


func _ready() -> void:
	if not Engine.has_singleton("BouldercatUpscaler"):
		return
	var upscaler := Engine.get_singleton("BouldercatUpscaler")
	print(upscaler.get_kind(), " ", upscaler.get_version(), " ", upscaler.get_message())
	upscaler.set_mode(2)
```

| | |
|---|---|
| `get_kind()` | `"dlss"`, `"fsr"`, `"xess"`, or empty when none of them runs |
| `get_version()` | of FSR or XeSS, known after the first frame. The XeSS 3 kit calls its upscaler 2.0.2 |
| `set_mode(mode)`, `get_mode()` | -1 follows the project (default), 0 off, 1 every pixel, 2 Quality, 3 Balanced, 4 Performance |
| `set_scale(scale)`, `get_scale()` | a scale of your own from 0.34 to 1; 0 goes back to the mode |
| `get_message()` | what it is doing, or why something doesn't work |
| `can_generate_frames()` | whether FSR can make extra frames here |
| `set_generate_frames(on)`, `is_generating_frames()` | the choice, and whether it is happening right now |
| `set_frames_paused(on)` | no extra frames for a while |
| `get_presented_fps()` | real and made-up frames per second together, 0 when it doesn't run |
| `get_frames_message()` | the same as `get_message()`, for the extra frames |

Put the choice in the settings of your game and always offer "off".

## A shorter time between the mouse and the picture

`set_low_latency(true)`, or `./bouldercat graphics my_game --set low_latency=on`, uses Reflex on NVIDIA cards and Anti-Lag 2 on
AMD cards. Anti-Lag 2 is part of the driver of AMD, so it needs no files. `get_low_latency_kind()` tells which of the two this
card has (`"reflex"`, `"anti_lag"` or empty), and `is_low_latency()` whether it is used. Off by default on AMD.

Anti-Lag 2 was only tested with an imitation of the driver: the calls come once per frame, in the right order. It has not run
on a real card.

## What was tested

With the real files of AMD and Intel, under Wine on Linux, on a processor that imitates a graphics card: both make the image,
also when the window or the scale changes, and the choice follows the maker of the card (with a made-up maker). In one test
scene at half resolution, still and moving, the image came closer to one drawn at four times the pixels than without an
upscaler. **Not tested: any real graphics card, so nothing is known about speed, and FSR 4 itself has not run**, because it
needs a Radeon card; the imitation card got FSR 3.1.

Frame generation ran there too, with version 3.1.6 of the library: the made-up frames showed moving things between their two
places, with sharp texts, also after a pause, another window size, and turning it off and on. That imitation card needed a
changed driver with more queues. Next to a moving thing the background shows small mistakes for one frame.

The switches `fsr` and `xess` turn each of them off. `BOULDERCAT_UPSCALER_LOG=1` writes down everything the library says.
