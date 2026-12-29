# In a container

For a game or an agent that you don't trust, for a server, or when you don't want to install anything. The image has the
tools, the official Godot 4.8, Python, a virtual screen and a graphics card imitated by the processor. It is free. Tried
with Docker on Linux; Podman reads the same file.

```sh
git clone https://github.com/laaielichter/bouldercat-engine && cd bouldercat-engine
docker build -t bouldercat .
```

Then, from the folder with your games:

```sh
alias bouldercat='docker run -i --rm --network none --cap-drop ALL --security-opt no-new-privileges --user "$(id -u):$(id -g)" -v "$PWD:$PWD" -w "$PWD" bouldercat'
bouldercat new my_game --template 2d
bouldercat test my_game
bouldercat shot my_game --at 1,3
```

- `--network none`: the game reaches nothing, not even your own computer. Only `export` needs a network, to
  download the engine for a platform: leave this out for that one command. With `-v bouldercat:/opt/bouldercat-home/templates`
  it does so only once.
- `-v "$PWD:$PWD" -w "$PWD"`: it sees this folder and nothing else of yours, and the paths in the answers are right outside
  the container too. On Windows, in PowerShell: `-v "${PWD}:/work"`, without `-w`; paths in the answers then begin with `/work`.
- `--user`: what is written is yours, not of root. Without it the image uses the user `ubuntu`, number 1000. Leave it out on
  Windows, and with Podman write `--userns keep-id` instead.
- `--memory 4g --cpus 2 --pids-limit 512` keeps a game from taking the whole computer.
- `--read-only --tmpfs /tmp` closes everything but your folder.
- The processor draws, so pictures are right but slow. What `bench` measures here says nothing about a real graphics card.
- On a computer with ARM, such as a new Mac, add `--platform linux/amd64` to `build` and `run`.

A container shares the kernel of your computer. For something that you expect to attack you, use a virtual machine.

## MCP in the container

Any program that starts an MCP server with a command can start this one. The agent gets the tools, and the games that it runs
can't reach the network or your files:

```json
{"mcpServers": {"bouldercat": {"command": "docker", "args": ["run", "-i", "--rm", "--network", "none", "--cap-drop", "ALL",
  "--security-opt", "no-new-privileges", "--user", "1000:1000", "-v", "/games:/games", "-w", "/games",
  "bouldercat", "mcp", "--root", "/games"]}}}
```

Write your own folder three times, and your own numbers from `id -u` and `id -g`. Which file each program reads is in
`docs/mcp.md`.

## The whole agent in a container

The container above holds in what the *tools* start. An agent that runs commands itself needs to be in one too. This
repository has a `.devcontainer/devcontainer.json` for VS Code, Codespaces and the `devcontainer` command. Or build on the
image, for example for Codex:

```dockerfile
FROM bouldercat
USER root
RUN apt-get update -qq && apt-get install -y -qq npm && npm install -g @openai/codex
USER ubuntu
ENV HOME=/home/ubuntu
ENTRYPOINT ["bash"]
```

An agent needs a network for its model, so leave out `--network none` there.
