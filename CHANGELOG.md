# Changelog

## Unreleased

Finding out what is wrong:

- `why` answers what no error message tells: why a node can't be seen, clicked or heard, why its script doesn't run, and why two things
  never touch. It asks the running game, and gives the repair: `docs/debugging.md`.
- `debug --changes Player:health` tells which line changes a value and who called that, or which animation, tween or physics did it. With
  `"Player:health < 1"` for the moment at which that begins, and with `Enemy` for who removes a node: `docs/debugging.md`.
- `debug --watch Player:velocity.y` shows how values go in time, as a small table.
- An error in a script says what was probably meant: `Did you mean move_and_slide?`, `append()` instead of `push()`, or how a line of C#,
  Python or JavaScript goes in GDScript. A name of Unity or Unreal gives the one to use here, in `check`, `run` and `api`.
- An error in a script tells what the variables held at that moment and who called the function, and a failed check in a
  test does too: `docs/problems.md`.
- `check --fix` repairs what can only have been meant in one way: typing errors, files that were moved, and lines of Godot 3, Python, C# or
  JavaScript. It checks after each repair and takes back what didn't help: `docs/writing-games.md`.
- `check` finds `foe.hrut(3)` also when the compiler can't know what `foe` is: `script_unknown_member`.
- `check` tells which texts a language lacks, which no language has, and which are filled in before they are translated. Also when `%d`
  got lost in a translation: `docs/complete-games.md`.
- `check` warns for functions that look like one the engine calls and are not, such as `Update()` and `_phisics_process()`:
  `script_never_called`.
- `check` finds `res://Main.gd` for a file that is called `main.gd` on Windows and a Mac too, where it works until the game is exported:
  `scene_file_capitals`.
- `check` warns when an area, a body or a ray can never notice anything, because nothing is on a layer it looks at: `scene_never_touches`.
- `check` warns when a picture in 3D flickers far away, because nobody opened it in the editor: `texture_flickers`.
- `check` passes on what the compiler doubts in a script, such as a line that does nothing or a variable that is never used:
  `docs/writing-games.md`.
- `test --coverage` tells which functions no test ever calls, and which lines never ran, with the condition that never held:
  `docs/testing.md`.
- `run --seconds 10` and longer tells which nodes and objects a game keeps making and never frees: `never_freed`.
- `bench --profile` finds the functions of scripts and the passes of the graphics card that take the most time:
  `docs/measuring.md`.

Understanding and changing a game:

- `outline` tells a whole game in few words, or everything in one script, and `find` where a function, signal, node, input action or file is
  made and who uses it: `docs/writing-games.md`.
- `rename` gives a function, variable, signal, constant or enum another name in every script, scene and animation, or nowhere:
  `docs/writing-games.md`.
- `format` gives all scripts the style of the Godot guide, and they do exactly the same afterwards: `docs/writing-games.md`.
- `check --unused` lists the files that nothing in the game leads to: `docs/writing-games.md`.
- `scene` copies a node with everything below it: `{"copy": "Enemy", "name": "Enemy2"}`.
- `docs` understands a question: `docs how do I save a game` finds the page about saving, also in other words.
- `api MoveAndSlide` finds `move_and_slide()`.
- MCP: `sound`, `texture`, `model`, `rename`, `format` and `unused` through the tool `more`, and the documentation as resources.
- Games in C#: `setup --dotnet` gets the .NET version of Godot, and every command works. `check` compiles and gives the mistakes with file
  and line, and compares scenes with scripts in C# too. `export` makes them for Windows, Linux and macOS: `docs/csharp.md`.
- A page for who comes from Unity: `docs/unity.md`, and one that makes a first game, from nothing to a web page: `docs/first-game.md`.

Making what a game needs, without the internet:

- `texture` makes materials for a game without the internet: 28 kinds such as brick, grass, planks and lava, in their real size and
  without a seam, or as small tiles for a 2D game. A recipe of your own gives any other: `docs/materials.md`.
  With `--ground` it makes one material for `BcTerrain` and `BcCaves` in which grass, rock, snow and dirt go over into each other.
- `model` makes 3D things without the internet: 40 kinds such as trees, rocks, crates and a house to walk into, or your own from a
  list of parts. Each is a scene with its shapes for the physics, fewer triangles far away and leaves that move in the wind:
  `docs/models.md`.
- `model` also makes people and animals with bones: `person`, `knight`, `robot`, `zombie`, `dog`, `cat`, `horse`, `bird`, `fish`,
  `spider` and `slime`. They walk, run, jump, attack and more. Below a `CharacterBody3D` the new `BcBody` plays the right clip by itself.
  With `{"make": "person", ...}` a recipe adds a hat or a dance to one of them, and `--clip` shows a movement in one picture.
- `sound` makes sounds and music for a game without the internet: 33 kinds from a jump to rain, and eight moods of music that go
  round without a seam. And it tells in words how a sound sounds, for agents that can't hear: `docs/sound.md`.
- `shot --scene` shows a scene without a camera, such as one enemy or one model, from all sides.

A finished game:

- `export --platform android` makes an `.apk` without Android Studio, Java or an account, from any computer. `--install` plays it
  on a phone or emulator and tells what happened: `docs/export.md`.
- `export` tells what takes the room: the engine, each kind of file and the ten largest ones, and warns about a picture or sound that could be much
  smaller: `docs/export.md`.
- A finished game shows its own name, version, icon and description, taken from `project.godot`.
- `setup` and `export` can use Bouldercat Engine ready-made, for Windows and Linux. `setup --official` takes the official Godot.
  `export` tells which engine is in the game: `docs/engine/releasing.md`.

Building blocks:

- `BcPaths`: enemies find their way through an open world, over hills, around trees and houses, over bridges and through caves, and it
  follows what is built, broken and dug. After `load_now()` the ways are there at once: `docs/open-worlds.md`.
- `BcQuests`: what the player has to do, from a text file: goals, steps, rewards, together with conversations, the inventory and saved
  games. `check` finds goals that can't be reached: `docs/gameplay.md`.
- `BcInventory`: what somebody carries, in slots and stacks, with moving, splitting, trading and a weight limit:
  `docs/gameplay.md`.
- `BcWorld2D`: a 2D world without an end, with tiles by a rule, edges, digging and things in cells: `docs/open-worlds.md`.
- `BcSky2D`: sky, time of day, rain, snow, fog and lightning for 2D games, dry under roofs: `docs/open-worlds.md`.
- `BcSpot` and `BcSearch`: places that characters can use, and finding the best place for something, now also in 2D:
  `docs/gameplay.md`.

Also new:

- Template `complete`: a start menu, settings that are kept, other keys and buttons, a pause, saving, an end and credits, in
  English and Dutch, around a small example: `docs/complete-games.md`.
- `touch` in a step of `play`, and in MCP: fingers that tap, swipe and pinch. `--touch` tells the game that there is a touch screen.
- `shot`, `play` and `test` warn about letters that the font doesn't have: those become empty boxes in a browser.
- `setup` works on a Mac and on Linux with an ARM processor, and `export --platform macos` makes a game for the Mac:
  `docs/export.md`.
- `export --platform web` opens the finished game in a browser without a window, when one is installed. It reports the errors
  and gives a picture: `docs/export.md`.
- Repaired: `bench --baseline` could call a small game `heavier` because the graphics card was behind for a moment.
- On Windows Godot now and then ends before it has begun, on a busy computer. The tools try again, or say so.
- Repaired: `shot` and `play` waited for ever, or gave the picture of another moment, when the window of the game was minimized, or on a
  Mac when another window was in front of it.
- Repaired: when another window came to the front, everything that `play`, `shot` or a test held was let go. It stays held now.
- Repaired: `shot` with a step that has `until` and no `frames` gave an error of our own script when it wasn't reached.
- Repaired: on a Mac a command that was stopped halfway could end with `system_error`, because its game had just ended.

Engine:

- Repaired: with SSAO or SSIL the last row or column of the picture stayed dark at some sizes, such as 1920 wide or 960 high.
  Godot has this too. It showed most with DLSS or FSR in the Quality mode.
- `view_test` and `free_lamps`: less work for the processor in worlds with many objects and moving lamps, with the same picture.
- The lines about shaders in the log only come with `BOULDERCAT_SHADER_LOG=1`. Some of them always came.
- `build` can make the engine for Windows on Linux, and with link-time optimization.
- Frame generation of AMD: an extra frame between every two real ones, for cards that use FSR. Off until a script turns it on, and
  not yet tried on a real graphics card: `docs/engine/upscalers.md`.
- Ray tracing for reflections, bounced light and dark corners, with the hardware of the graphics card. Off by default, and not yet
  tried on a real graphics card: `docs/engine/rays.md`.
- DLSS Ray Reconstruction: NVIDIA smooths the rays. Off by default, and not yet tried on a real graphics card:
  `docs/engine/nvidia.md`.
- Triangle clusters, the idea of Nanite: heavy meshes are split into groups of triangles, and the graphics card skips the hidden
  ones and draws far ones coarser. Off by default, and not yet tried on a real graphics card: `docs/engine/clusters.md`.
- Repaired: a changed mesh or buffer could be read before it was written, when Godot changed the order of its commands.
- Repaired: an `AudioStreamWAV` with `loop_end` at the number of its frames, or beyond, ticked each time it went round, because Godot read
  beyond the end of the sound.
- On NVIDIA cards SSAO, SSIL, SSR and contact shadows can be worked out while the sun shadows are drawn, with the same picture.
  Off by default, and not yet tried on a real graphics card. Switch `compute_queue`: `docs/engine/overview.md`.
- Anti-Lag 2 of AMD, for a shorter time between the mouse and the picture. Off by default, needs no files, and not yet tried on
  a real graphics card: `docs/engine/upscalers.md`.
- `graphics` turns on DLSS, FSR, XeSS, extra frames, Reflex, Anti-Lag 2 and ray tracing by command, and tells what really runs on this
  computer, and why not: `docs/graphics.md`. The choices are project settings, so a game needs no script for them.
- `BouldercatDLSS.get_framegen_reason()` tells why no extra frames are made.
- `tests/measure/measure.py` measures the engine on a real graphics card: `docs/measuring.md`.

Added for games with several players:

- Template `multiplayer`: up to eight cats, players or bots, on an island that sinks piece by piece: `docs/multiplayer.md`.
- `play --players 3 --ping 80 --loss 1`: several games of one project play together over a network that is made by the command,
  the same way each time. A step tells what each player does, who comes or leaves, and what must be the same for all. `fuzz
  --players 3` looks for what differs by itself. Such games can be kept as a test: `docs/multiplayer.md`.
- `BcNet` hosts and joins, also with browsers, and gives all players the same time. `BcSync` keeps things the same: your own game
  moves you at once, the server corrects without a jolt, others move evenly on a bad line, a shot that hit on the screen hits,
  and a changed game can't run faster: `docs/multiplayer.md`.

Added for every agent:

- The MCP server tells how far a long tool is, when the program asks for it, runs several tools at the same time, and can cancel
  one: `docs/mcp.md`. In a terminal, long commands show how far they are.

Added for agents that have nobody who draws:

- `sprite` makes pixel art that moves: 31 kinds of people, animals and monsters and 33 things, from the side, from above or from a
  corner, as a scene to put in a game. Change one with a recipe, build your own from parts, or draw it in text. `--read` gives a
  picture back as text: `docs/sprites.md`.

Added for agents, to know whether a game is good:

- `ready`: one command that tells whether a game is finished. It checks, tests, plays to the end and at random, looks at three
  sizes of the window, listens, measures, tries what a player expects, and gives one list with the worst first:
  `docs/finished.md`.
- `agent_play()`: what a player would hold now. With it a game plays itself, in `play`, `test` and `fuzz`, as well as you like:
  `{"bot": 0.7}` reacts too late now and then. All templates have it: `docs/playing.md`.
- `tune` tries other numbers in a game: it plays itself many times with each, as a good and as a less good player, and tells how
  often it was won, how long it took, and what else came out: `docs/tuning.md`. `measure` in a step of `play` tells the least and
  the most of a number, such as how high a jump goes.
- `same` plays an earlier commit and the game as it is now with the same input, and tells the first difference: for cleaning up
  code, where nothing may change for the player. See `docs/testing.md`.
- `run --sound` and `play --sound` tell in words how a game sounds: how loud, which sounds began and when, and what is too
  loud, silent, drowned by the rest, cut off or played twice. No sound card is needed: `docs/playing.md`.
- `shot --until '{"score": 3}'` makes the picture when that happens, and `shot --steps` plays first. Without a graphics card
  `shot` and `play` only draw the frames that a picture needs: `docs/playing.md`.
- `fuzz` goes on from the furthest places it knows, in four games next to each other, so it also finds what is wrong further on.

Repaired in the tools:

- `check` on a new copy of a game with translations in a `.csv` file no longer says that they are missing: the import makes them.
- `fuzz` plays four games next to each other, and no longer tells that they want the same network port.
- `play`, `fuzz` and learning: a reset also ends a pause. Before, everything after it was played in a game that stood still.

Repaired in the engine:

- Release template: a script that uses an object that is null, freed or of the wrong class no longer crashes the game or changes
  another object. The same goes for a value that can't be converted, and a place outside a typed array. The step is skipped,
  the script gets an empty value of the right type, and each place gives one error with the function. The variable
  `BOULDERCAT_SCRIPT_CHECK` is gone, because freed objects are now always recognized.
- Loading: a file that a task loaded could be read a second time after `load()` had returned. If the game wrote to that file then,
  this gave an error, and now and then a crash while quitting.
- Release template: `while x: await get_tree().process_frame` in a node that has left the tree stops the script. It froze the game.

## 0.2.0 (2026-12-29)

First version, experimental.

- Engine: Godot 4.8 with changes for shadows, MultiMesh, shaders, motion, processors and NVIDIA RTX. See
  `docs/engine/overview.md`.
- `./bouldercat`: doctor, setup, build, new, check, run, test, shot, bench, play, train, features, docs and mcp.
- Templates: 2d, platformer, racing, shooter, 3d, world and balance.
- A game made with `new` starts with the logo of Bouldercat, also on the official Godot. See `docs/writing-games.md`.

- An example, `examples/downhill`: a finished game made by an agent, with a script that plays it. It can be played on the website.
- An npm package, version 0.1.0: `npx bouldercat <command>`. See `docs/npm.md`.

- Template `platformer`: a game from the side with jumping that feels good, enemies, coins, lanterns and a finish. Its level is
  text in a script, and `agent_state()` gives the part around the player as text too: `docs/platform-games.md`.
- Template `racing`: three laps around an island against five rivals, with slides that give a boost, from the afternoon into the
  night. Its track is a list of places: `docs/racing-games.md`.
- Template `shooter`: five waves of robots on the roofs of a city, seen through your own eyes, with three weapons. Its map is
  letters in a script, and a test wins it with the numbers of `agent_state()` alone: `docs/shooters.md`.

Added for finding mistakes:

- `agent_rules()`: what must hold in every frame of a game, checked by `run`, `test`, `shot`, `play` and `fuzz`: `docs/testing.md`.
- `fuzz` plays a game at random, makes the way to each mistake as short as possible, and keeps it as a test.
- `test --seeds 20` runs every test with that many seeds and tells which ones fail. `test --junit report.xml` writes a report
  that GitHub and other CI programs can read. A problem names the test it belongs to, and every test begins with the seed
  anew: `docs/testing.md`.

- `debug` stops a game at a line, a function or a script error, and tells what every variable is there and who called it.
  `--when` waits for a condition, and `--trace` shows what each next line changes: `docs/debugging.md`.

Added for learning:

- `train` writes the network after every generation, `--continue` goes on from it, and `--limit` stops after some seconds:
  `docs/neural-networks.md`.

Added for every agent:

- `connect` makes a game known to Claude Code, Codex, Cursor, VS Code, Copilot CLI, Gemini CLI, Antigravity, opencode, Kilo Code,
  Qwen Code, Crush, Kiro and Zed: `docs/mcp.md`.
- A `Dockerfile` with everything in it, for games and agents you don't trust: no network, no root, only your folder:
  `docs/container.md`.
- `train` and `task` are MCP tools too: `docs/mcp.md`.
- A game made with `new` has an `AGENTS.md` that says in a few lines how to work on it.

Added for writing:

- `move` moves or renames a file or folder of a game, and repairs every path that leads to it: `docs/writing-games.md`.

- The templates can also be played with the arrow keys and a gamepad.

Added for seeing:

- `shot --describe`, and `"describe": true` in `play`: which nodes can be seen, where, how large and in which color, how the
  light is, and what would make it look better. `shot --baseline`: what changed since an earlier picture, and which node
  that was: `docs/playing.md`.
- `shot` and `play` warn about texts that are hard to read: too little contrast, or letters that are too small.
- `shot --size 1280x720,390x844` looks at several sizes of the window and tells in which one something is wrong.
- `--shapes` draws the collision shapes in pictures, with a color for what moves, stands still or only notices.
- An observation of `play` lists the animations that run, and how far they are.
- MCP: `timeout`, `size`, `image_width` and `shapes`.

Added for every computer:

- `addons/bouldercat/adapt.gd` fits a 3D game to the processor and graphics card of the player: `docs/every-computer.md`.
- `bench` tells whether the processor or the graphics card is the slow one. `bench --adapt` measures with adapting on.
- `bench` lists the frames that stuttered with what came in them, warns for shaders that are built while playing, and knows limits
  with `--most`. `--counts` gives the same numbers on every computer, for pull requests: `docs/measuring.md`.
- `train` runs each game with a Python process of its own, and by default one per processor thread. On 4 threads the
  `balance` example took 9 seconds instead of 16, for 8 generations.
- Engine: FSR 4.1 of AMD and XeSS 3 of Intel on Windows, next to DLSS. The card decides which one: `docs/engine/upscalers.md`.
- Engine: the automatic choice of DLSS follows `scaling_3d_scale` of the project, so adapting works with it.

Added for large games:

- `BcTerrain`, `BcScatter` and `BcWorld`: endless ground, forests by rules, and a world in cells. Template `world`:
  `docs/open-worlds.md`.
- `BcBreakable`, `BcAbilities` and `BcStateTree`: things that break, abilities with effects, and behavior: `docs/gameplay.md`.
- `BcWater` and `BcFloater`: a sea with waves on which things float. `BcCrowd`: thousands of figures that walk around walls and
  each other: `docs/open-worlds.md`.
- `BcCaves`: caves and overhangs in a part of the ground, in which can be dug: `docs/open-worlds.md`.
- `BcSpot` and `BcSearch`: places that characters can use, and finding the best place for something: `docs/gameplay.md`.
- `BcCrowd.dress()`: a crowd of models with a skeleton, simpler far away. Its colors are now right in the Compatibility renderer.
- `BcFlow`: water that runs down hills, fills hollows and breaks through dams: `docs/open-worlds.md`.
- `BcMotion`: characters that move with recorded clips, without a state machine: `docs/gameplay.md`.
- `BcCamera2D` and `BcCamera3D`: follow smoothly, look ahead, stay out of walls and shake: `docs/gameplay.md`.
- `BcTalk`: conversations with choices from a text file, looked over by `check`: `docs/gameplay.md`.
- `BcSave`: saves a whole game and loads it again, with what was made and taken away: `docs/gameplay.md`. Cells of a `BcWorld`
  stay as they were left.
- `BcBvh` reads recorded movements from `.bvh` files. `BcMotion`, tried with 11 minutes of them: feet that stand stay in their
  place, no more jolts between clips, clips play up to 1.2 times as fast to reach a speed, and looking for a moment is faster.
- `BcSky`: a sky with sun, moon, stars, clouds, fog, rain, snow and lightning, and a time of day. The ground gets wet and white,
  and it stays dry under a roof: `docs/open-worlds.md`. The `world` template uses it.
- `BcRoad`: roads along a list of places, over hills and across each other. The ground becomes flat along them and trees stay
  away. With a depth it is the bed of a river: `docs/open-worlds.md`.
- A game can have classes of its own called `Cell`, `Map`, `Block`, `Piece` or `View`. With one of these names a script of the
  add-on didn't load anymore.
- `BcSky` no longer uses ambient occlusion in the Compatibility renderer, where it drew stripes at a lower resolution.
- `BcTerrain` begins faster when it follows many things.
- `BcLook`: draws the whole game in one style, in 2D and 3D: film, black and white, cartoon, comic, ink, paint, pixels or an old
  television, with lines around things and a palette of your own: `docs/looks.md`. Under L in the templates `racing` and `shooter`.
- What to use for each function of Unreal Engine 5, and what is missing: `docs/unreal.md`.

Working on Bouldercat itself:

- The tests also run on Python 3.10, and on macOS as far as they need no engine. Made by techkayacodes, the first contribution
  from outside.

Making games:

- `tree` shows the nodes of a scene in a few lines, and `scene` changes a scene: add, set, move, remove and connect, all or
  nothing. `input` lists and writes input actions. See `docs/writing-games.md`.
- `check` warns about paths of nodes, names of input actions and files in scripts that lead nowhere, and about nodes that have
  nothing to show or play.
- Some fifty messages of the engine come with what to do about them, and 189 names of Godot 3 with what they are called now.
  `docs/problems.md` explains every problem code.

Playing and testing:

- `play` controls a game with a gamepad, types texts, turns the mouse wheel and double-clicks.
- `play` tells which sounds began, and with `"changes": true` only what is new, different or gone.
- Tests: `t.until()` waits for something, `t.step()` takes the same input as `play`, `t.near()` compares vectors, colors and
  lists, and `before_each` and `after_each` run around every test.
- A step of `play` can last `until` something holds, and `expect` checks the game.
- `save` keeps a game that was played as a test, after playing it again to see that it goes the same way.
- Five harder tasks for agents: `conveyor_belts`, `save_anywhere`, `player_complaints`, `too_slow` and `looks_right`. See
  `docs/tasks.md`.
- `task run --tries 5` does every task several times and tells how often it was solved, with the time, the commands and the
  tokens. A run that was stopped goes on. `task results` puts results next to each other.
- `strip` in a step of `play`, and `shot --strip`, put several moments in one picture.
- `shot`, `"layout": true` in `play` and `t.layout()` in tests find texts and buttons that are off screen, cut off,
  covered or over each other.

Repaired after a new agent built a game with only this repository:

- `t.frames(count, actions)` holds the actions in every frame. They were released before the last one, so with a count of 1
  `_physics_process` never saw them held.
- `check` and `test` work in the sandbox of an agent on Windows. There they had no access to their own temporary folder and
  the user folder of Godot, and a remark about certificates counted as an error.
- `task run` finds an agent that is a `.cmd` on Windows, and no longer shows the agent where the tests of the tasks are.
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

Repaired in the engine, later:

- Quitting at once on Windows no longer crashes now and then, while NVIDIA's files were still being loaded.
- Drawing no longer waits while a loading thread copies a large picture or model. The switch is `large_uploads`.
- A crash now and then after `--import`, when the editor closed while it was still reading the class reference.
- Release template: whatever a script asks of a null object with a static type gives an empty value of the right type, typed
  arrays and dictionaries included, and an error with the line. It could give an old value, or crash a line later. An object
  that was freed is only recognized with
  `BOULDERCAT_SCRIPT_CHECK=1`.
- A game hung when the camera was so far away that `GPUParticlesCollisionHeightField3D` could not follow it in small steps.
- A surface of a mesh that needs more than 2 GiB gives an error, and the game goes on. It crashed.
- A game no longer hangs when a script on the main thread waits for a thread or task that itself needs the main thread, such as one
  that reads a mesh back or loads a material. A loop that only looks at a variable of your own still hangs.
- `load()` with `CACHE_MODE_IGNORE` in a task gave nothing back, without an error, while the same file was being loaded elsewhere.
- A resource that was loaded in a task could stay in memory after nobody used it any more.
- `build` says what to do when the Python package `zstandard` is missing.

Repaired in the tools:

- `bench` also turns off the frame limit that comes with DLSS. `limited_by` is empty when something else than the processor
  or the graphics card holds the game back.
- On Windows `build` works in a clone that Git made with other line ends, and with llvm-mingw. Templates accept `--path`.
- A game that keeps printing in an endless loop is stopped after `--timeout`. Before, the command never ended.
- When a command is stopped, with Ctrl+C or by another program, the game stops too. Before, it went on in the background.
- MCP: a value of the wrong kind gives an answer that says what it should be, and `play_step` takes strengths of actions.
- When two nodes give the same name in `agent_state()`, `play` warns about it. One of them got lost in silence.
- `play --stdio` ends after `quit`. With MCP a game that has ended no longer counts as one that runs.
- A wrong value in a step, such as `"limit": null`, is an error. Before, `play` waited until the timeout.
- New classes, pictures and sounds are imported by every command, not only by `check`.
- A test with a script error counts as failed. Input in tests reaches `_input()`. A test no longer passes on a pause or a
  changed `Engine.time_scale` to the next one.
- A game that quits by itself is told apart from an engine that crashed.
- `texts` leaves out what is on a hidden `CanvasLayer` or `Window`.
- `play` can hold a mouse button: `"mouse": {"hold": "left"}`.
- No network, a wrong engine, an unknown switch, an unreadable baseline: each gives an answer in JSON instead of a Python error.
