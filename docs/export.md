# A finished game

```sh
./bouldercat export my_game                          # for this computer
./bouldercat export my_game --platform web --output ../my_game_web
```

`--platform` is `windows`, `linux` or `web`. The game runs on its own: whoever plays it needs no engine and no Python.

1. First `check` runs. With errors nothing is made.
2. The export works on a copy, so the project doesn't change.
3. A game for this computer is started for two seconds without a window. Errors in it are reported, and `tried` is `true`.

`data.game` is the file to start. Without `--output` it is in `.bouldercat/export/<platform>` and replaces the one before it.

## What goes along

All scenes, scripts, pictures, sounds and other resources, and files that end in `.talk`, `.json`, `.txt`, `.csv` or `.cfg`, such
as the network of `train`. Anything else that the game reads itself has to be named: `--include '*.bin,levels/*'`. The folder `tests/`
stays behind.

## Playing the web version

A browser doesn't open it from a file. Start a server and go to `http://localhost:8000`:

```sh
python3 -m http.server --directory my_game_web
```

It needs no special headers. On the web Godot always draws with `gl_compatibility`, so 3D can look simpler than on your computer.

## Good to know

- The first export for a platform downloads that one engine from the official Godot release: 10 to 37 MB, checked by checksum.
  With Bouldercat Engine too the finished game holds the official Godot, so without our changes for speed.
- A finished game doesn't check scripts while they run. A call on null that `run` reports as an error can end the game.
- The start without a window finds errors in scripts, not mistakes in what is drawn. A game for another platform isn't started
  at all: try it there.
- Godot has the MIT license: put its license text with the game, or on a page with credits.
- Windows can warn about a program without a signature. This one has none.
- There is no export for macOS or phones yet.
