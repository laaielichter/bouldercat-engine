# A finished game

```sh
./bouldercat export my_game                          # for this computer
./bouldercat export my_game --platform web --output ../my_game_web
```

`--platform` is `windows`, `linux`, `macos` or `web`. The game runs on its own: whoever plays it needs no engine and no Python.

1. First `check` runs. With errors nothing is made.
2. The export works on a copy, so the project doesn't change.
3. A game for this computer is started for two seconds without a window. A web version is opened in a browser, also without
   a window, when Chromium, Chrome, Edge, Brave or Firefox is installed. Errors are reported, and `tried` is `true`.

For the web `data.picture` is what the browser showed after two seconds: look at it. `data.game` is the file to start. Without `--output` it is in `.bouldercat/export/<platform>` and replaces the one before it.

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

## The game on a Mac

`--platform macos` makes a `.zip` with an app in it, for Apple processors and Intel, from any computer. Send the `.zip` as it is:
unpacked on Windows, the app doesn't start any more.

It is signed, but only so that an Apple processor starts it: not by somebody Apple knows. For that Apple asks for a paid account,
and this project needs nothing that costs money. So macOS stops the game the first time. The player opens System Settings >
Privacy & Security, scrolls down to Security, and chooses Open Anyway, within an hour after trying to open it
([Apple](https://support.apple.com/guide/mac-help/mh40616/mac)). Tell them to do that only for a game they trust.

## Good to know

- The first export for a platform downloads that one engine from the official Godot release: 10 to 37 MB, or 119 MB for macOS, checked by checksum.
  With Bouldercat Engine too the finished game holds the official Godot, so without our changes for speed.
- A finished game doesn't check scripts while they run. A call on null that `run` reports as an error can end the game.
- The start without a window finds errors in scripts, not mistakes in what is drawn. A game for Windows can't be tried on
  Linux, nor the other way round: try it there.
- `BOULDERCAT_BROWSER` is the path of the browser to use. When it is empty, no browser is used. Nothing is ever downloaded for
  this. Without a browser `tried` is `false`.
- Letters that aren't in the font of the game are empty boxes on the web. `shot`, `play` and `test` warn for that:
  `layout_missing_letters`.
- Godot has the MIT license: put its license text with the game, or on a page with credits.
- Windows can warn about a program without a signature. This one has none.
- There is no export for phones yet.
