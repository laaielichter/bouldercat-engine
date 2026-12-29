# MCP

`./bouldercat mcp --root <folder>` is an MCP server on standard input and output. Everything it does can also be done with
the command line.

## Setting it up

Most programs take this shape of configuration:

```json
{"mcpServers": {"bouldercat": {"command": "/path/to/bouldercat-engine/bouldercat", "args": ["mcp", "--root", "/path/to/my/games"]}}}
```

With the [npm package](npm.md) no path is needed:

```json
{"mcpServers": {"bouldercat": {"command": "npx", "args": ["-y", "bouldercat", "mcp", "--root", "/path/to/my/games"]}}}
```

Claude Code and Codex have a command for it:

```sh
claude mcp add bouldercat -- npx -y bouldercat mcp --root /path/to/my/games
codex mcp add bouldercat -- npx -y bouldercat mcp --root /path/to/my/games
```

On Windows, without npm: `"command": "py"` and the path of `bouldercat` as the first argument.

## Tools

`doctor`, `docs`, `api`, `features`, `new`, `tree`, `scene`, `input`, `move`, `check`, `run`, `test`, `shot`, `fuzz`, `export`, `bench`, `play_start`, `play_step`, `play_stop`. Pictures
come back as images. The fields of `play_step` are in `docs/playing.md`; `"reset": 3` starts again with seed 3, and `"save": "name"` keeps the game as a test. A value of the wrong kind gives the problem `usage`, which says what it
should be. The list of tools takes about 13,400 characters of context.

## What it can't do

- It opens no network port, and starts nothing but the engine and the games it exports. Only `export` downloads something: see
  `docs/export.md`.
- Paths outside `--root` are refused, also through `..` and symbolic links.
- There is no tool that runs a shell command or a piece of code. But a game is code: `check`, `run`, `test`, `shot`, `bench`
  and `play` run the scripts of the project with your rights. Only point it at projects you trust, or use a container.

## Versions

It speaks revision 2026-07-28, without a handshake, and 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05 with one.
