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
from pathlib import Path
from typing import Any

from . import __version__, api, project
from .engine import version
from .result import REPO, Result, Stop, TemporaryFolder

TASKS = REPO / "tasks"
HIDDEN = "bouldercat_score"  # The folder of the tests in the copy that is scored.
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
        project.test(tested, engine, copy, filter=f"res://{HIDDEN}/", seed=1, timeout=timeout)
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


def run(result: Result, engine: str, *, agent: str, model: str, chosen: list[str], output: str, limit: float, timeout: float) -> None:
    """Lets an agent do the tasks, each in a folder of its own, and scores them. The agent is any command that takes the
    assignment as its last argument. It is not started through a shell."""
    try:
        command = shlex.split(agent)
    except ValueError as e:
        raise Stop("usage", f"--agent can't be read: {e}", exit_code=2) from None
    # The whole path, because Windows finds codex.cmd for 'codex' only this way, and the agent starts in another folder.
    program = shutil.which(command[0]) if command else None
    if not program:
        raise Stop("agent_not_found", f"There is no program '{command[0] if command else ''}'.", "Pass the command of an agent that takes the assignment as its last argument, for example --agent 'claude -p'.", 2)
    for name in chosen:
        _task(name)
    top = Path(output).expanduser().resolve()
    if top.exists() and (not top.is_dir() or any(top.iterdir())):
        raise Stop("folder_not_empty", f"{top} is not empty.", "Choose another folder with --output.", 2)
    # The agent gets the tools without tasks/, because the tests and solutions are in there.
    tools = top / "tools"
    shutil.copytree(REPO, tools, ignore=lambda folder, inside: {".git", ".bouldercat", "tasks", "tests", "site"} & set(inside) if Path(folder) == REPO else {"src", "upstream.patch", "__pycache__"} & set(inside))
    engine = _own_engine(engine, tools)
    environment = {**os.environ, "BOULDERCAT_ENGINE": engine}
    # The sandbox of an agent may not let it write outside its project, so what 'api' keeps is made here.
    try:
        api.load(engine)
        shutil.copy2(api.place(engine), tools / ".bouldercat")
        if Path(engine).is_relative_to(tools):
            api.place(engine).unlink()
    except (OSError, Stop):
        pass  # Then the agent has to do without 'api', as with an engine that isn't an editor.
    done = []
    for name in chosen or names():
        folder = start(Result("task"), name, str(top / name))
        began, ended = time.monotonic(), "by itself"
        with (top / f"{name}.log").open("wb") as log:
            try:
                code = subprocess.run([os.path.abspath(program), *command[1:], PROMPT.format(repo=tools)], cwd=folder, env=environment, stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT, timeout=limit).returncode
                ended = "by itself" if code == 0 else f"with exit code {code}"
            except subprocess.TimeoutExpired:
                ended = "out of time"
        seconds = round(time.monotonic() - began, 1)
        try:
            found = score(engine, name, folder, timeout)
        except Stop as stop:  # For example without a project.godot.
            found = {"task": name, "solved": False, "passed": 0, "tests": 0, "problems": [{"code": stop.code, "message": stop.message}]}
        found["problems"] = [f"{p.get('file', '')}: {p['message']}".lstrip(": ")[:300] for p in found["problems"][:10]]
        done.append({**found, "seconds": seconds, "ended": ended})
    # Made to be shared, so without the folders and the whole command of whoever ran it.
    outcome = {
        "model": model, "agent": Path(command[0]).stem, "date": time.strftime("%Y-%m-%d"), "bouldercat": __version__, "engine": version(engine), "system": platform.system(),
        "limit": limit, "solved": sum(d["solved"] for d in done), "of": len(done), "results": done,
    }
    (top / "result.json").write_text(json.dumps(outcome, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    result.data.update({**outcome, "folder": str(top)})
