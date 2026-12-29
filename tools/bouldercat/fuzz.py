"""Plays a game at random, to find mistakes nobody thought of. Each one is made as short as possible and kept as a test."""

from __future__ import annotations

import json
import math
import random
import re
from pathlib import Path
from typing import Any

from .project import FPS, Session, output_folder
from .recording import ENDING, write
from .result import Result

KEYS = ["Left", "Right", "Up", "Down", "Space", "Enter", "Escape", "A", "D", "W", "S", "E"]
MOST_FOUND = 10
MOST_REPLAYS = 300  # For one mistake. A number and not a time, so that the same seed gives the same answer.
NOT_OF_THE_GAME = {"unknown_action", "unknown_key"}


def _kind(p: dict[str, Any]) -> tuple[Any, ...]:
    """When two problems count as the same: the place, or without one the text, with other numbers in it."""
    if p["code"] == "not_as_expected":
        return (p["code"], p["message"].split(" is ")[0])
    return (p["code"], p["file"], p["line"]) if p.get("line") else (p["code"], p.get("file", ""), re.sub(r"-?\d+(\.\d+)?", "#", p["message"]))


class Fuzzer:
    def __init__(self, engine: str, project: Path, *, scene: str, size: str, seed: int, timeout: float):
        self.engine, self.project, self.timeout = engine, project, timeout
        self.start = {"scene": scene, "size": size}
        self.random = random.Random(seed)
        self.session: Session | None = None
        self.actions: list[str] = []
        self.size = [1152.0, 648.0]
        self.replays = 0

    def close(self) -> None:
        if self.session:
            self.session.close()
            self.session = None

    def open(self) -> dict[str, Any]:
        """The first answer of a new game."""
        self.close()
        self.session = Session(self.engine, self.project, timeout=self.timeout, **self.start)
        first = self.session.first
        self.actions, self.size = first.get("actions", self.actions), first.get("size", self.size)
        return first

    def ask(self, step: dict[str, Any], look: bool = False) -> dict[str, Any]:
        if self.session is None:
            self.open()
        assert self.session
        answer = self.session.ask({**step, "nodes": look, **({"limit": 200} if look else {})})
        if answer["event"] == "ended":
            self.close()
        return answer

    # ----------------------------------------------------------------------------------------------------------------------
    # Playing

    def style(self) -> dict[str, Any]:
        """How some seconds are played. Leaving out some of the input each time reaches more than always using everything:
        who never stops jumping never finds out what happens while walking."""
        actions = [a for a in self.actions if not a.startswith("ui_")]
        keys = [] if actions and self.random.random() < 0.8 else [k for k in KEYS if self.random.random() < 0.5]
        return {
            "actions": [a for a in actions if self.random.random() < 0.6] or self.random.sample(actions, min(1, len(actions))),
            "menu": [a for a in self.actions if a.startswith("ui_") and self.random.random() < 0.3],
            "keys": keys,
            "together": self.random.choice([0.15, 0.3, 0.6]),
            "frames": self.random.choice([2, 8, 20, 45]),
            "mouse": self.random.choice([0.05, 0.3]),
            "until": self.random.choice([3, 8, 20]) * FPS,
        }

    def step(self, style: dict[str, Any], texts: list[dict[str, Any]]) -> dict[str, Any]:
        step: dict[str, Any] = {"frames": max(1, min(180, round(self.random.expovariate(1 / style["frames"]))))}
        actions = [a for a in style["actions"] if self.random.random() < style["together"]]
        if style["menu"] and self.random.random() < 0.05:
            actions.append(self.random.choice(style["menu"]))
        if actions:
            step["actions"] = actions
        keys = [k for k in style["keys"] if self.random.random() < 0.2]
        if keys:
            step["keys"] = keys
        if self.random.random() < style["mouse"]:
            buttons = [t for t in texts if "click" in t and not t.get("disabled")]
            if buttons and self.random.random() < 0.7:
                place = self.random.choice(buttons)["click"]
            else:
                place = {"x": self.random.randrange(int(self.size[0])), "y": self.random.randrange(int(self.size[1]))}
            step["mouse"] = {**place, "click": "left"} if self.random.random() < 0.8 else {**place, "hold": "left"}
        return step

    # ----------------------------------------------------------------------------------------------------------------------
    # Making it short

    def replay(self, steps: list[dict[str, Any]], wanted: tuple[Any, ...], fresh: bool = False) -> int:
        """Plays steps again, the first of which is a reset. Returns how many it took to get the same problem; 0 is never."""
        self.replays += 1
        if fresh:
            self.close()
        for number, step in enumerate(steps, 1):
            answer = self.ask(step)
            if any(_kind(p) == wanted for p in answer.get("problems", [])):
                return number
            if answer["event"] == "ended":
                break
        return 0

    def shorten(self, steps: list[dict[str, Any]], wanted: tuple[Any, ...], most: int) -> list[dict[str, Any]]:
        """Leaves out whatever isn't needed: first steps, then input, then time."""
        self.replays = 0
        best = steps

        def try_it(shorter: list[dict[str, Any]], more: int = 0) -> bool:
            nonlocal best
            if self.replays >= most + more:
                return False
            count = self.replay(shorter, wanted)
            if count:
                best = shorter[:count]
            return bool(count)

        if len(best) > 1:
            # Perhaps it happens without doing anything.
            try_it([best[0], {"frames": sum(s.get("frames", 1) for s in best[1:]), **{k: v for k, v in best[-1].items() if k == "expect"}}])

        def leave_out(size: int) -> None:
            while size >= 1 and self.replays < most:
                at = 1
                while at < len(best):
                    if not try_it(best[:at] + best[at + size:]):
                        at += 1 if len(best) < 15 else size
                size = size // 2 if size > 4 else size - 1

        def join() -> None:
            """Steps with the same input become one."""
            joined = best[:1]
            for step in best[1:]:
                last = joined[-1]
                if len(joined) > 1 and "mouse" not in step and "expect" not in last and {**last, "frames": 0} == {**without_expect(step), "frames": 0}:
                    joined[-1] = {**step, "frames": last.get("frames", 1) + step.get("frames", 1)}
                else:
                    joined.append(step)
            if len(joined) < len(best):
                try_it(joined, 10)

        def without_expect(step: dict[str, Any]) -> dict[str, Any]:
            return {k: v for k, v in step.items() if k != "expect"}

        def without_input(step: dict[str, Any]) -> dict[str, Any]:
            return {k: v for k, v in step.items() if k in ("frames", "expect")}

        def leave_out_two() -> bool:
            """Pausing and going on can only be left out together. First the input alone, because the time may matter."""
            used = [n for n in range(1, len(best)) if without_input(best[n]) != best[n]]
            for at, first in enumerate(used):
                for second in used[at + 1:]:
                    pair = (first, second)
                    if try_it([without_input(s) if n in pair else s for n, s in enumerate(best)]) or try_it([s for n, s in enumerate(best) if n not in pair]):
                        return True
            return False

        join()
        leave_out((len(best) - 1) // 2)
        join()
        for at in range(len(best) - 1, 0, -1):
            for name in ("mouse", "keys", "actions"):
                if at < len(best) and name in best[at]:
                    if try_it([*best[:at], {k: v for k, v in best[at].items() if k != name}, *best[at + 1:]]) or name == "mouse":
                        continue
                    for item in best[at][name]:
                        rest = [i for i in best[at][name] if i != item]
                        if rest:
                            try_it([*best[:at], {**best[at], name: rest}, *best[at + 1:]])
            low = 0  # This many frames is too few.
            while at < len(best) and best[at].get("frames", 1) - low > 1 and self.replays < most:
                middle = (low + best[at].get("frames", 1)) // 2
                if not try_it([*best[:at], {**best[at], "frames": middle}, *best[at + 1:]]):
                    low = middle
        while len(best) < 25 and leave_out_two():
            pass
        join()
        leave_out(3)
        return best


def _wrong_places(nodes: list[dict[str, Any]], falling: dict[str, tuple[float, int]], frame: int) -> dict[str, Any] | None:
    """What a script doesn't notice: a place that is no number, and a character that has dropped out of the world."""
    for node in nodes:
        place, path = node.get("position"), node["path"]
        if not place:
            continue
        if None in place:
            axis = "xyz"[place.index(None)]
            return {"severity": "error", "code": "not_a_number", "message": f"The position of {path} is no longer a number.", "hint": "Often a division by zero, or normalizing in a way that does. See is_finite().", "expect": {f"{path}:position:{axis}": {"<": 1e30}}}
        if not node["type"].startswith("CharacterBody"):
            continue
        flat = node["type"].endswith("2D")
        height, speed = (-place[1], -node["velocity"][1]) if flat else (place[1], node["velocity"][1])
        if node.get("on_floor") or speed >= 0:
            falling.pop(path, None)
            continue
        top, since = falling.setdefault(path, (height, frame))
        if top - height > (6000 if flat else 150) and frame - since > 3 * FPS:
            limit = top - (6000 if flat else 150)
            return {"severity": "warning", "code": "falls_forever", "message": f"{path} drops out of the world and nothing stops it.", "hint": "Close the gap, or end the attempt when it is too low.", "expect": {f"{path}:position:y": {"<": round(-limit)} if flat else {">": round(limit)}}}
    return None


def _seen(state: dict[str, Any], ranges: dict[str, list[Any]]) -> None:
    for name, value in state.items():
        if isinstance(value, list) and len(value) <= 4 and all(isinstance(part, (int, float)) for part in value):
            _seen({f"{name}:{axis}": part for axis, part in zip("xyzw", value)}, ranges)
        if isinstance(value, (int, float)) and math.isfinite(value):
            low, high = ranges.get(name, [value, value])
            ranges[name] = [min(low, value), max(high, value)]


def _name(p: dict[str, Any], project: Path) -> str:
    words = re.findall(r"[a-z0-9]+", (Path(p["file"]).stem + " " if p.get("file") else "") + p["message"].lower())
    name = "found_" + "_".join(words)[:48].rstrip("_")
    number = 1
    while (project / "tests" / f"{name}{'' if number == 1 else f'_{number}'}{ENDING}").exists():
        number += 1
    return name if number == 1 else f"{name}_{number}"


def fuzz(result: Result, engine: str, project: Path, *, minutes: float, seed: int, scene: str, size: str, keep: bool, timeout: float) -> None:
    fuzzer = Fuzzer(engine, project, scene=scene, size=size, seed=seed, timeout=timeout)
    budget = max(FPS, round(minutes * 60 * FPS))
    played = attempts = ended = quits = 0
    known: set[tuple[Any, ...]] = set()
    ranges: dict[str, list[Any]] = {}
    pressed: set[str] = set()
    buttons: set[str] = set()
    found = result.data["found"] = []

    try:
        first = fuzzer.open()
        result.problems += first.get("problems", [])
        if first["event"] == "ended" or not result.ok:
            result.next.append(f'./bouldercat run "{project}"')
            return  # It goes wrong before anything is pressed.
        known.update(_kind(p) for p in result.problems)

        while played < budget and len(found) < MOST_FOUND:
            attempts += 1
            steps: list[dict[str, Any]] = [{"cmd": "reset", "seed": seed + attempts - 1}]
            answer = fuzzer.ask(steps[0], look=True)
            style, falling, left_after_end = fuzzer.style(), {}, 5
            until = min(budget, played + min(fuzzer.random.choice([5, 15, 40, 90]) * FPS, budget // 4 + 1))
            style["until"] += played
            while True:
                problems = [p for p in answer.get("problems", []) if p["code"] not in NOT_OF_THE_GAME]
                wrong = _wrong_places(answer.get("nodes", []), falling, sum(s.get("frames", 0) for s in steps))
                if wrong:
                    problems.append(wrong)
                for p in problems:
                    if _kind(p) in known:
                        continue
                    known.add(_kind(p))
                    if p["severity"] == "warning" and "expect" not in p:  # Such as push_warning(). Worth telling, not a mistake.
                        result.problems.append(p)
                        continue
                    _keep(fuzzer, result, found, p, steps, project, keep)
                    answer = {"event": "ended", "problems": [p]}  # The game was used for shortening, so begin again.
                if answer["event"] == "ended":
                    quits += not problems
                    break
                _seen(answer.get("state", {}), ranges)
                buttons.update(t["path"] for t in answer.get("texts", []) if "click" in t)
                if answer.get("done"):
                    ended += left_after_end == 5
                    left_after_end -= 1  # Going on for a moment: much goes wrong just after the end.
                if played >= until or not left_after_end:
                    break
                if played >= style["until"]:
                    style = fuzzer.style()
                    style["until"] += played
                step = fuzzer.step(style, answer.get("texts", []))
                pressed.update(step.get("actions", []))
                if "mouse" in step:
                    pressed.update(t["path"] for t in answer.get("texts", []) if t.get("click") == {k: step["mouse"][k] for k in "xy"})
                steps.append(step)
                played += step["frames"]
                answer = fuzzer.ask(step, look=True)
    finally:
        fuzzer.close()

    result.data.update({"seconds": round(played / FPS), "attempts": attempts, "reached_the_end": ended, "state": ranges})
    if quits:
        result.data["quit_by_itself"] = quits
    never = sorted((buttons | {a for a in fuzzer.actions if not a.startswith("ui_")}) - pressed)
    if never:
        result.data["never_used"] = never
    if not ranges:
        result.next.append("Give the game agent_state(), agent_done() and agent_rules(), so that more than errors is found. See docs/playing.md.")
    elif not found:
        result.next.append("Look at data.state: what stayed the same was never reached. Give the game agent_rules() to find more, see docs/testing.md.")


def _keep(fuzzer: Fuzzer, result: Result, found: list[dict[str, Any]], p: dict[str, Any], steps: list[dict[str, Any]], project: Path, keep: bool) -> None:
    """Looks for the shortest way to a problem and writes it down as a game that can be played again."""
    expect = p.pop("expect", None)
    if expect:  # The engine sees nothing wrong here, so the game has to be asked.
        steps = [*steps, {"expect": expect}]
        wanted = ("not_as_expected", next(iter(expect)))
    else:
        wanted = _kind(p)
    most = 4 if p["code"] == "timeout" else MOST_REPLAYS  # A game that hangs takes the whole time limit, each time.
    short = steps[: fuzzer.replay(steps, wanted, fresh=True)]
    if len(short) > 1:
        shorter = fuzzer.shorten(short, wanted, most)
        short = shorter if fuzzer.replay(shorter, wanted, fresh=True) else short
    result.problems.append(p)
    if not short:
        p["hint"] = (p.get("hint", "") + " It did not happen again in a new game with the same input. Does the game use the clock, or keep something after a reset?").strip()
        found.append({"message": p["message"], "repeats": False})
        return
    name = _name(p, project)
    tests = keep and p["severity"] == "error"
    path = (project / "tests" if tests else output_folder(project) / "found") / (name + ENDING)
    recording = {**{k: v for k, v in fuzzer.start.items() if v}, "found": p["message"], "steps": short}
    write(path, recording)
    place = f"res://{path.relative_to(project).as_posix()}"
    found.append({"message": p["message"], "repeats": True, "test": place, "seconds": round(sum(s.get("frames", 0) for s in short) / FPS, 2), "steps": short if len(json.dumps(short)) < 1500 else len(short)})
    if tests and len(result.next) < 3:
        result.next.append(f'./bouldercat test "{project}" --filter {name}')
