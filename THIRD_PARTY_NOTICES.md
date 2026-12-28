# Third-party notices

Bouldercat Engine is based on **Godot Engine 4.8**, made by its contributors. Most of the engine is their work. This
repository holds our changes; the rest is downloaded when you build.

| What | Used for | License |
|---|---|---|
| [Godot Engine](https://godotengine.org) 4.8 | the engine itself; parts of it are in `engine/upstream.patch` | MIT, [licenses/godot.txt](licenses/godot.txt) |
| [mimalloc](https://github.com/microsoft/mimalloc) 2.2.4 | memory manager on Windows; downloaded by `build` | MIT, [licenses/mimalloc.txt](licenses/mimalloc.txt) |
| [NVIDIA Streamline](https://github.com/NVIDIA-RTX/Streamline) 2.14.16 | header files only; downloaded by `build` | MIT, [licenses/streamline-headers.txt](licenses/streamline-headers.txt) |
| [Gabarito](https://github.com/naipefoundry/gabarito) | the font of the website, `site/fonts/`; not part of the engine | SIL Open Font License 1.1, [licenses/gabarito.txt](licenses/gabarito.txt) |

Godot itself contains work of others. Their licenses are in `COPYRIGHT.txt` in the source of Godot, and a game can show them
with `Engine.get_license_info()`. A game made with this engine has to include the license of Godot, and of mimalloc on
Windows.

**Not included:** the DLLs of NVIDIA DLSS, Frame Generation and Reflex, of AMD FSR 4 and of Intel XeSS. They have their own
licenses. See [docs/engine/nvidia.md](docs/engine/nvidia.md) and [docs/engine/upscalers.md](docs/engine/upscalers.md).

## Names

"Godot" and its logo belong to the Godot Foundation. Bouldercat Engine is an independent project. It is not made, endorsed
or supported by the Godot Foundation. NVIDIA, DLSS and Reflex are trademarks of NVIDIA Corporation; AMD and FSR are
trademarks of Advanced Micro Devices, Inc.; Intel and XeSS are trademarks of Intel Corporation.
