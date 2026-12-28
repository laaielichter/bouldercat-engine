# Roadmap

What works is in `README.md`. This is what comes next, in this order. Nothing here is a promise.

## 1. Agents: control everything without clicking

- [x] One command line with answers in JSON, for making, checking, running, testing, looking at and measuring games
- [x] MCP server
- [x] Playing step by step with input, state and pictures
- [x] Keeping a game that was played as a test
- [x] Movement in one picture, and finding texts and buttons that can't be read or clicked
- [x] Mistakes in scenes that Godot passes over in silence are errors, with file and line
- [ ] A fresh agent of each kind builds a small game with only this repository; whatever it gets stuck on is repaired.
      Done with Claude, on Linux without a graphics card.
- [x] Exporting a finished game with one command, for Windows, Linux and the web
- [ ] The same for macOS and Android
- [ ] Changing scenes through commands, for models that make mistakes in `.tscn` files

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

## 4. The engine

- [ ] Measurements on ordinary computers, not only on the fastest
- [ ] Ready-made downloads for Windows and Linux
- [x] Skipping what is hidden behind something else, on the graphics card
- [ ] The same for the shadow maps, and for parts of one heavy mesh
- [ ] Automatic guarding of speed with `bench --baseline`
