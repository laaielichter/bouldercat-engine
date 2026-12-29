# Roadmap

What works is in `README.md`. This is what comes next, in this order. Nothing here is a promise.

## 1. Agents: control everything without clicking

- [x] One command line with answers in JSON, for making, checking, running, testing, looking at and measuring games
- [x] MCP server, and setting it up in the most used programs
- [x] Stopping at a line, with every variable and what the next lines change
- [x] Playing step by step with input, state and pictures
- [x] Keeping a game that was played as a test
- [x] Movement in one picture, and finding texts and buttons that can't be read or clicked
- [x] Mistakes in scenes that Godot passes over in silence are errors, with file and line
- [ ] A fresh agent of each kind builds a small game with only this repository; whatever it gets stuck on is repaired.
      Done with Claude, on Linux without a graphics card. gpt-6-astra did the tasks, not yet a game of its own.
- [x] Exporting a finished game with one command, for Windows, Linux and the web
- [ ] The same for macOS and Android
- [x] Changing scenes through commands, for models that make mistakes in `.tscn` files

## 2. Language models: short and right

- [x] `AGENTS.md`, `llms.txt`, and documentation in sections that can be searched
- [x] Every example in the documentation is loaded by a test
- [x] Looking up classes and methods of Godot 4.8 offline
- [x] Tasks with a score that any agent can do: `docs/tasks.md`
- [ ] A measurement of how well models do, small local ones too, with the results in this repository

## 3. Neural networks: in the game and learning from it

- [x] `Env` with `reset` and `step`, a trainer without packages, and small networks inside the game
- [ ] Many copies of a game in one process, for faster learning
- [ ] ONNX files in the game without .NET, first on the processor, then on the graphics card
- [ ] Trying Godot RL Agents and Godot Native RL with this engine before writing anything of our own

## 4. Large games

What Unreal Engine 5 has and Godot hasn't. The whole list is in `docs/unreal.md`.

- [x] Endless ground, forests by rules, a world that is loaded in cells: `docs/open-worlds.md`
- [x] Things that break, abilities and effects, behavior: `docs/gameplay.md`
- [x] Thousands of characters at once, also with a skeleton: `docs/open-worlds.md`
- [x] Water, with floating: `docs/open-worlds.md`
- [x] Water that flows, with dams and digging: `docs/open-worlds.md`
- [x] Motion matching: `docs/gameplay.md`
- [ ] Trying it with recorded movements
- [x] Places that characters can use, and finding the best one: `docs/gameplay.md`
- [x] Caves and overhangs, with digging: `docs/open-worlds.md`
- [x] Cameras that follow, look ahead, stay out of walls and shake: `docs/gameplay.md`
- [x] Conversations with choices: `docs/gameplay.md`
- [x] Saving and loading a whole game: `docs/gameplay.md`

## 5. The engine

- [ ] Measurements on ordinary computers, not only on the fastest
- [ ] Ready-made downloads for Windows and Linux
- [x] Skipping what is hidden behind something else, on the graphics card
- [x] The same for parts of one heavy mesh, with triangles in clusters as Nanite has them: `docs/engine/clusters.md`
- [ ] Measuring those on a real graphics card, and the same for the shadow maps
- [ ] Better indirect light than SDFGI
- [ ] Automatic guarding of speed with `bench --baseline`
