# Changelog

## Unreleased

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

Engine:

- Repaired: with SSAO or SSIL the last row or column of the picture stayed dark at some sizes, such as 1920 wide or 960 high.
  Godot has this too. It showed most with DLSS or FSR in the Quality mode.
- `view_test` and `free_lamps`: less work for the processor in worlds with many objects and moving lamps, with the same picture.
- Frame generation of AMD: an extra frame between every two real ones, for cards that use FSR. Off until a script turns it on, and
  not yet tried on a real graphics card: `docs/engine/upscalers.md`.
- Ray tracing for reflections, bounced light and dark corners, with the hardware of the graphics card. Off by default, and not yet
  tried on a real graphics card: `docs/engine/rays.md`.
- DLSS Ray Reconstruction: NVIDIA smooths the rays. Off by default, and not yet tried on a real graphics card:
  `docs/engine/nvidia.md`.
- Triangle clusters, the idea of Nanite: heavy meshes are split into groups of triangles, and the graphics card skips the hidden
  ones and draws far ones coarser. Off by default, and not yet tried on a real graphics card: `docs/engine/clusters.md`.
- Repaired: a changed mesh or buffer could be read before it was written, when Godot changed the order of its commands.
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
