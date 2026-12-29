# Contributing

**Welcome!** This engine gets better through everybody who tries something, asks something or repairs something. You don't have to
be an expert in Godot or in Python, and it doesn't matter whether you work by hand or with a model.

## Find something you like

| | |
|---|---|
| [Easy](https://github.com/laaielichter/bouldercat-engine/issues?q=is%3Aissue+is%3Aopen+label%3A%22level%3A+easy%22) | a few hours, in one or two files. Fine as your first pull request ever |
| [Medium](https://github.com/laaielichter/bouldercat-engine/issues?q=is%3Aissue+is%3Aopen+label%3A%22level%3A+medium%22) | a few days, or in parts. A first part is already worth a pull request |
| [Hard](https://github.com/laaielichter/bouldercat-engine/issues?q=is%3Aissue+is%3Aopen+label%3A%22level%3A+hard%22) | tell your plan in the issue first, and we think along |

Every issue says what is there now, what is wanted, where to look, and when it is done. Write in it that you take it, so that
nobody does the same work. Stuck, or not sure? Ask there. No question is too small.

Without writing code: let a model do the [tasks](docs/tasks.md) and share the result, try a page of the documentation and say
where you got stuck, or measure on your own graphics card with `bench`.

## Send it

1. Read [AGENTS.md](AGENTS.md); it is short and also meant for people. For the engine itself:
   [docs/engine/changing.md](docs/engine/changing.md).
2. Run `python3 -m unittest discover -s tests`. Only a part: `python3 -m unittest -k <word> tests.test_tools`.
3. Open a pull request. Say what you tested and on which computer, and what you didn't test. It may be unfinished: open it as a
   draft and we look at it together.

Commit under your own name. Your work stays under your name and is mentioned in the [changelog](CHANGELOG.md), with our thanks.
If an agent did the work, you are responsible for it: read it before you send it.

## What we can't take

Files of NVIDIA or others without a license that allows it, claims about speed without a measurement, and rules in the engine
that only fit one game. For something large that has no issue yet, open one first, so that no work is for nothing.

By contributing you agree that your work gets the [MIT license](LICENSE).
