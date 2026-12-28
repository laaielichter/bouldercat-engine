# Tasks with a score

Eight jobs of making a game, to compare agents, models and people on the same work. The tests that give the score play the
game: they press the input actions and look at what happens. How the code looks doesn't count.

```sh
./bouldercat task                                      # the list
./bouldercat task start platform_jump my_try           # the project to begin with, and the assignment in TASK.md
./bouldercat task score platform_jump my_try           # after the work
```

A task is `solved` when every test passes and `check` finds no errors. `passed` tells how far it came.

| Task | What it asks |
|---|---|
| `repair_scene` | find mistakes in a scene that Godot says nothing about |
| `platform_jump` | running, jumping, and a jump just after the edge |
| `pause_menu` | a menu with a button that works while the game is paused |
| `best_score` | saving, and surviving a broken file |
| `guard_3d` | a guard in 3D that walks a round, chases and gives up |
| `inventory` | rules without a picture: stacks, slots and a signal |
| `conveyor_belts` | belts, splitters and loops that all move at once, whatever the order in which they were placed |
| `save_anywhere` | saving a running game at any moment, and going on exactly the same |

The last two came later and were meant to be harder, but the first strong model that tried solved all eight. So these tasks
show whether an agent can work with this engine, and don't tell the strongest models apart. A result names its tasks, so
compare only the same ones. What is known so far: `results/README.md`.

## Letting an agent do them

`--agent` is any command that gets the assignment as its last argument and works in the current folder:

```sh
./bouldercat task run --agent 'claude -p --permission-mode acceptEdits' --model claude-opus-5-6 --output my_results
./bouldercat task run platform_jump,guard_3d --agent 'python3 my_agent.py'
```

Each task gets a new folder and at most `--limit` seconds. The projects, the output of the agent and `result.json` are kept in
`--output`. The agent decides for itself what it is allowed to do, so give it the switches it needs to write files.

## Comparing honestly

- Choose an `--output` outside this repository. The agent gets its own copy of the engine and the tools, but can see where
  it works.
- Your own settings of an agent, such as a general `AGENTS.md`, count too. Switch them off if you can, and say so if not.
- The agent runs with your rights, not in a sandbox. Use a container for one you don't trust.
- It gets a copy of the tools without the tests and solutions. But they are public in this repository, so an agent that goes
  looking can find them, and a later model may have learned from them. Read the logs before you publish a score.
- One try says little. Do several, and give the model, its version, the date and the limit with the result.
- A claim about people needs people who did the same tasks, with the same time.
- Eight tasks say something about these tasks, not about making games as a whole.

## Sharing a result

Every model is welcome, large or small, local or not, and so are people. Copy `result.json` to `results/<model>-<date>.json`,
add a line to `results/README.md` and open a pull request. It holds no folders and not the whole command, but read it before you share it. Say in the pull request:

- the exact model and version, the agent program, and the switches you used;
- how many tries you did. Share all of them, also the bad ones;
- whether the agent looked at `tasks/`, on the internet or elsewhere for a solution.

A failed task is as useful as a solved one: it shows what the engine or its documentation has to do better.

## Adding a task

A folder in `tasks/` with `TASK.md`, `start/`, `tests/` and `solution/`. Say in `TASK.md` everything the tests look at. The
tests of this repository check that the solution passes and that doing nothing doesn't.
