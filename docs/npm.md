# The npm package

For who has Node.js: the same tools, without Git. Python 3.10 or newer is still needed.

```sh
npx bouldercat setup                       # once: the official Godot 4.8
npx bouldercat new my_game --template 2d
```

Or `npm install -g bouldercat`, and then `bouldercat <command>` in every folder. Where this documentation says
`./bouldercat`, write that instead. The answers of the tools and `docs` do so by themselves.

## What is different

- Godot and everything else that is downloaded or built goes in a folder of your own, so an update of the package keeps it:
  `~/.local/share/bouldercat` on Linux, `~/Library/Application Support/bouldercat` on macOS, `%LOCALAPPDATA%\bouldercat` on
  Windows. `BOULDERCAT_HOME` chooses another.
- `BOULDERCAT_PYTHON` chooses which Python is used.
- `engine-save` doesn't work. To change the engine itself, clone the repository.
- Installing downloads and runs nothing extra: the package has no dependencies and no install scripts.

## A new version

That goes by itself. Once a day the workflow `Release` takes the newest commit on `main` that passed every test. When something is new
in it for users, it gets a number, a [release on GitHub](https://github.com/laaielichter/bouldercat-engine/releases), a version
on npm and one in the official [MCP Registry](https://registry.modelcontextprotocol.io). So:

- Write what users notice under `## Unreleased` in `CHANGELOG.md`. Those lines become the text of the release, and give 0.3.0
  after 0.2.1. Other changes give 0.2.2.
- Don't raise the number yourself. For 1.0.0, raise it in `package.json`, `server.json` (twice) and `tools/bouldercat/__init__.py`.
- To release at once, start the workflow by hand.

npm and the registry trust the workflow, so there is no token. It releases the tools, not the engine as a program: that waits for
measurements on real computers.
