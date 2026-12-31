<p align="center"><a href="https://laaielichter.github.io/bouldercat-engine/"><img src="https://laaielichter.github.io/bouldercat-engine/img/social.png" alt="Bouldercat Engine: a game engine made for AI agents. A cat's head balances a pole."></a></p>

<h1 align="center">Bouldercat Engine</h1>

<p align="center">The free game engine made for AI and coding agents. One command, answers in JSON, no editor to click in.<br>Based on Godot 4.8, with support for DLSS, FSR and XeSS built in. For every model.</p>

<p align="center">
<a href="https://github.com/laaielichter/bouldercat-engine/actions/workflows/ci.yml"><img src="https://github.com/laaielichter/bouldercat-engine/actions/workflows/ci.yml/badge.svg?branch=main" alt="Tests"></a>
<a href="https://www.npmjs.com/package/bouldercat"><img src="https://img.shields.io/npm/v/bouldercat?label=npm&color=d9572b" alt="Version on npm"></a>
<a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-d9572b" alt="MIT license"></a>
<a href="docs/mcp.md"><img src="https://img.shields.io/badge/MCP-server-d9572b" alt="MCP server"></a>
<a href="docs/engine/overview.md"><img src="https://img.shields.io/badge/based%20on-Godot%204.8-d9572b" alt="Based on Godot 4.8"></a>
</p>

<p align="center"><a href="#try-it"><b>Try it</b></a> · <a href="#why-an-engine-for-agents">What an agent can do</a> · <a href="#the-engine">The engine</a> · <a href="AGENTS.md">For agents</a> · <a href="https://laaielichter.github.io/bouldercat-engine/">Website</a> · <a href="#join-in">Join in</a></p>

![An agent walks to the light in seven pictures. Each shows the step it sent and the state the game answered.](https://laaielichter.github.io/bouldercat-engine/img/play.gif)

*A real session: the agent sends a step, the game answers with its state, a reward and a picture, and then waits.*

## Try it

You need Python 3.10 or newer. With Node.js:

```sh
npx bouldercat setup                        # the engine, checked by checksum
npx bouldercat new my_game --template 3d    # or 2d, platformer, racing, shooter, multiplayer, complete, world, balance
npx bouldercat test my_game
```

Or with Git, and `./bouldercat` instead of `npx bouldercat` (on Windows `py bouldercat`):

```sh
git clone https://github.com/laaielichter/bouldercat-engine
cd bouldercat-engine
./bouldercat setup
```

Then tell your agent: *read AGENTS.md and make a game*. Or give it the tools through MCP, in the program you use:

```sh
npx bouldercat connect my_game              # lists the programs it knows
npx bouldercat connect my_game claude codex # writes the file that each of them reads
```

[About MCP](docs/mcp.md) · [About the npm package](docs/npm.md) · [In a container](docs/container.md)

> **Experimental.** There are no ready-made downloads of the engine itself yet, and speed hasn't been measured on ordinary
> computers. What was tested, and how, is [below](#what-was-tested).

## Why an engine for agents

- **An agent can't see a red line in an editor.** `check` gives every error with file, line and a hint, also the mistakes in
  scenes that Godot passes over in silence.
- **A model thinks slower than a game runs.** With `play` the game stands still until the next step, so a slow model can play
  a fast game.
- **Not every model can see.** `shot --describe` says in words which nodes are visible, where, how large and in which color,
  and `shot --baseline` which node changed since an earlier picture.
- **"It should work now" is not a test.** The agent looks at pictures, plays its own game, and keeps a game that went well as
  a test.
- **Nobody tests what they didn't think of.** `fuzz` plays at random and turns each mistake into a test of a few steps, and
  `agent_rules()` says what must hold in every frame.
- **"Why is it null?" needs more than a log.** `debug --changes Player:health` finds the line that changes a value and who
  called it. `debug` also stops at any line, tells what every variable is there, and shows what each next line changes. [See it below](#why-does-this-enemy-never-die).
- **Nothing happens, and there is no error.** `why my_game Coin touches Player` asks the running game and answers with the reason and the
  repair: hidden, behind something, another collision layer, a signal that nobody listens to. [How](docs/debugging.md)
- **A game that plays itself is tested to its last level.** One function, `agent_play()`, says what a player would do now. `fuzz`,
  `test` and `play` use it, also as a player who reacts too late. All templates have it.
- **An agent can't feel whether a jump is right.** `tune` plays the game with other numbers in it, well and less well, and tells
  what came out: how often it was won, how long it took, how often somebody fell.
- **An agent has nobody who draws.** `sprite` makes a hero, a cat or a chest in pixels that walks, fights or opens, ready to put
  in a scene. And it gives a picture back as text, for a model that can't see. [See them below](#characters-without-an-artist).
- **Cleaning up code breaks things nobody sees.** `same` plays the last commit and your version with the same input, and tells
  what differs first, such as a jump that no longer counts just after an edge.
- **An agent can't be two players at once.** `play --players 3` runs three games that play together over a network with delay
  and loss, and tells what each player sees and where they differ.
- **You are not tied to anyone.** A plain command line, plain text files and open standards. No account, and nothing is sent
  anywhere.

## Why does this enemy never die?

Every script loads and there is no error. So the agent stops the game at the moment that matters:

```sh
./bouldercat debug my_game --at enemy.gd:hurt --when 'health == 1' --trace 4
```

| Line | | What it changed |
|---|---|---|
| 12 | `var left := health - amount` | `left` = -1 |
| **13** | **`health = clampi(left, 1, 3)`** | **nothing: `health` stays 1** |
| 14 | `if health == 0:` | not true, so the function is done |

Line 13 never lets the health drop below 1. The answer also has every variable and who called the function. [More](docs/debugging.md)

## The engine

Bouldercat Engine is Godot 4.8 with changes that official Godot doesn't have. Projects of Godot 4.8 open unchanged. `build` makes it from
source; the commands on this page also work with the official Godot, which `setup` downloads where ours
isn't [ready-made](docs/engine/releasing.md) yet.

| | What is built in |
|---|---|
| NVIDIA RTX, on Windows | DLSS, DLAA, Frame Generation and Reflex. [How](docs/engine/nvidia.md) |
| AMD, on Windows | FSR 4.1, which falls back to FSR 3.1 on a card that can't run it, with its frame generation. [How](docs/engine/upscalers.md) |
| Intel, on Windows | XeSS 3. [How](docs/engine/upscalers.md) |
| Every card with Vulkan | What is hidden behind something else is skipped by the graphics card. Of large groups only what is on screen is drawn |
| Off until you turn it on | [Ray tracing](docs/engine/rays.md), DLSS Ray Reconstruction, [groups of triangles](docs/engine/clusters.md) as in Nanite, and Anti-Lag 2 of AMD. None has been tried on a real card yet |
| Every computer | Cheaper shadows of the sun, shaders that are built beside the game and remembered, shorter calls between scripts |
| Repairs | Errors of Godot 4.8, such as a hang when all worker threads wait |

The engine picks DLSS, FSR or XeSS by the card of the player. Their files have licenses of their own, so you download them yourself. None
of the three has been tried on a real card in this version yet.

**An agent can control all of it.** `features` lists every switch, with what it does to the picture. `bench --compare hidden` measures one
switch on and off, and `graphics` turns on DLSS, FSR, XeSS or ray tracing in a game and tells [what really runs](docs/graphics.md).

[What is different](docs/engine/overview.md) · [Building](docs/engine/building.md) · [Changing it](docs/engine/changing.md)
· [Measuring](docs/measuring.md) · [Roadmap](docs/ROADMAP.md)

## For which agents

| Agent | How |
|---|---|
| Writes code | `check`, `run` and `test` report errors with file, line and a hint. [AGENTS.md](AGENTS.md) is one page. |
| Sees, hears and controls a game | `play`: the game stands still until the next step. Input in; state, reward and picture out, and how it sounds in words. A game that went well can be kept as a test. [More](docs/playing.md) |
| Learns | `Env` with `reset` and `step`, and `train`, which needs no packages. [More](docs/neural-networks.md) |
| Has a small context window | `outline` tells a whole game in few words, `find` where something is made and used, and `docs <words>` gives only the sections that fit. |
| Speaks MCP | `connect` sets it up; `mcp`: the same commands as tools. [More](docs/mcp.md) |

## Commands

| | |
|---|---|
| `doctor` | what is there and what is missing |
| `setup` | download the engine for Windows, Linux or a Mac: Bouldercat Engine where it is [ready-made](docs/engine/releasing.md), otherwise the official Godot 4.8; with `--dotnet` the version for [games in C#](docs/csharp.md) |
| `new` | make a project from one of nine templates: [games to start from](#games-to-start-from) |
| `check` | load every script, scene, shader and resource, and find what Godot leaves out of a scene in silence; with `--fix` it repairs what can only have been meant in one way, with `--unused` it lists the files that nothing uses |
| `format` | give all scripts one style, without changing what they do |
| `outline`, `find` | understand a game that somebody else made: all of it in few words, and where something is made and who uses it |
| `tree` | show the nodes of a scene in a few lines, or everything of one node |
| `scene` | add, change, move, remove and connect nodes: all changes happen or none |
| `input` | list and write input actions: keys, mouse and gamepad |
| `texture` | make materials such as brick, grass and metal, for 3D and as tiles for 2D, for agents that can't draw |
| `model` | make 3D things such as trees, crates and houses, and people and animals that walk, or build your own from parts |
| `sound` | make sounds and music, and tell in words how a sound sounds, for agents that can't hear |
| `move` | move or rename a file or folder, and repair every path that leads to it |
| `sprite` | draw characters, animals, monsters and things that move, as pixel art for a 2D game; from a kind, from parts, or from a drawing in text |
| `rename` | give a function, variable or signal another name, everywhere: in scripts, scenes and animations. The compiler says what belongs to it |
| `run` | run the game and report every error, and in a longer run what is never freed; with `--sound` tell in words how it sounds, and what is too loud, silent or cut off |
| `test` | run `test_*` functions and games that were kept as a test, with one seed or many, with what no test ever runs, and with a report for CI |
| `shot` | make pictures, at a time or when something happens, in one size of the window or several; tell in words what is in them, find what changed since an earlier one, and find texts and buttons that are off screen, cut off, covered or hard to read |
| `play` | control the game step by step, with keys, mouse, gamepad or fingers |
| `debug` | which line changes a value, how a value goes in time, and at any line or script error: every variable, who called it, and what the next lines change |
| `why` | why can't I see this node, click it or hear it, why does its script not run, or why do two things never touch. With the repair |
| `fuzz` | play at random to find mistakes, and keep the shortest way to each one as a test |
| `ready` | is this game finished? Everything in one go: check, tests, playing to the end, pictures, sound, speed, and what a player expects |
| `tune` | try other numbers in a game: it plays itself with each of them, and tells how hard and how long it gets |
| `same` | play an earlier version and this one with the same input, and tell the first difference |
| `export` | make a finished game for Windows, Linux, macOS, Android or a web page, and try it |
| `train` | let a small neural network learn to play |
| `bench` | measure frame times, tell whether the processor or the graphics card is the slow one, what made a frame stutter, which function of a script takes the time, and what got worse since an earlier measurement |
| `graphics` | turn on [DLSS, FSR, XeSS, extra frames or ray tracing](docs/graphics.md), and see what really runs, and why not |
| `docs` | search the documentation |
| `api` | look up classes and functions of Godot, offline |
| `task` | small jobs of making a game, with a score, to compare agents, models and people |
| `features` | list the switches of the engine |
| `connect` | make a game known to Claude Code, Codex, Cursor, VS Code, Gemini CLI, opencode and [seven others](docs/mcp.md) |
| `mcp` | start the MCP server |
| `build` | build Bouldercat Engine from source |
| `engine-save` | keep changes made to the engine |

## Building blocks, so an agent doesn't start from nothing

Every game made with `new` has building blocks that official Godot lacks: endless ground, roads over hills, caves you can dig in, forests by rules, a sea and flowing water,
crowds, enemies that find their way through all of it, a sky with weather and a time of day, and a world that is loaded in cells. The last two are there for 2D as well ([more](docs/open-worlds.md)); things that break, abilities, behavior, natural movement, conversations, cameras, and saving a whole game ([more](docs/gameplay.md)).

Coming from [Unreal Engine 5](docs/unreal.md) or [Unity](docs/unity.md): what to use here for each of its functions, and what is still
missing. Models often write names of those engines by mistake; `check` then says what it is called here.

![The same valley with pines and a lake at sunset, in a storm, in snow and at night, made by the world template](site/img/world.webp)

![A 2D world at sunset, in a storm, in snow and at night, drawn without a single file that somebody made](site/img/weather-2d.webp)

## Everything in the picture, without a shop

<img src="site/img/village.webp" alt="A village with two houses, a well, trees and high grass, in which people walk, a knight stands guard, a dog runs along and a horse goes by" width="560">

An agent can't draw, and free files from ten places rarely fit together. Here commands made all of it: `model` the houses, the trees,
the people and the horse, `texture` the ground, the walls and the roofs. `sound` makes what you would hear. People and animals have
bones and clips, and walk as fast as they go. It works without the internet, and what comes out is yours.
[Models](docs/models.md), [materials](docs/materials.md), [sounds and music](docs/sound.md)

## Characters without an artist

<img src="site/img/sprites.webp" alt="A knight, a wizard, a king, a cat, a goblin, a dragon, a chest full of gold and more move in a small world at sunset" width="720">

`sprite` draws 31 kinds of people, animals and monsters and 33 things, seen from the side, from above or from a corner. An agent can
change them, build its own from parts, or draw them in text, one sign for each point. It runs on your computer, without a service
or a model. [More](docs/sprites.md)

## A look of its own

<img src="site/img/looks-film.webp" alt="The same race goes on while it changes from a comic into pixels, ink, a cartoon, a painting, a black and white film, an old television and a color film" width="560">

One node, `BcLook`, draws a whole game in one style, in 2D and 3D: film, black and white, cartoon, comic, ink, paint, pixels or an old
television. With a palette of your own even parts from different places fit together. [More](docs/looks.md)

## Games for every computer

A 3D game made with `new` measures the processor and the graphics card of the player while it runs, and fits resolution and
shadows to the refresh rate of the screen. It works in the official Godot too. [More](docs/every-computer.md)

## Games to start from

These are examples, to begin with or to learn from. `new` makes each of them, with its tests.

<a href="https://laaielichter.github.io/bouldercat-engine/platformer/"><img src="site/img/platformer.webp" alt="An orange cat runs and jumps over gaps, spikes and purple creatures to a flag, before hills in the evening sun" width="560"></a>

`new my_game --template platformer` gives a [platform game](docs/platform-games.md) in which jumping already feels good, with a level that is
written as text. In the picture a test plays it to the end, from text alone. [Play it yourself](https://laaielichter.github.io/bouldercat-engine/platformer/).

<a href="https://laaielichter.github.io/bouldercat-engine/racing/"><img src="site/img/racing.webp" alt="A red car slides through hairpins on an island and passes its rivals, in the afternoon, at sunset and at night" width="560"></a>

`new my_game --template racing` gives a [race](docs/racing-games.md): three laps around an island against five rivals, from the afternoon
into the night. Its track is a list of places, and there is no model, picture or sound file in it. [Drive it yourself](https://laaielichter.github.io/bouldercat-engine/racing/).

<a href="https://laaielichter.github.io/bouldercat-engine/shooter/"><img src="site/img/shooter.webp" alt="Seen through the eyes of the player: robots are shot on the roofs of a city, in the evening and at night" width="560"></a>

`new my_game --template shooter` gives a [shooter](docs/shooters.md): five waves of robots on the roofs of a city, with three weapons.
Its map is letters in a script. In the picture a script plays, with numbers alone. [Play it yourself](https://laaielichter.github.io/bouldercat-engine/shooter/).

<a href="https://laaielichter.github.io/bouldercat-engine/multiplayer/"><img src="site/img/multiplayer.webp" alt="Eight cats push each other off a green island that sinks into the sea piece by piece, until one dry cat is left" width="560"></a>

`new my_game --template multiplayer` gives a [game for up to eight players](docs/multiplayer.md): an island sinks, and the last dry cat wins.
Your own cat moves at once, also when the server is far away, and `play --players 3` plays it with three players over a bad line.
[Play it yourself](https://laaielichter.github.io/bouldercat-engine/multiplayer/) against bots.

`complete` has [everything around a game](docs/complete-games.md): a start menu, settings that are kept, other keys, a pause,
saving, an end and credits, in two languages. The other templates are `2d`, `3d`, `world` and `balance`.

[Boulder, cat, downhill](https://laaielichter.github.io/bouldercat-engine/downhill/) is a whole game that Claude made with the commands on this page: every line, shape and
sound, without opening an editor. [The source](examples/downhill), with [a short script](examples/downhill/agent.py) that plays it.

## What was tested

| | |
|---|---|
| The commands, templates and examples in the documentation | by the tests in this repository, on Linux and Windows with the official Godot 4.8 |
| Mistakes in scenes | `check` on 134 official demo projects of Godot (373 scenes) reported three connections to functions that don't exist. All three are real, and there were no false reports |
| Names in scripts | the same 134 projects: two paths that lead to no node, both real, and no false reports. No wrong input actions |
| Changing scenes | 397 scenes of those projects are the same text again after renaming nodes and naming them back. In 60 of the projects `scene --dry-run` made five changes: 59 times the engine loads the result, and once the change was refused because it would break another scene |
| Finding out why | `debug` by tests on Linux and Windows, without a window |
| Connecting | the real Gemini CLI, opencode, Kilo Code and Qwen Code connect to the server, and Claude Code, Codex and Copilot CLI list it. Cursor, VS Code, Antigravity, Crush, Kiro and Zed only by their documentation |
| The container | with Docker on Linux: making, testing, looking, debugging and learning without a network, and not as root |
| Learning | the `balance` example learned in 33 seconds on 4 processor cores, then 20 of 20 new attempts succeeded |
| Adapting to the computer | the choices with made-up computers from fast to very slow, and in a real game on a processor that imitates a graphics card; not yet on real graphics cards |
| Open worlds, breaking, abilities and behavior | by tests: no holes in the ground while it loads, solid where it is drawn, the same world each time; pictures without a graphics card. Not on a real graphics card, so nothing is known about frame rates |
| Bouldercat Engine on Linux | builds; a test scene with 5,500 instances gives the same picture, bit for bit, with the speed switches on and off, while 14 instead of 80 million triangles are drawn (without a graphics card). A second scene, with much behind walls: the same picture, with about a third of the triangles skipped. The 1,452 tests of Godot itself pass, except one that needs the internet |
| Bouldercat Engine on Windows | builds, draws the test scenes under Wine, and gives the same results for scripts as Godot; DLSS, Frame Generation and Reflex only against a stand-in for NVIDIA's files, FSR and XeSS with the real files; none of these on a real card |
| Frame rate on real graphics cards | not published yet |
| A new agent with only this repository | Claude wrote a small game by hand that passed `check`, `run` and its tests at the first attempt, and trained a network to play it; what it stumbled over is repaired |
| Other models | gpt-6-astra solved the first eight [tasks](docs/tasks.md), one try each, in Codex on Windows: [results](results/README.md). Small local models are not tested yet |

## Join in

**You are welcome here, also when it is your first time.** Everything is open source, and work done with any model, or by hand, counts
the same. There are more than a hundred issues, from a few hours to a real puzzle, and we help you to get yours merged.

- Pick a [good first issue](https://github.com/laaielichter/bouldercat-engine/labels/good%20first%20issue), or choose by [level](CONTRIBUTING.md#find-something-you-like).
- Let your agent make a game with only this repository, and
  [tell us where it got stuck](https://github.com/laaielichter/bouldercat-engine/issues/12). Small local
  models haven't been tried yet.
- Measure on your own graphics card with `bench`. There are no published measurements yet.

[CONTRIBUTING.md](CONTRIBUTING.md) is one short page. Say which model did the work and what you tested.

## Safety

The tools open no port, send nothing, and use no shell. They do run the games you point them at, so use
[the container](docs/container.md) for projects you don't trust. [SECURITY.md](SECURITY.md) has the details.

## License

MIT, see [LICENSE](LICENSE). Bouldercat Engine is an independent project based on Godot Engine. It is not affiliated with
or endorsed by the Godot Foundation. [Third-party notices](THIRD_PARTY_NOTICES.md)
