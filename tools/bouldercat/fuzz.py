"""Plays a game at random, to find mistakes nobody thought of. Each one is made as short as possible and kept as a test."""

from __future__ import annotations

import json
import math
import random
import re
from pathlib import Path
from typing import Any

from .network import Players, begin
from .project import FPS, Session, output_folder
from .recording import ENDING, write
from .result import Result

KEYS = ["Left", "Right", "Up", "Down", "Space", "Enter", "Escape", "A", "D", "W", "S", "E"]
MOST_FOUND = 10
MOST_REPLAYS = 300  # For one mistake. A number and not a time, so that the same seed gives the same answer.
MOST_REPLAYS_TOGETHER = 100  # Several games take longer to start, and to play.
MOST_FRAMES_TOGETHER = 3 * 60 * FPS  # And so much of the game in all of those together.
NOT_OF_THE_GAME = {"unknown_action", "unknown_key"}
INPUT = ("mouse", "keys", "actions", "net", "leave", "join")
QUIET = 2 * FPS  # After this long without input and with a good connection, everybody must know the same.


def _kind(p: dict[str, Any]) -> tuple[Any, ...]:
    """When two problems count as the same: the place, or without one the text, with other numbers in it."""
    if p["code"] == "not_as_expected":
        return (p["code"], p["message"].split(" is ")[0])
    if p["code"] == "not_the_same":
        return (p["code"], p["message"].split("'")[1])
    return (p["code"], p["file"], p["line"]) if p.get("line") else (p["code"], p.get("file", ""), re.sub(r"-?\d+(\.\d+)?", "#", p["message"]))


class Fuzzer:
    def __init__(self, engine: str, project: Path, *, scene: str, size: str, seed: int, timeout: float, together: dict[str, Any]):
        self.engine, self.project, self.timeout = engine, project, timeout
        self.start = {"scene": scene, "size": size, **{k: v for k, v in together.items() if v is not None and v is not False and (k, v) != ("players", 0)}}
        self.together = bool(together.get("players"))
        self.same = False  # Whether the game tells what must be the same for all players.
        self.random = random.Random(seed)
        self.session: Session | Players | None = None
        self.actions: list[str] = []
        self.size = [1152.0, 648.0]
        self.replays = self.replayed = 0  # How often, and how many frames in all.

    def close(self) -> None:
        if self.session:
            self.session.close()
            self.session = None

    def open(self) -> dict[str, Any]:
        """The first answer of a new game."""
        self.close()
        self.session = begin(self.engine, self.project, timeout=self.timeout, **self.start)
        first = self.session.first
        self.actions, self.size, self.same = first.get("actions", self.actions), first.get("size", self.size), bool(first.get("same"))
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

    def step_together(self, styles: dict[str, dict[str, Any]], players: dict[str, Any]) -> dict[str, Any]:
        """Everybody does something of its own. Now and then a connection gets bad, or somebody leaves or comes."""
        assert isinstance(self.session, Players)
        chance, there = self.random.random(), list(self.session.games)
        clients = [name for name in there if name != "server" and (name != "1" or "server" in there)]
        if chance < 0.03 and self.session.start["players"] > len(clients) + ("1" in there):
            missing = [str(n + 1) for n in range(self.session.start["players"]) if str(n + 1) not in there]
            return {"frames": FPS, "join": missing[:1]}
        if chance < 0.04 and len(clients) > 1:
            return {"frames": FPS, "leave": [self.random.choice(clients)]}
        step: dict[str, Any] = {"players": {}}
        for name in there:
            style = styles.setdefault(name, self.style())
            part = self.step(style, players.get(name, {}).get("texts", []))
            step["frames"] = min(step.get("frames", 180), part.pop("frames"))
            if name in clients and self.random.random() < 0.04:
                part["net"] = {"ping": self.random.choice([0, 80, 200, 500]), "jitter": self.random.choice([0, 10, 100]), "loss": self.random.choice([0, 1, 10, 30])}
            if part and name != "server":
                step["players"][name] = part
        return step

    def quiet(self) -> dict[str, Any]:
        """Nobody does anything, and the connection is good. What is still different then will never be the same again."""
        return {"frames": QUIET, "net": {"ping": 40, "jitter": 0, "loss": 0}, "same": True}

    # ----------------------------------------------------------------------------------------------------------------------
    # Making it short

    def replay(self, steps: list[dict[str, Any]], wanted: tuple[Any, ...], fresh: bool = False) -> int:
        """Plays steps again, the first of which is a reset. Returns how many it took to get the same problem; 0 is never."""
        self.replays += 1
        if fresh:
            self.close()
        for number, step in enumerate(steps, 1):
            answer = self.ask(step)
            self.replayed += step.get("frames", 1)
            if any(_kind(p) == wanted for p in answer.get("problems", [])):
                return number
            if answer["event"] == "ended":
                break
        return 0

    def enough(self, most: int) -> bool:
        return self.replays >= most or bool(self.together) and self.replayed > MOST_FRAMES_TOGETHER

    def shorten(self, steps: list[dict[str, Any]], wanted: tuple[Any, ...], most: int) -> list[dict[str, Any]]:
        """Leaves out whatever isn't needed: first steps, then input, then time."""
        self.replays = self.replayed = 0
        best = steps

        def try_it(shorter: list[dict[str, Any]], more: int = 0) -> bool:
            nonlocal best
            if self.enough(most + more):
                return False
            count = self.replay(shorter, wanted)
            if count:
                best = shorter[:count]
            return bool(count)

        if len(best) > 1:
            # Perhaps it happens without doing anything.
            quiet = best[-1:] if "same" in best[-1] else []  # That one stays as it is: without that time everything differs.
            try_it([best[0], {"frames": sum(s.get("frames", 1) for s in best[1:len(best) - len(quiet)]) or 1, **{k: v for k, v in best[-1].items() if k == "expect"}}, *quiet])

        def leave_out(size: int) -> None:
            while size >= 1 and not self.enough(most):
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
                if len(joined) > 1 and not any(name in json.dumps(step) for name in ('"mouse"', '"leave"', '"join"')) and "expect" not in last and {**last, "frames": 0} == {**without_expect(step), "frames": 0}:
                    joined[-1] = {**step, "frames": last.get("frames", 1) + step.get("frames", 1)}
                else:
                    joined.append(step)
            if len(joined) < len(best):
                try_it(joined, 10)

        def part_of(at: int, player: str) -> dict[str, Any]:
            """The step, or what one player does in it."""
            step = best[at] if at < len(best) else {}
            return step.get("players", {}).get(player, {}) if player else step

        def try_other(at: int, player: str, part: dict[str, Any] | None) -> bool:
            """With something else in the place of part_of(). None leaves that player out."""
            if at >= len(best):
                return False
            if player:
                others = {k: v for k, v in best[at].get("players", {}).items() if k != player}
                together = {**others, **({player: part} if part else {})}
                part = {**{k: v for k, v in best[at].items() if k != "players"}, **({"players": together} if together else {})}
            return try_it([*best[:at], part or {}, *best[at + 1:]])

        def without_expect(step: dict[str, Any]) -> dict[str, Any]:
            return {k: v for k, v in step.items() if k != "expect"}

        def without_input(step: dict[str, Any]) -> dict[str, Any]:
            return {k: v for k, v in step.items() if k in ("frames", "expect", "same")}

        def leave_out_two() -> bool:
            """Pausing and going on can only be left out together. First the input alone, because the time may matter."""
            used = [n for n in range(1, len(best)) if without_input(best[n]) != best[n]]
            for at, first in enumerate(used):
                for second in used[at + 1:]:
                    pair = (first, second)
                    if try_it([without_input(s) if n in pair else s for n, s in enumerate(best)]) or try_it([s for n, s in enumerate(best) if n not in pair]):
                        return True
            return False

        def leave_out_everywhere() -> None:
            """What nobody needs in the whole game goes first: a player, the mouse, a key. That saves trying it in each step."""
            parts = [part for step in best for part in (step, *step.get("players", {}).values())]
            used = [(name, item) for name in ("actions", "keys") for item in sorted({item for part in parts for item in part.get(name, [])})]
            for player in sorted({name for step in best for name in step.get("players", {})}):
                try_it([_tidy({**step, "players": {k: v for k, v in step["players"].items() if k != player}}) if "players" in step else step for step in best])
            for name in ("net", "mouse", "keys", "actions"):
                if any(name in part for part in parts) and not try_it([step if "same" in step else _without(step, name) for step in best]):
                    for item in [item for of, item in used if of == name]:
                        try_it([_without(step, name, item) for step in best])

        if self.together:
            best = [_tidy(step) for step in best]
            leave_out_everywhere()
        join()
        leave_out((len(best) - 1) // 2)
        join()
        for at in range(len(best) - 1, 0, -1):
            if at >= len(best) or "same" in best[at]:
                continue
            for player in ["", *best[at].get("players", {})]:
                if player and try_other(at, player, None):
                    continue
                for name in INPUT:
                    part = part_of(at, player)
                    if name not in part or try_other(at, player, {k: v for k, v in part.items() if k != name}) or name not in ("keys", "actions"):
                        continue
                    for item in part[name]:
                        part = part_of(at, player)
                        rest = [i for i in part.get(name, []) if i != item]
                        if rest:
                            try_other(at, player, {**part, name: rest})
            low = 0  # This many frames is too few.
            while at < len(best) and best[at].get("frames", 1) - low > 1 and not self.enough(most):
                middle = (low + best[at].get("frames", 1)) // 2
                if not try_it([*best[:at], {**best[at], "frames": middle}, *best[at + 1:]]):
                    low = middle
        while len(best) < 25 and leave_out_two():
            pass
        join()
        leave_out(3)
        return best


def _tidy(step: dict[str, Any]) -> dict[str, Any]:
    """Without players that do nothing."""
    players = {name: part for name, part in step.get("players", {}).items() if part}
    return {**{k: v for k, v in step.items() if k != "players"}, **({"players": players} if players else {})}


def _without(step: dict[str, Any], name: str, item: str = "") -> dict[str, Any]:
    """Without this kind of input, or without one of its items, for everybody."""

    def less(part: dict[str, Any]) -> dict[str, Any]:
        rest = [i for i in part.get(name, []) if i != item] if item else []
        return {**{k: v for k, v in part.items() if k != name}, **({name: rest} if rest else {})}

    return _tidy({**less(step), **({"players": {player: less(part) for player, part in step["players"].items()}} if "players" in step else {})})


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


def fuzz(result: Result, engine: str, project: Path, *, minutes: float, seed: int, scene: str, size: str, keep: bool, timeout: float, **together: Any) -> None:
    fuzzer = Fuzzer(engine, project, scene=scene, size=size, seed=seed, timeout=timeout, together=together)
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
            styles: dict[str, dict[str, Any]] = {}
            quiet = played + (fuzzer.random.choice([4, 10, 25]) if fuzzer.together else 0) * FPS
            until = min(budget, played + min(fuzzer.random.choice([5, 15, 40, 90]) * FPS, budget // 4 + 1))
            style["until"] += played
            while True:
                problems = [p for p in answer.get("problems", []) if p["code"] not in NOT_OF_THE_GAME]
                games = answer["players"] if "players" in answer else {"": answer}
                for name, game in games.items():
                    wrong = _wrong_places(game.get("nodes", []), falling.setdefault(name, {}), sum(s.get("frames", 0) for s in steps))
                    if wrong:
                        problems.append({**wrong, "player": name} if name else wrong)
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
                for game in games.values():
                    _seen(game.get("state", {}), ranges)
                    buttons.update(t["path"] for t in game.get("texts", []) if "click" in t)
                if any(game.get("done") for game in games.values()):
                    ended += left_after_end == 5
                    left_after_end -= 1  # Going on for a moment: much goes wrong just after the end.
                over = played >= until or not left_after_end
                if over and not (fuzzer.same and "same" not in steps[-1]):  # What is different at the end must not go by.
                    break
                if played >= style["until"]:
                    style = fuzzer.style()
                    style["until"] += played
                    styles = {}
                if not fuzzer.together:
                    step = fuzzer.step(style, answer.get("texts", []))
                elif fuzzer.same and (over or played >= quiet):
                    step = fuzzer.quiet()
                    quiet = played + QUIET + fuzzer.random.choice([4, 10, 25]) * FPS
                else:
                    step = fuzzer.step_together(styles, games)
                for name, part in step.get("players", {"": step}).items():
                    pressed.update(part.get("actions", []))
                    if "mouse" in part:
                        pressed.update(t["path"] for t in games.get(name, {}).get("texts", []) if t.get("click") == {k: part["mouse"][k] for k in "xy"})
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
    if fuzzer.together and not fuzzer.same:
        result.next.append("Give the game agent_same(), with the names in agent_state() that must be the same for all players. See docs/multiplayer.md.")
    if not ranges:
        result.next.append("Give the game agent_state(), agent_done() and agent_rules(), so that more than errors is found. See docs/playing.md.")
    elif not found:
        result.next.append("Look at data.state: what stayed the same was never reached. Give the game agent_rules() to find more, see docs/testing.md.")


def _keep(fuzzer: Fuzzer, result: Result, found: list[dict[str, Any]], p: dict[str, Any], steps: list[dict[str, Any]], project: Path, keep: bool) -> None:
    """Looks for the shortest way to a problem and writes it down as a game that can be played again."""
    expect, player = p.pop("expect", None), p.pop("player", "")
    if expect:  # The engine sees nothing wrong here, so the game has to be asked.
        steps = [*steps, {"players": {player: {"expect": expect}}} if player else {"expect": expect}]
        wanted = ("not_as_expected", ("The " if player == "server" else "Player " if player else "") + (f"{player}: " if player else "") + next(iter(expect)))
    else:
        wanted = _kind(p)
    most = 4 if p["code"] == "timeout" else MOST_REPLAYS_TOGETHER if fuzzer.together else MOST_REPLAYS  # A game that hangs takes the whole time limit, each time.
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
