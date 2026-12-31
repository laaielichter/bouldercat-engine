"""Games that were played and kept as tests: tests/<name>.play.json, with the steps of `play` in it."""

from __future__ import annotations

import json
import re
from pathlib import Path
from typing import TYPE_CHECKING, Any

from .network import USUAL, Players, begin, wrong_step_of_players
from .project import Session, wrong_step
from .result import Result, Stop

if TYPE_CHECKING:
    from .coverage import Coverage

ENDING = ".play.json"
SKIP = {".godot", ".git", ".bouldercat"}
START = ("scene", "seed", "size", "touch", "players", "server", *USUAL)  # How the game was started.


def _read(path: Path) -> dict[str, Any]:
    """Raises ValueError with what is wrong."""
    found = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(found, dict) or not isinstance(found.get("steps"), list) or not found["steps"]:
        raise ValueError('Expected an object with "steps", a list of steps.')
    known = (*START, "found", "steps")
    unknown = set(found) - set(known)
    if unknown:
        raise ValueError(f"Unknown: {', '.join(sorted(unknown))}. Known: {', '.join(known)}.")
    if not isinstance(found.get("seed", 1), int) or not all(isinstance(found.get(k, ""), str) for k in ("scene", "size", "found")):
        raise ValueError("seed is a whole number; scene, size and found are texts.")
    if type(found.get("players", 2)) is not int or not all(isinstance(found.get(k, False), bool) for k in ("server", "touch")) or not all(type(found.get(k, 0)) in (int, float) for k in USUAL):
        raise ValueError("players is a whole number, server and touch are true or false, and ping, jitter and loss are numbers.")
    look = wrong_step_of_players if "players" in found else wrong_step
    for number, step in enumerate(found["steps"], 1):
        wrong = look(step) if isinstance(step, dict) else "A step is an object."
        if not wrong and step.get("cmd", "step") not in ("step", "reset"):
            wrong = "Only steps and resets can be played again."
        if wrong:
            raise ValueError(f"Step {number}: {wrong}")
    return found


def _play(engine: str, project: Path, recording: dict[str, Any], timeout: float, coverage: Coverage | None = None) -> list[dict[str, Any]]:
    """Plays it from the start, up to the first step that goes wrong. Returns the problems, with the step."""
    session = begin(engine, project, timeout=timeout, coverage=coverage, **{k: recording[k] for k in START if k in recording})
    problems: list[dict[str, Any]] = []
    try:
        answer = session.first
        for number, step in enumerate([None, *recording["steps"]]):
            if step is not None:
                answer = session.ask({**step, "nodes": False})
            problems += [{**p, "step": number} for p in answer.get("problems", [])]
            if answer["event"] == "ended" and not any(p["severity"] == "error" for p in problems):
                problems.append({"severity": "error", "code": "engine_stopped", "message": "The game ended by itself.", "step": number})
            if any(p["severity"] == "error" for p in problems):
                break
    finally:
        session.close()
    return problems


def _checks(recording: dict[str, Any]) -> int:
    """How much it asks of the game. One that was kept by fuzz asks that a mistake stays away."""
    parts = [part for step in recording["steps"] for part in (step, *step.get("players", {}).values())]
    asked = [part.get(name, {}) for part in parts for name in ("until", "expect", "same")]
    return ("found" in recording) + sum(int(names) if isinstance(names, bool) else len(names) for names in asked)


def _checks_nothing(file: str) -> dict[str, Any]:
    return {"severity": "warning", "code": "test_checks_nothing", "message": "This only notices errors of scripts, not whether the game does what it should.", "file": file, "hint": 'Give steps an "until" or "expect", such as {"expect": {"score": 1}}.'}


def write(path: Path, recording: dict[str, Any]) -> None:
    """One step on each line, for reading and for git."""
    path.parent.mkdir(parents=True, exist_ok=True)
    head = "".join(f" {json.dumps(k)}: {json.dumps(v, ensure_ascii=False)},\n" for k, v in recording.items() if k != "steps")
    lines = ",\n".join(f"  {json.dumps(step, ensure_ascii=False)}" for step in recording["steps"])
    path.write_text(f'{{\n{head} "steps": [\n{lines}\n ]\n}}\n', encoding="utf-8")


def save(session: Session | Players, name: str, replace: bool) -> dict[str, Any]:
    """Keeps what was played. Only what goes the same way again, from a new start, becomes a test."""

    def refused(why: str) -> dict[str, Any]:
        return {"event": "error", "message": f"Not saved. {why}"}

    if not re.fullmatch(r"[A-Za-z0-9_]{1,80}", name):
        return refused("The name has only letters, digits and _, such as collects_a_coin.")
    if not any(step.get("cmd", "step") == "step" for step in session.steps):
        return refused("Nothing was played since the start or the last reset.")
    if session.went_wrong:
        return refused(f"Something went wrong while playing: {session.went_wrong} Reset, and play it again without the mistake.")
    path = session.project / "tests" / (name + ENDING)
    if session.project not in path.resolve().parents:
        return refused("The folder tests is a link to outside of the project.")
    if path.exists() and not replace:
        return refused(f'tests/{path.name} is there already. Choose another name, or add "replace": true.')
    recording = {**{k: v for k, v in session.start.items() if v != "" and v is not False and (k, v) != ("seed", 1)}, "steps": session.steps}
    for problem in _play(session.engine, session.project, recording, session.timeout):
        if problem["severity"] == "error":
            return refused(f"Played again from the start it went differently, at step {problem['step']}: {problem['message']} Does the game use the time of day, or keep something after a reset?")
    write(path, recording)
    file = f"res://tests/{path.name}"
    answer: dict[str, Any] = {"event": "saved", "file": file, "steps": len(session.steps)}
    if not _checks(recording):
        answer["problems"] = [_checks_nothing(file)]
    return answer


def test(result: Result, engine: str, project: Path, *, filter: str, timeout: float, coverage: Coverage | None = None) -> None:
    """Plays every recording of the project, each in a game of its own."""
    for path in sorted(project.rglob("*" + ENDING)):
        place = path.relative_to(project)
        file, name = f"res://{place.as_posix()}", path.name.removesuffix(ENDING)
        if SKIP & set(place.parts) or filter not in f"{file}:{name}":
            continue
        checks = 0
        try:
            recording = _read(path)
            checks = _checks(recording)
            problems = _play(engine, project, recording, timeout, coverage)
        except ValueError as e:
            problems = [{"severity": "error", "code": "recording_not_loaded", "message": str(e)}]
        except Stop as stop:
            problems = stop.problems
        good = not any(p["severity"] == "error" for p in problems)
        if good and not checks:
            problems.append(_checks_nothing(file))
        for p in problems:
            if p["code"] in ("not_reached", "not_as_expected", "not_the_same"):
                p = {**p, "code": "test_failed", "hint": "If the game changed on purpose, change this step or play and save it again."}
            message = f"{name}, step {p['step']}: {p['message']}" if "step" in p else f"{name}: {p['message']}"
            result.problems.append({**p, "message": message, "file": p.get("file") or file, "test": f"{file}:{name}"})
        result.data.setdefault("tests", []).append({"file": file, "name": name, "ok": good, "checks": checks})
        result.data["passed"] = result.data.get("passed", 0) + int(good)
        result.data["failed"] = result.data.get("failed", 0) + int(not good)
