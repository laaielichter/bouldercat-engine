# Results of the tasks

What each task asks and how to share a result: `docs/tasks.md`. One try says little, and a result says something about these
tasks only.

| File | Model | Tries | Solved | How |
|---|---|---|---|---|
| `gpt-6-astra-2026-12-28.json` | gpt-6-astra, reasoning effort high | 1 | 6 of 6 | codex-cli 0.155.0 in its sandbox, on Windows, with commit 1491b98 |
| `gpt-6-astra-2026-12-28-harder.json` | the same | 1 | 2 of 2 | the same, with commit bbe0611 |

About both: `codex exec --ignore-user-config --skip-git-repo-check -s workspace-write -c windows.sandbox=unelevated -m gpt-6-astra
-c model_reasoning_effort=high`, at most 30 minutes for each task.

- Before the first, `inventory` was tried twice to get Codex running. The first time the model didn't start (0 of 6 tests), the
  second time it solved the task. Neither is counted.
- In the logs nobody saw it open tests or solutions, or search the internet. In the first run it could see the path to them.
- A general `AGENTS.md` for Codex was on that computer. Whether it was read is not known. In `conveyor_belts` it read one file
  of a Codex plugin, about something else.
- During the first run `check` and `test` didn't work in the sandbox without a detour, and during the second `check` didn't.
