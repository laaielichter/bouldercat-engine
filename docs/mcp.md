# MCP

`./bouldercat mcp --root <folder>` is an MCP server on standard input and output. Everything it does can also be done with
the command line.

## Setting it up

```sh
./bouldercat connect my_game                  # which programs it knows, and which are on this computer
./bouldercat connect my_game claude codex     # writes the file that each of these reads
```

This writes only in the folder of the game: the MCP server in the file of the program, and `AGENTS.md`, which tells any agent in a
few lines how to work on the game. What was in those files stays. Then it starts the server once to see that it answers.
Most programs ask you to trust the folder or the server the first time.

| Name | Program | File | Tried |
|---|---|---|---|
| `claude` | Claude Code | `.mcp.json` | 2.1.358: found, waits for your yes |
| `codex` | Codex | `.codex/config.toml` | 0.180.0: found |
| `gemini` | Gemini CLI | `.gemini/settings.json` | 0.74.1: connected |
| `copilot` | GitHub Copilot CLI | `.mcp.json` | 1.0.129: found |
| `opencode` | opencode | `opencode.json` | 1.19.6: connected |
| `kilo` | Kilo Code | `kilo.json` | 7.11.3: connected |
| `qwen` | Qwen Code | `.qwen/settings.json` | 0.34.0: connected |
| `cursor`, `vscode`, `antigravity`, `kiro`, `zed`, `crush` | the program of that name | `connect my_game` lists them | not tried, from their documentation |

Tried on 29 December 2026 on Linux, with the command of each program that lists its servers. No model was asked anything.

For any other program, `data.config` of `connect my_game` is what most of them take:

```json
{"mcpServers": {"bouldercat": {"command": "npx", "args": ["-y", "bouldercat", "mcp", "--root", "/path/to/my/games"]}}}
```

`--root` can also be a folder with several games. Then each tool gets the name of the game in `project`.

If a test or an export is cut off after a minute, the program doesn't wait long enough: look for a setting such as `timeout`.
`connect` sets it for Codex, opencode and Kilo Code.

## Tools

`doctor`, `docs`, `api`, `features`, `new`, `tree`, `scene`, `input`, `move`, `check`, `run`, `test`, `shot`, `debug`, `fuzz`, `export`, `bench`, `graphics`, `train`, `task`, `play_start`, `play_step`, `play_stop`. Pictures
come back as images. The fields of `play_step` are in `docs/playing.md`; `"reset": 3` starts again with seed 3, and `"save": "name"` keeps the game as a test. A value of the wrong kind gives the problem `usage`, which says what it
should be. `train` stops after `limit` seconds, 40 unless you say otherwise, because many programs give up on a tool
after a minute; call it again with `"continue": true` to go on. `task` lists, starts and scores: `docs/tasks.md`. The list of
tools takes about 13,300 characters of context. It leaves out the limits of numbers: whoever crosses one is told so.

## What it can't do

- It opens no network port, and starts nothing but the engine and the games it exports. Only `export` downloads something: see
  `docs/export.md`.
- Paths outside `--root` are refused, also through `..` and symbolic links.
- There is no tool that runs a shell command or a piece of code. But a game is code: `check`, `run`, `test`, `shot`, `bench`
  and `play` run the scripts of the project with your rights. Only point it at projects you trust, or use
  `docs/container.md`.

## Versions

It speaks revision 2026-07-28, without a handshake, and 2025-11-25, 2025-06-18, 2025-03-26 and 2024-11-05 with one.
