# The npm package

**Not published yet.** Until it is, don't run the commands on this page: the name `bouldercat` on npm isn't ours yet, so
they could start a program of somebody else.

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

For the maintainer: raise the number in `package.json` and `tools/bouldercat/__init__.py`, describe it in `CHANGELOG.md`, and
start the workflow `npm` on `main`. npm trusts that workflow, so there is no token.
