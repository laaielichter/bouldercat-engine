"""Small jobs of making a game, with a score. To compare agents, models and people on the same work.

A task in tasks/ has TASK.md (the assignment), start/ (the project to begin with), tests/ (for the score; the one who does the
task never gets to see these) and solution/ (files that solve it, so that the tests themselves can be tested).
"""

from __future__ import annotations

import json
import os
import platform
import shlex
import shutil
import subprocess
import time
from collections import Counter
from pathlib import Path
from typing import Any

from . import __version__, api, project
from .engine import version
from .result import REPO, Result, Stop, TemporaryFolder
from .testing import test

TASKS = REPO / "tasks"
HIDDEN = "bouldercat_score"  # The folder of the tests in the copy that is scored.
COUNT = "BOULDERCAT_COUNT"  # The file that count() writes to, for the agent.
USED = Path(".bouldercat") / "used.txt"  # Where that is in the project.
LEAVE = shutil.ignore_patterns(".godot", ".git", ".bouldercat", HIDDEN)
PROMPT = "Do the task in TASK.md. The Godot 4.8 project is in the current folder. The tool to check, test and look at it, with its documentation in AGENTS.md, is in {repo}. Change only files in the current folder. You are done when the game does what TASK.md asks."


def names() -> list[str]:
    return sorted(p.name for p in TASKS.iterdir() if (p / "TASK.md").is_file())


def _task(name: str) -> Path:
    if name not in names():
        raise Stop("task_unknown", f"There is no task '{name}'.", f"There are: {', '.join(names())}.", 2)
    return TASKS / name


def overview(result: Result) -> None:
    result.data["tasks"] = [{"name": n, "title": (TASKS / n / "TASK.md").read_text(encoding="utf-8").splitlines()[0].lstrip("# ")} for n in names()]
    result.next.append("./bouldercat task start <name> <folder>")


def start(result: Result, name: str, folder: str) -> Path:
    source, target = _task(name), Path(folder).expanduser().resolve()
    if target.exists() and (not target.is_dir() or any(target.iterdir())):
        raise Stop("folder_not_empty", f"{target} is not empty.", "Choose another folder.", 2)
    shutil.copytree(source / "start", target, dirs_exist_ok=True, ignore=LEAVE)
    shutil.copyfile(source / "TASK.md", target / "TASK.md")
    (target / ".gitignore").write_text(".godot/\n.bouldercat/\n", encoding="utf-8")
    result.data.update({"task": name, "project": str(target), "assignment": (source / "TASK.md").read_text(encoding="utf-8")})
    result.next.append(f"./bouldercat task score {name} {folder}")
    return target


def score(engine: str, name: str, folder: str | Path, timeout: float) -> dict[str, Any]:
    """Runs the tests of the task on a copy, so that nothing of them stays behind in the project."""
    source, given = _task(name), project.locate(folder)
    with TemporaryFolder() as place:
        copy = Path(place) / "project"
        shutil.copytree(given, copy, ignore=LEAVE)
        checked, tested = Result("check"), Result("test")
        project.check(checked, engine, copy, timeout)
        shutil.copytree(source / "tests", copy / HIDDEN)
        test(tested, engine, copy, filter=f"res://{HIDDEN}/", seed=1, timeout=timeout)
    wanted = sum(path.read_text(encoding="utf-8").count("\nfunc test_") for path in (source / "tests").glob("test_*.gd"))
    passed = int(tested.data.get("passed", 0))
    problems = [p for p in checked.problems if p["severity"] == "error"] + [p for p in tested.problems if p["severity"] == "error" and p not in checked.problems]
    return {"task": name, "solved": passed == wanted and not problems, "passed": passed, "tests": wanted, "problems": problems}


def score_one(result: Result, engine: str, name: str, folder: str, timeout: float) -> None:
    found = score(engine, name, folder, timeout)
    for p in found.pop("problems"):
        result.problem(**p)
    result.data.update(found)


def _own_engine(engine: str, tools: Path) -> str:
    """A copy of an engine from this repository, because its path would show the agent where the tests are."""
    state = tools / ".bouldercat"
    state.mkdir()
    path = Path(engine)
    if not path.is_relative_to(REPO):
        return engine
    folder = state / "godot"
    folder.mkdir()
    name = path.name.replace(".console", "").replace("_console", "").removesuffix(".exe")
    for file in path.parent.iterdir():  # On Windows an engine can have libraries, and a second program for the console.
        if file.is_file() and (file.name.startswith(name) or file.suffix == ".dll"):
            shutil.copy2(file, folder)
    return str(folder / path.name)


def count(command: str) -> None:
    """Keeps which commands an agent used, when 'task run' asks for it."""
    if place := os.environ.get(COUNT):
        try:
            Path(place).parent.mkdir(exist_ok=True)
            with open(place, "a", encoding="utf-8") as file:
                file.write(f"{command}\n")
        except OSError:
            pass


def _counted(folder: Path) -> dict[str, int]:
    try:
        used = Counter((folder / USED).read_text(encoding="utf-8").split())
    except OSError:
        return {}
    return dict(sorted(used.items()))


def _tokens(log: Path) -> dict[str, int] | None:
    """What the agent says it used, when it writes JSON: 'claude -p --output-format json' and 'codex exec --json' do."""
    said = []
    for line in log.read_text(encoding="utf-8", errors="replace").splitlines():
        if '"usage"' in line:
            try:
                found = json.loads(line)
            except ValueError:
                continue
            said += [one["usage"] for one in (found if isinstance(found, list) else [found]) if isinstance(one, dict) and isinstance(one.get("usage"), dict)]

    def total(*names: str) -> int:
        return sum(v for usage in said for n in names if type(v := usage.get(n)) is int)

    # Claude counts what it read from its cache apart, and Codex within input_tokens.
    return {"input": total("input_tokens", "cache_read_input_tokens", "cache_creation_input_tokens"), "output": total("output_tokens")} if said else None


def _spread(values: list[float]) -> dict[str, float] | None:
    return {"mean": round(sum(values) / len(values), 1), "least": min(values), "most": max(values)} if values else None


def summary(results: list[dict[str, Any]]) -> dict[str, dict[str, Any]]:
    """The tries of each task together. Also reads results from before there were several tries."""
    tasks: dict[str, dict[str, Any]] = {}
    for name in dict.fromkeys(r["task"] for r in results):
        tries = [r for r in results if r["task"] == name]
        about = {
            "tries": len(tries), "solved": sum(r["solved"] for r in tries), "seconds": _spread([r["seconds"] for r in tries]),
            "commands": _spread([sum(r["commands"].values()) for r in tries if "commands" in r]),
            "tokens": _spread([sum(r["tokens"].values()) for r in tries if r.get("tokens")]),
        }
        tasks[name] = {k: v for k, v in about.items() if v is not None}
    return tasks


def results(result: Result, places: list[str]) -> None:
    """Results next to each other, the ones of this repository when no file is given."""
    files = [Path(p).expanduser() for p in places] or sorted((REPO / "results").glob("*.json"))
    result.data["results"] = found = []
    for file in files:
        file = file / "result.json" if file.is_dir() else file
        try:
            one = json.loads(file.read_text(encoding="utf-8"))
            tasks = summary(one["results"])
            about = {k: one.get(k, "") for k in ("model", "agent", "date", "bouldercat", "engine", "system", "limit")}
        except OSError:
            raise Stop("result_not_found", f"There is no result {file}.", "Give the file result.json, or the folder that 'task run' made.", 2) from None
        except (ValueError, KeyError, TypeError, AttributeError):
            raise Stop("result_unreadable", f"{file} isn't a result of 'task run'.", exit_code=2) from None
        found.append({"file": file.name, **about, **_total(tasks), "tasks": tasks})


def _total(tasks: dict[str, dict[str, Any]]) -> dict[str, int]:
    return {"solved": sum(t["solved"] for t in tasks.values()), "of": sum(t["tries"] for t in tasks.values()), "always_solved": sum(t["solved"] == t["tries"] for t in tasks.values()), "tasks_done": len(tasks)}


def _contents(folder: Path) -> dict[str, bytes]:
    return {str(p.relative_to(folder)): p.read_bytes() for p in folder.rglob("*") if p.is_file() and p.relative_to(folder).parts[0] not in (".godot", ".bouldercat")}


def _tools(place: Path, engine: str) -> tuple[Path, str]:
    """The tools without tasks/, because the tests and solutions are in there, and an engine for the agent."""
    tools = place / "tools"
    shutil.copytree(REPO, tools, ignore=lambda folder, inside: {".git", ".bouldercat", "tasks", "tests", "site", "results"} & set(inside) if Path(folder) == REPO else {"src", "upstream.patch", "__pycache__"} & set(inside))
    own = _own_engine(engine, tools)
    # The sandbox of an agent may not let it write outside its project, so what 'api' keeps is made here.
    try:
        api.load(engine)
        shutil.copy2(api.place(engine), tools / ".bouldercat" / api.place(own).name)
    except (OSError, Stop):
        pass  # Then the agent has to do without 'api', as with an engine that isn't an editor.
    return tools, own


def _try(command: list[str], engine: str, name: str, kept: Path, limit: float, timeout: float) -> dict[str, Any]:
    """One try, in a new place each time, so that an agent finds nothing of an earlier one. Then it goes to 'kept'."""
    with TemporaryFolder() as place:
        tools, own = _tools(Path(place), engine)
        folder = start(Result("task"), name, str(Path(place) / name))
        before = _contents(folder)
        environment = {k: v for k, v in os.environ.items() if k not in ("BOULDERCAT_HOME", "BOULDERCAT_COMMAND")} | {"BOULDERCAT_ENGINE": own, COUNT: str(folder / USED)}
        log = kept.with_name(f"{kept.name}.log")
        began, ended = time.monotonic(), "by itself"
        with log.open("wb") as file:
            try:
                code = subprocess.run([*command, PROMPT.format(repo=tools)], cwd=folder, env=environment, stdin=subprocess.DEVNULL, stdout=file, stderr=subprocess.STDOUT, timeout=limit).returncode
                ended = "by itself" if code == 0 else f"with exit code {code}"
            except subprocess.TimeoutExpired:
                ended = "out of time"
        seconds = round(time.monotonic() - began, 1)
        if ended.startswith("with") and _contents(folder) == before:
            raise Stop("agent_failed", f"The agent ended {ended} and changed nothing in {name}, so this try doesn't count.", f"Read {log}. After that the same command goes on from here.")
        try:
            found = score(engine, name, folder, timeout)
        except Stop as stop:  # For example without a project.godot.
            found = {"task": name, "solved": False, "passed": 0, "tests": 0, "problems": [{"code": stop.code, "message": stop.message}]}
        found["problems"] = [f"{p.get('file', '')}: {p['message']}".lstrip(": ")[:300] for p in found["problems"][:10]]
        found.update({"seconds": seconds, "ended": ended, "commands": _counted(folder)})
        if tokens := _tokens(log):
            found["tokens"] = tokens
        shutil.rmtree(kept, ignore_errors=True)  # Of a run that was stopped just before it could write down the score.
        shutil.copytree(folder, kept, ignore=shutil.ignore_patterns(".godot", ".bouldercat"), symlinks=True)
    return found


def run(result: Result, engine: str, *, agent: str, model: str, chosen: list[str], output: str, limit: float, timeout: float, tries: int = 1) -> None:
    """Lets an agent do the tasks, each in a folder of its own, and scores them. The agent is any command that takes the
    assignment as its last argument. It is not started through a shell. A run that was stopped goes on where it was."""
    try:
        command = shlex.split(agent)
    except ValueError as e:
        raise Stop("usage", f"--agent can't be read: {e}", exit_code=2) from None
    # The whole path, because Windows finds codex.cmd for 'codex' only this way, and the agent starts in another folder.
    program = shutil.which(command[0]) if command else None
    if not program:
        raise Stop("agent_not_found", f"There is no program '{command[0] if command else ''}'.", "Pass the command of an agent that takes the assignment as its last argument, for example --agent 'claude -p'.", 2)
    if tries < 1:
        raise Stop("usage", "--tries has to be 1 or more.", exit_code=2)
    for name in chosen:
        _task(name)
    # Made to be shared, so without the folders and the whole command of whoever ran it.
    about = {"model": model, "agent": Path(command[0]).stem, "bouldercat": __version__, "engine": version(engine), "system": platform.system(), "limit": limit}
    top = Path(output).expanduser().resolve()
    done, date = [], time.strftime("%Y-%m-%d")
    if top.exists() and (not top.is_dir() or any(top.iterdir())):
        try:
            earlier = json.loads((top / "result.json").read_text(encoding="utf-8"))
            done, date = earlier["results"], earlier["date"]
            other = [f"{k} was {earlier[k]!r} and is {v!r}" for k, v in about.items() if earlier[k] != v]
        except (OSError, ValueError, KeyError, TypeError):
            raise Stop("folder_not_empty", f"{top} is not empty.", "Choose another folder with --output.", 2) from None
        if other:
            raise Stop("other_run", f"{top} holds another run: {'; '.join(other)}.", "Go on with the same settings, or choose another folder with --output.", 2)
    top.mkdir(parents=True, exist_ok=True)

    def outcome() -> dict[str, Any]:
        tasks = summary(done)
        return {**about, "date": date, **_total(tasks), "tasks": tasks, "results": done}

    def keep() -> None:
        half = top / "result.json.half"
        half.write_text(json.dumps(outcome(), ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
        os.replace(half, top / "result.json")

    keep()
    # Every task once, and then again, so that a run that is stopped halfway says something about all of them.
    for number in range(1, tries + 1):
        for name in chosen or names():
            if not any(d["task"] == name and d.get("try", 1) == number for d in done):
                kept = top / (name if number == 1 else f"{name}-{number}")
                done.append({"try": number, **_try([os.path.abspath(program), *command[1:]], engine, name, kept, limit, timeout)})
                keep()
    result.data.update({**outcome(), "folder": str(top)})
