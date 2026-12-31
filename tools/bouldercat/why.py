"""Says why something in a running game can't be seen, clicked or heard, why its script doesn't run, or why two things never touch.

The game itself is asked, at the moment that matters. So it is the truth of that moment, also about what scripts changed.
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any

from .follow import _watch
from .project import FPS, Game, ensure_imported, wrong_step
from .result import EXIT_USAGE, Result, Stop
from .scenes import Scenes, parse

QUESTIONS = {"seen": "not_seen", "runs": "not_running", "clicked": "not_clickable", "heard": "not_heard", "touches": "never_touches"}
ALSO = {"visible": "seen", "see": "seen", "run": "runs", "running": "runs", "click": "clicked", "clickable": "clicked", "hear": "heard", "sounds": "heard", "touch": "touches", "hits": "touches", "collides": "touches"}


def why(result: Result, engine: str, project: Path, words: list[str], *, at: float, steps: list[dict[str, Any]], scene: str, seed: int, size: str, timeout: float) -> None:
    node, question, other = (words + ["", "", ""])[:3]
    question = ALSO.get(question.lower(), question.lower())
    if not node or len(words) > 3 or question and question not in QUESTIONS or bool(other) != (question == "touches"):
        raise Stop("usage", "Name a node, and then seen, runs, clicked, heard, or touches with another node." if node else "Name a node.", "./bouldercat why my_game Player seen, or: why my_game Player touches Coin", EXIT_USAGE)
    for number, step in enumerate(steps):
        wrong = wrong_step(step) or ("save doesn't go together with why." if step.get("cmd") == "save" else "")
        if wrong:
            raise Stop("usage", f"Step {number}: {wrong}", "See docs/playing.md.", EXIT_USAGE)
    ensure_imported(engine, project, timeout)
    asked: dict[str, Any] = {"node": node, "other": other, "question": question}
    job = {"mode": "play" if steps else "run", "scene": scene, "seed": seed, "frames": max(2, int(at * FPS)), "output": ""}
    looks = [{k: v for k, v in s.items() if k not in ("image", "strip", "describe", "layout")} for s in steps]
    answer = _ask(result, engine, project, {**job, "why": asked}, looks, size, timeout, False)
    if answer.pop("look", False) and not result.problems:  # By the numbers it can be seen. Is it so?
        try:
            answer = _ask(result, engine, project, {**job, "why": {**asked, "picture": True}}, looks, size, timeout, True)
        except Stop as e:
            if e.code != "no_screen":
                raise
            answer["not_looked"] = "Without a screen no picture could be made, so whether something is in front of it is not known."
    if not answer:
        return
    if "gone" in answer:
        result.problem("watch_unknown", f"{answer['gone']} was there, but not any more at the end.", hint=f'./bouldercat debug "{project}" --changes "{answer["gone"]}" tells who removed it. Or look earlier, with --at.')
        return
    answer.pop("look", None)
    reasons = answer.pop("reasons", [])
    result.data.update({k: answer.pop(k) for k in ("node", "is", "other", "other_is") if k in answer})
    result.data.update(answer.get("answers", {}))
    result.data.update({k: v for k, v in answer.items() if k not in ("event", "answers")})
    edits: dict[str, list[dict[str, Any]]] = {}
    for reason in reasons:
        result.problem(QUESTIONS[reason["question"]], reason["message"], severity="error" if reason["sure"] else "warning", file=reason.get("scene", ""), line=_line_of(project, reason), hint=reason["hint"])
        name = reason.get("property")
        if name and reason.get("scene") and reason.get("in_scene") and "set" in reason:
            edits.setdefault(reason["scene"], []).append({"node": reason["path"], "set": reason["set"]})
        elif name and reason.get("in_scene") is False:
            result.next.append(f'A script changed {name}. Which line: ./bouldercat debug "{project}" --changes "{reason["node"]}:{name}"')
    for file, edit in edits.items():
        result.next.append(f"""In the scene: ./bouldercat scene "{project}" {file.removeprefix("res://")} --edit '{json.dumps(edit)}'""")
    if not reasons:
        good = " and ".join({"seen": "it can be seen", "runs": "its script runs", "clicked": "it can be clicked", "heard": "it can be heard", "touches": "they touch"}[q] for q in answer.get("answers", {}))
        result.next.append(f"Nothing is in the way: {good}. At another moment that can differ: --at, or --steps as for play." if good else "Ask for one thing: seen, runs, clicked, heard, or touches with another node.")


def _ask(result: Result, engine: str, project: Path, job: dict[str, Any], steps: list[dict[str, Any]], size: str, timeout: float, window: bool) -> dict[str, Any]:
    answer: dict[str, Any] = {}
    _watch(result, Game(engine, project, job, result, size=size, window=window), steps, timeout, lambda m: answer.update(m) if m["event"] == "why" else None)
    return answer


def _line_of(project: Path, reason: dict[str, Any]) -> int:
    """The line of the scene at which the node begins."""
    path = project / reason.get("scene", "").removeprefix("res://")
    if path.suffix != ".tscn" or not path.is_file():
        return 0
    for section in parse(path.read_text(encoding="utf-8-sig", errors="replace")):
        if section.kind == "node" and Scenes.path_of(section) == reason["path"]:
            return section.line
    return 0
