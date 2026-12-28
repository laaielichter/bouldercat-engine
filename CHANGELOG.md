# Changelog

## Unreleased

First version, experimental.

- Engine: Godot 4.8 with changes for shadows, MultiMesh, shaders, motion, processors and NVIDIA RTX. See
  `docs/engine/overview.md`.
- `./bouldercat`: doctor, setup, build, new, check, run, test, shot, bench, play, train, features, docs and mcp.
- Templates: 2d, 3d and balance.
- A game made with `new` starts with the logo of Bouldercat, also on the official Godot. See `docs/writing-games.md`.

Added for every computer:

- `addons/bouldercat/adapt.gd` fits a 3D game to the processor and graphics card of the player: `docs/every-computer.md`.
- `bench` tells whether the processor or the graphics card is the slow one. `bench --adapt` measures with adapting on.
- `train` runs each game with a Python process of its own, and by default one per processor thread. On 4 threads the
  `balance` example took 9 seconds instead of 16, for 8 generations.
- Engine: FSR 4.1 of AMD and XeSS 3 of Intel on Windows, next to DLSS. The card decides which one: `docs/engine/upscalers.md`.
- Engine: the automatic choice of DLSS follows `scaling_3d_scale` of the project, so adapting works with it.

Playing and testing:

- A step of `play` can last `until` something holds, and `expect` checks the game.
- `save` keeps a game that was played as a test, after playing it again to see that it goes the same way.
- `strip` in a step of `play`, and `shot --strip`, put several moments in one picture.
- `shot`, `"layout": true` in `play` and `t.layout()` in tests find texts and buttons that are off screen, cut off,
  covered or over each other.

Repaired after a new agent built a game with only this repository:

- A click in `play` lands where `texts` says, whatever the size of the window. Without a window the game has its own size.
- Tests, `play`, `train` and the other runs no longer write in the saved games of the player.
- No false errors on a computer without a graphics card or sound; `play` has `--renderer`.
- Errors in shaders and missing files have the right file and line, once.
- `play` begins with the start screen. A misspelled field in a step is an error. A test that never ends is named.

Added to the tools:

- `export` makes a finished game for Windows, Linux or a web page, and starts it to see whether it runs: `docs/export.md`.
- `task` gives small jobs of making a game and scores the result, for any agent, model or person: `docs/tasks.md`.
- A test that ends with a script error counts as failed. Before, only the answer as a whole was not ok.
- `api` looks up classes, functions, properties and signals of Godot without the internet: `docs/writing-games.md`.
- `check` finds mistakes in `.tscn` and `.tres` files that Godot passes over in silence, such as a misspelled property, a
  missing parent or a connection to a function that doesn't exist: `docs/writing-games.md`.

Added to the engine:

- Objects that are completely hidden behind something else are skipped by the GPU: `docs/engine/hidden-objects.md`.
- Calls between scripts are faster. The switch is `fast_scripts`.
- Automatic Frame Generation goes to 3x earlier, so that it fills the screen. The switch is `framegen_fill`.
- `--gpu-profile` also prints how much was hidden, and how long other threads waited for the render thread.

Repaired in the engine:

- A rare crash when quitting, when the graphics card answered a question about a MultiMesh after it had been cleaned up.
- A crash when quitting while scripts still run on other threads. The switch is `quit_wait`.
- A hang of Godot 4.8 when quitting while tasks of low priority are still in line.
- With a render thread of its own, Godot 4.8 refused to clean up the graphics device when quitting. It didn't wait for the
  GPU and didn't save the pipelines, so the next start had to build them again.
- A native task that yields takes other work again. Our own change had stopped that, so everything could wait forever.
