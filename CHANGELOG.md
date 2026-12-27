# Changelog

## Unreleased

First version, experimental.

- Engine: Godot 4.8 with changes for shadows, MultiMesh, shaders, motion, processors and NVIDIA RTX. See
  `docs/engine/overview.md`.
- `./bouldercat`: doctor, setup, build, new, check, run, test, shot, bench, play, train, features, docs and mcp.
- Templates: 2d, 3d and balance.

Repaired after a new agent built a game with only this repository:

- A click in `play` lands where `texts` says, whatever the size of the window. Without a window the game has its own size.
- Tests, `play`, `train` and the other runs no longer write in the saved games of the player.
- No false errors on a computer without a graphics card or sound; `play` has `--renderer`.
- Errors in shaders and missing files have the right file and line, once.
- `play` begins with the start screen. A misspelled field in a step is an error. A test that never ends is named.

Repaired in the engine:

- A rare crash when quitting, when the graphics card answered a question about a MultiMesh after it had been cleaned up.
- A crash when quitting while scripts still run on other threads. The switch is `quit_wait`.
- A hang of Godot 4.8 when quitting while tasks of low priority are still in line.
