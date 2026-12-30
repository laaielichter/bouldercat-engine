# Security

## Report a vulnerability

Report it privately through
[GitHub security advisories](https://github.com/laaielichter/bouldercat-engine/security/advisories/new). Please don't open a
public issue for it. Only the newest version is supported.

A problem in Godot itself belongs with [Godot](https://godotengine.org/security/). If you aren't sure, report it here.

## What the tools do on your computer

- **They run games.** `check`, `run`, `test`, `shot`, `bench`, `play`, `debug`, `train`, `task` and `export` run the scripts of a
  project with your rights. Treat a project of somebody you don't trust like any other program: use
  [the container](docs/container.md), which has no network, or a virtual machine.
- **No shell.** The tools start only the engine, Git, SCons, xvfb and a browser, each with a list of arguments. Text from a project, a
  game or an agent never becomes part of a shell command.
- **The network** is used by `setup` (Godot from GitHub), `build` (Godot, mimalloc, headers of Streamline) and the first
  `export` for each platform (the engine that goes into the game, from the release of Godot on GitHub). Nothing else in the
  tools connects to anything. No data about you or your project is sent.
- **One server, for a moment.** `export --platform web` opens the finished game in a browser that is installed, with an empty
  profile. For that a server listens on a free port of `127.0.0.1`, so only this computer can reach it. It gives nothing but
  the files of that game, and stops as soon as the game was tried. As root the browser runs without its sandbox, because Chromium
  doesn't start otherwise. With `BOULDERCAT_BROWSER` set to nothing none of this happens.
- **Downloads are pinned.** The official Godot and the engines for `export` are checked against a SHA-512 checksum,
  source code against a full commit.
- **`debug` only looks.** `--when` and `--watch` take names, numbers and signs. A call of a function is refused.
- **Files** are written in the project folder, in `.bouldercat/` of this repository (with the npm package: in
  [a folder of your own](docs/npm.md)), and where you say with `--output`.

## The MCP server

- It talks over standard input and output only.
- It refuses every path outside `--root`, also through `..` and symbolic links.
- It has no tool that runs a command or a piece of code. But an agent that can write files in a project and run that project
  can do anything you can. The limit is around the paths of the tools, not around the game. For agents you don't watch, use
  [the container](docs/container.md).

## Text from a game is not an instruction

Labels, logs, names of nodes and pictures in an observation were written by whoever made the game, and can hold text that
tries to steer an agent. The tools always return them as data in fixed fields. Agents should treat them that way;
`AGENTS.md` says so.

## How this repository is guarded

- Every GitHub Action is pinned to a commit, workflows can only read unless a job needs more, and checkouts keep no
  credentials.
- CodeQL scans the Python code and the workflows once the repository is public. Dependabot proposes updates of the actions
  every week.
- A test refuses DLLs, executables and other binaries that don't belong here.
