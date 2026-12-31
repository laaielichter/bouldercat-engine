# What the engine adds to Godot 4.8

Bouldercat Engine is Godot 4.8 with changes for speed, mostly in the Forward+ renderer on Vulkan. Games, scenes and scripts
of Godot 4.8 work unchanged. `./bouldercat features` lists every switch with its default.

**State: experimental.** The changes were developed on Windows with an NVIDIA RTX 5080 and an AMD 7950X3D. Speed in your
game depends on what it draws, so measure it (`docs/measuring.md`).

## Works in every game

- **Shadows of the sun**: objects that can't cast a shadow on anything visible are left out, soft shadows read less.
- **MultiMesh**: only instances on screen are drawn, when the shader allows it. See `docs/engine/instance-culling.md`.
- **Hidden objects**: the GPU skips what is completely behind something else. See `docs/engine/hidden-objects.md`.
- **Compute queue**, off by default: on NVIDIA cards SSAO, SSIL, SSR and contact shadows are worked out while the sun shadows are drawn, on a
  second queue of the graphics card. Switch `compute_queue`, not yet tried on a real graphics card. It starts at 1.5 million pixels. To test it on any card, set
  `BOULDERCAT_COMPUTE_QUEUE=1` and `BOULDERCAT_COMPUTE_QUEUE_TEST=1`; with `--gpu-profile` the engine tells how the frame was split.
- **Triangle clusters**, off by default: of a heavy mesh the GPU draws only the groups of triangles that can be seen, and far ones coarser. See
  `docs/engine/clusters.md`.
- **Large worlds on the processor**: objects outside the camera and the sun shadow are skipped 8 planes at a time, and lamps
  without a shadow no longer look for the objects around them.
- **Order of drawing**: near before far, solid before leaves.
- **Shaders**: built on their own threads, and remembered. See `docs/engine/shaders.md`.
- **Scripts**: calls from one script to another take a shorter way, with the same results.
- **Repairs**: a hang when all worker threads wait for each other, a hang when quitting with tasks still in line, crashes
  when quitting (also while scripts still run on other threads), pipelines that aren't saved when drawing has its own
  thread, the first use of a freshly loaded picture that could come too early, a dark last row or column with SSAO at some sizes (1920 wide, 960 high), soft shadows that disappear close to the camera, shadows that disappear in one frame, objects that smear with
  temporal antialiasing, a sound that ticks each time it goes round because its `loop_end` is the number of its frames.
- **Loading**: drawing doesn't wait for a large picture or model that a loading thread is copying.
- **Errors**: calling a method on null in a script says which one. In a release build the script then goes on with an empty
  value, instead of closing the game without a message.

## Only on some computers

- **NVIDIA RTX on Windows**: DLSS, DLAA, Frame Generation and Reflex, with files you download yourself. See
  `docs/engine/nvidia.md`.
- **AMD, Intel and other cards on Windows**: FSR 4.1 with frame generation, or XeSS 3, chosen by the card, with files you
  download yourself. See
  `docs/engine/upscalers.md`.
- **Cards with ray tracing**: reflections and bounced light from rays, off by default. See `docs/engine/rays.md`.
- **AMD X3D with two core groups on Windows**: the game stays on the cores with the large cache.
- **Windows**: mimalloc as memory manager. `BOULDERCAT_MEMORY=0` turns it off, `BOULDERCAT_MEMORY_CALM=0` only our setting
  against slow frames in games with much in memory. These two work as environment variables only.

## Turning something on or off

What a game asks for (an upscaler, extra frames, ray tracing) goes by command: `docs/graphics.md`. The rest are switches:

A line `name=off` in a file `bouldercat.cfg` next to the executable, or an environment variable: `BOULDERCAT_SHADOW_GROUND=0`.
The variable wins. Use this to find out whether a change causes a problem.

## Logs

Off by default. Set one of these environment variables to 1: `BOULDERCAT_STARTUP_LOG` (time until the first frame),
`BOULDERCAT_SHADER_LOG`, `BOULDERCAT_SHADOW_LOG`, `BOULDERCAT_DLSS_LOG`, `BOULDERCAT_UPSCALER_LOG`. `BOULDERCAT_PROBE=<file>` samples each
millisecond which script line runs (Windows).
