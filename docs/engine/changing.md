# Changing the engine

`engine/` holds only what is different from Godot 4.8:

- `engine/src/`: new files, in the folders where they belong in the source of Godot.
- `engine/upstream.patch`: changes to files of Godot.
- `engine/upstream.json`: which version of what is downloaded.
- `engine/features.json`: the switches.

## Steps

1. `./bouldercat build --prepare-only`, then change files in `.bouldercat/source`.
2. `./bouldercat build` and try it: `./bouldercat test`, `shot`, `bench --compare`.
3. After a change to `core/` or `modules/gdscript/`, run the tests of Godot itself: `./bouldercat build -- tests=yes`, then
   start the engine in `.bouldercat/source/bin` with `--headless --test`. They find what no game shows.
   After a change to `modules/gdscript/`, also build the release template, because games run on that:
   `./bouldercat build --target template_release -- disable_path_overrides=no`. With its path in `BOULDERCAT_TEMPLATE`, the
   tests of this repository try it too.
4. `./bouldercat engine-save` writes your changes back to `engine/`. Look at `git diff engine/`.

`build --reset` throws away what you changed in `.bouldercat/source`.

## Rules

- Everything that changes speed or image gets a switch: `static BcSwitch my_switch("my_name", true);` and a line in
  `engine/features.json`. A test checks that both agree.
- New names begin with `bc_`, `Bc` or `BC_`. New code goes in its own file, so the patch stays small.
- Prefer the same image, bit for bit. If it changes, say how in `features.json`.
- No rule for one game. What a shader or scene has to promise, it declares in a uniform or a property.
- Show a measurement on real hardware for a claim about speed.

## A new version of Godot

Change the tag, commit and checksums in `engine/upstream.json`, run `build --prepare-only`, and repair what no longer
applies. Compare pictures and measurements with the version before.
