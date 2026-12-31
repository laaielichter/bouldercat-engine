# A finished game

```sh
./bouldercat export my_game                          # for this computer
./bouldercat export my_game --platform web --output ../my_game_web
```

`--platform` is `windows`, `linux`, `macos`, `android` or `web`. The game runs on its own: whoever plays it needs no engine and no Python.

1. First `check` runs. With errors nothing is made.
2. The export works on a copy, so the project doesn't change.
3. A game for this computer is started for two seconds without a window. A web version is opened in a browser, also without
   a window, when Chromium, Chrome, Edge, Brave or Firefox is installed. Errors are reported, and `tried` is `true`.

For the web `data.picture` is what the browser showed after two seconds: look at it. `data.game` is the file to start. Without `--output` it is in `.bouldercat/export/<platform>` and replaces the one before it.

## What goes along

All scenes, scripts, pictures, sounds and other resources, and files that end in `.talk`, `.quests`, `.json`, `.txt`, `.csv` or `.cfg`, such
as the network of `train`. Anything else that the game reads itself has to be named: `--include '*.bin,levels/*'`. The folder `tests/`
stays behind.

## What takes the room

```json
{"sizes": {"engine": 32.4, "game": 4.608, "kinds": {"pictures": 4.321, "sounds": 0.286}, "largest": [
 {"file": "res://rock.png", "megabytes": 1.44, "before_import": 1.441, "size": "800x600"}]}}
```

All in megabytes, as it is in the finished game: a sound or picture that was imported can take more or less there than its own file.
`largest` has the ten files that take the most; an add-on counts as one. The engine takes the same in every game. Two warnings tell what can be smaller:

- `picture_larger_than_drawn`: every node that shows this picture draws it at half its size or smaller. It says how large is enough.
  Only for a `Sprite2D` in a scene, and not when a script uses the picture, a scale or the zoom of the camera.
- `sound_takes_much_room`: more than one megabyte for a `.wav`. Music belongs in an `.ogg` file.

## Name, icon and version

They come from `project.godot`. None of them is needed:

```ini
[application]

config/name="My game"
config/description="One line about it"
config/version="1.2.0"
config/icon="res://icon.png"
config/id="com.example.my_game"
```

Windows, macOS and Android show the name, the version and the icon, and a web page has the name as its title, the icon and the
description. A version has only numbers and dots. `config/id` is the name under which an Android phone and a Mac know the game.
Without it the id is made from the name. Choose your own before others get the game, and never change it: with another id a
phone sees another game.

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

## The game on an Android phone

```sh
./bouldercat export my_game --platform android             # makes an .apk
./bouldercat export my_game --platform android --install   # and plays it on the phone or emulator that is connected
```

It needs no Android Studio, no Java and no account. The `.apk` runs on phones and tablets with Android 7 or later. Send it to
somebody, or put it on a website: who opens it allows once that the browser or the mail program installs apps.

`--install` puts it on the phone, starts it, waits until it draws, plays for five seconds and closes it. Errors of the game are
in `problems`, `data.picture` is what was on the screen, and `data.drawn_with` is the graphics processor. This needs `adb`, which
is free: [Platform-Tools](https://developer.android.com/tools/releases/platform-tools). On the phone, turn on USB debugging and
allow this computer.

What a phone needs from a game, which the answer also tells when it is missing:

- Something for the fingers. A phone has no keys: `phone_no_touch`, and `docs/playing.md` to try it here with `touch`.
- The right way up: `window/handheld/orientation` under `[display]` is 1 for upright and 6 for both: `phone_orientation`.
- An icon: `no_icon`. It is fitted into the shapes that phones cut out of an icon.

Leave to use the network or to vibrate is asked for when a script or scene uses that.

**The key.** Every `.apk` is signed, and a phone takes an update only when it is signed with the same key as before. The key is
made the first time, and `data.key` tells where it is. Keep a copy, also when this computer is thrown away after the work, and
don't put it in a repository: `--key ~/keys/my_game.pem` uses a key from elsewhere, or makes it there. An update also needs a
higher `config/version`.

The Play Store takes another kind of file, `.aab`, and asks for a paid account. That isn't made here.

## Good to know

- The first export for a platform downloads the engine for it, checked by checksum: 10 to 40 MB, 119 MB for macOS or 103 MB for
  Android.
- `data.engine` tells which engine is in the game. It is `bouldercat` when you work with Bouldercat Engine and there is a
  [ready-made one](engine/releasing.md) for that platform. Otherwise it is the official `godot`, without our changes for speed.
- A finished game doesn't check scripts while they run. A call on null that `run` reports as an error can end the game.
- The start without a window finds errors in scripts, not mistakes in what is drawn. A game for Windows can't be tried on
  Linux, nor the other way round: try it there.
- `BOULDERCAT_BROWSER` is the path of the browser to use. When it is empty, no browser is used. Nothing is ever downloaded for
  this. Without a browser `tried` is `false`.
- Letters that aren't in the font of the game are empty boxes on the web. `shot`, `play` and `test` warn for that:
  `layout_missing_letters`.
- Godot has the MIT license: put its license text with the game, or on a page with credits. With Bouldercat Engine on Windows
  add the one of mimalloc. Both are in the folder `licenses/`.
- Windows can warn about a program without a signature. This one has none.
- There is no export for iPhones: Apple allows that only from a Mac with its own programs.
