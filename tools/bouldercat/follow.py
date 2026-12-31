"""Tells how values go while a game runs, and which line of a script changed one. For `debug --watch` and `debug --changes`.

A change is looked for in two runs, which are the same because the seed is. The first runs at full speed and finds the frame.
The second goes line by line through that frame alone, so a long game takes no longer than a short one.
"""

from __future__ import annotations

import base64
import difflib
import json
import math
import re
import time
from pathlib import Path
from typing import Any, Callable, Iterator

from .debug import MOST_CALLS, Debugger
from .project import FPS, HARNESS, Game
from .result import EXIT_USAGE, Result, Stop

MOST_ROWS = 200  # That are told.
OWN = HARNESS.parent.as_posix() + "/"
_CHANGE = re.compile(r"^\s*(?P<name>[^<>=!]+?)\s*(?:(?P<sign>==|=|!=|<=|>=|<|>)\s*(?P<value>.+?))?\s*$")
# What moves something without naming what it changes.
_MOVERS = {
    r"velocity": r"\bmove_and_slide\s*\(",
    r"(?:global_)?(?:position|transform|rotation|rotation_degrees|basis|quaternion)": r"\b(?:move_and_\w+|move_local_\w+|translate\w*|global_translate|look_at\w*|rotate\w*|global_rotate|apply_scale|reparent|(?:global_)?(?:position|transform|rotation|basis|quaternion)(?:_degrees)?(?:\.\w+)*\s*[-+*/]?=(?!=))",
    r"(?:linear|angular)_velocity": r"\bapply_\w+\s*\(",
    r"size|(?:global_)?position|offset_\w+|anchor_\w+": r"\bset_\w*(?:size|position|preset|anchor|offset)\w*\s*\(",
    r"visible": r"\b(?:show|hide|popup\w*)\s*\(",
    r"": r"\b(?:queue_free|free)\s*\(",  # Whether the node is there.
}


def _value(text: str) -> Any:
    try:
        return json.loads(text)
    except ValueError:
        return text.strip("'")


def _messages(game: Game, steps: list[dict[str, Any]], timeout: float) -> Iterator[dict[str, Any]]:
    waiting = list(steps)
    for message in game.messages(timeout):
        if message["event"] in ("observation", "error"):
            game.send(_next(waiting))
        yield message


def _next(waiting: list[dict[str, Any]]) -> dict[str, Any]:
    return {"nodes": False, **waiting.pop(0)} if waiting else {"cmd": "quit"}


def _watch(result: Result, game: Game, steps: list[dict[str, Any]], timeout: float, hear: Callable[[dict[str, Any]], None]) -> dict[str, dict[str, Any]]:
    """Plays the game to its end. Gives what each name turned out to be: {"whole", "by"}."""
    known: dict[str, dict[str, Any]] = {}
    done = False
    try:
        for message in _messages(game, steps, timeout):
            kind = message["event"]
            if kind == "fatal":
                raise Stop("harness_failed", message["message"])
            if kind == "error":
                result.problem("bad_step", message["message"], hint="Nothing was done for this step. See docs/playing.md.")
            elif kind == "quit":
                done = True
                result.problem("game_quit", f"The game quit by itself after {message['frames']} frames.", severity="warning", hint="Something in it calls get_tree().quit().")
            elif kind == "result":
                done = True
            elif kind == "known":
                known[message["name"]] = message
            elif kind == "unknown":
                _tell_unknown(result, message)
            else:
                hear(message)
        game._ended(done)
    finally:
        game.stop()
    return known


def _tell_unknown(result: Result, message: dict[str, Any]) -> None:
    name, node, has = message["name"], message["node"], message["has"]
    path, _, rest = name.partition(":")
    if node:
        first = re.split(r"[:.]", rest)[0]
        near = difflib.get_close_matches(first, has, 3, 0.6)
        what = f"{node} has no '{rest}'." if first not in has else f"'{first}' of {node} has no part '{rest[len(first) + 1:]}'."
        hint = "A part is a name such as x, a place in a list, or a key." if first in has else f"Did you mean {path}:{near[0]}?" if near else f"It has, among others: {', '.join(has[:20])}."
    else:
        ends = {p.rsplit("/", 1)[-1]: p for p in reversed(has)}
        near = [ends[n] for n in difflib.get_close_matches(path.rsplit("/", 1)[-1], ends, 3, 0.6)]
        what = f"The game never had a node '{path}'" + ("." if rest else ", and agent_state() doesn't tell it either.")
        hint = f"Did you mean {near[0]}{':' + rest if rest else ''}?" if near else f"It has, among others: {', '.join(has[:12])}. A property is written behind its node: Player:health." if has else ""
    result.problem("watch_unknown", what, hint=hint)


def _written(value: Any) -> str:
    if isinstance(value, float) and value == int(value) and abs(value) < 1e15:
        return str(int(value))
    text = value if isinstance(value, str) else json.dumps(value, ensure_ascii=False)
    return text if len(text) <= 120 else f"{text[:120]}..."


def table(result: Result, engine: str, project: Path, names: list[str], *, every: int, everything: bool, job: dict[str, Any], steps: list[dict[str, Any]], size: str, timeout: float) -> None:
    rows: list[dict[str, Any]] = []
    known = _watch(result, Game(engine, project, {**job, "follow": {"names": names, "every": every, "all": everything}}, result, size=size), steps, timeout, lambda m: rows.append(m) if m["event"] == "row" else None)
    if not known:
        return
    names = [known[n]["whole"] if n in known and known[n]["whole"] != "agent_state" else n for n in names]
    lines = [" | ".join(["frame", *names])]
    test = ""
    for row in rows[:MOST_ROWS]:
        if row["test"] != test:
            test = row["test"]
            lines.append(f"{test}:")
        lines.append(" | ".join([str(row["frame"]), *(_written(v) for v in row["values"])]))
    result.data["table"] = lines
    ranges = {}
    for i, name in enumerate(names):
        numbers = [(row["values"][i], row["frame"]) for row in rows if isinstance(row["values"][i], (int, float)) and not isinstance(row["values"][i], bool)]
        if numbers:
            (low, first), (high, second) = min(numbers), max(numbers, key=lambda n: (n[0], -n[1]))
            ranges[name] = f"{_written(low)} (frame {first}) to {_written(high)} (frame {second})" if low != high else f"always {_written(low)}"
    if ranges:
        result.data["ranges"] = ranges
    if len(rows) > MOST_ROWS:
        result.next.append(f"These are the first {MOST_ROWS} of {len(rows)} rows. --every {every * math.ceil(len(rows) / MOST_ROWS)} shows the whole time in fewer rows.")
    if len(rows) == 1:
        result.next.append("Nothing changed in the whole run. Does the game need input? Give --steps, as for play.")
    elif rows:
        result.next.append(f'Which line changes it: ./bouldercat debug "{project}" --changes "{names[0]}"')


def _score(text: str, name: str) -> int:
    """How much a line looks as if it changes this property: 3 surely, 2 maybe, 1 it only looks."""
    first = re.split(r"[:.]", name)[0]
    word = re.escape(first)
    if first and re.search(rf"(?<!\w){word}(?:\.\w+|\[[^\]]*\])*\s*(?:[-+*/%&|^]|\*\*|<<|>>)?=(?!=)|(?<!\w){word}(?:\.\w+|\[[^\]]*\])*\.\w+\(|\bset(?:_deferred|_indexed)?\(\s*&?[\"']{word}\b|\bset_{word}\w*\(", text):
        return 1 if re.match(r"(?:return|if|elif|while|for|match)\b", text) else 3
    if any(re.fullmatch(of, first) and re.search(mover, text) for of, mover in _MOVERS.items()):
        return 3
    return 2 if "(" in text else 1


def _game_calls(d: Debugger, lines: list[str]) -> list[dict[str, Any]]:
    from .debug import _CALL

    return [{"function": m[4], "file": m[2], "line": int(m[3]), "text": d.text(m[2], int(m[3])), "number": int(m[1])} for m in map(_CALL.match, lines) if m and not m[2].replace("\\", "/").startswith(OWN)]


def _who(before: list[dict[str, Any]], after: list[dict[str, Any]], same_object: bool, name: str, movers: list[str]) -> tuple[dict[str, Any] | None, bool]:
    """Which of the calls that were running changed it, and whether that is sure. None when the engine did it."""
    if not before:
        return None, True
    a, b = [(c["file"], c["function"]) for c in reversed(before)], [(c["file"], c["function"]) for c in reversed(after)]
    shared = 0
    while shared < min(len(a), len(b)) and a[shared] == b[shared]:
        shared += 1
    if shared == len(a) and (len(b) > len(a) or same_object):
        return before[0], True  # Still in that function, or it called another one.
    # Its function is done. Either its last line did it, or the rest of the line that had called it.
    going_on = shared > 0 and (len(b) < len(a) or shared < len(a))
    choice = before[: len(a) - shared + 1] if going_on else before
    best = max(choice, key=lambda c: (_score(c["text"], name), -choice.index(c)))
    if going_on or _score(best["text"], name) == 3:
        return best, True
    return (None, True) if movers or _score(best["text"], name) == 1 else (best, False)


def _step_through(d: Debugger, follower: str, change: dict[str, Any], name: str, waiting: list[dict[str, Any]]) -> list[dict[str, Any]]:
    """Goes line by line through half a frame, from just after a look to the next one, and tells what changed the value."""
    found: list[dict[str, Any]] = []
    before: list[dict[str, Any]] = []
    value, me = change["from"], ""
    while True:
        answers = d.ask("bt", "p str(self.get_instance_id())", f"p instance_from_id({follower}).now()")
        calls = _game_calls(d, answers[0])
        now_me = answers[1][-1] if answers[1] else ""
        try:
            looks, now = json.loads(base64.b64decode(json.loads(answers[2][-1])))
        except (IndexError, ValueError, TypeError):
            looks, now = change["look"] - 1, value  # In a static function nothing can be asked.
        if now != value:
            one: dict[str, Any] = {"from": value, "to": now}
            who, sure = _who(before, calls, me == now_me, name, change["engine"])
            if who is None:
                one["engine"] = change["engine"] or ["not a line of a script: " + ("the physics, or input" if change["during"] == "physics" else "a tween, the layout of a container, or something that was put off with set_deferred")]
                if before:
                    one["after"] = f"{before[0]['file']}:{before[0]['line']}"
            else:
                if "variables" not in who and calls and (who["file"], who["function"]) == (calls[0]["file"], calls[0]["function"]):
                    d.variables(calls[:1])
                    who["variables"] = calls[0].get("variables", {})
                one.update({k: who[k] for k in ("file", "line", "text", "function")})
                if who.get("variables"):
                    one["variables"] = who["variables"]
                rest = before[before.index(who) + 1 :]
                if rest:
                    one["called_from"] = [f"{c['function']} ({c['file']}:{c['line']})" for c in rest[:MOST_CALLS]]
                if not sure:
                    one["sure"] = False
            found.append(one)
            value = now
        change["lines_run"] = change.get("lines_run", 0) + bool(calls)
        if looks >= change["look"]:
            return found
        if calls and _score(calls[0]["text"], name) == 3:
            d.variables(calls[:1])
        if calls or answers[0]:
            before, me = calls, now_me
        d.write("s")
        while (heard := d.wait())[0] != "stop":
            if heard[0] == "ended":
                return found
            if heard[1]["event"] in ("observation", "error"):
                d.game.send(_next(waiting))


def changes(result: Result, engine: str, project: Path, text: str, *, hits: int, job: dict[str, Any], steps: list[dict[str, Any]], size: str, timeout: float) -> None:
    asked = _CHANGE.match(text)
    if not asked:
        raise Stop("usage", f"'{text}' is not a name with a condition.", 'Write --changes Player:health, or --changes "Player:health < 1" for the moment at which that begins to hold.', EXIT_USAGE)
    name, sign = asked["name"], asked["sign"]
    follow = {"names": [name], "changes": True, "most": hits, "condition": {"=" if sign == "==" else sign: _value(asked["value"])} if sign else {}}
    seen: list[dict[str, Any]] = []
    last: dict[str, Any] = {}
    began = time.monotonic()
    known = _watch(result, Game(engine, project, {**job, "follow": follow}, result, size=size), steps, timeout, lambda m: seen.append(m) if m["event"] == "change" else last.update(m) if m["event"] == "last" else None)
    if name not in known:
        return
    whole = known[name]["whole"]
    if whole == "agent_state":  # Look at what is behind it, because that is what a line changes.
        behind, told = _behind(project, name, known[name]["by"])
        if not behind:
            raise Stop("usage", f"{name} is what agent_state() tells{told}. To find who changes it, name the node and the property.", "Such as --changes Player:health.", EXIT_USAGE)
        return changes(result, engine, project, text.replace(name, behind, 1), hits=hits, job=job, steps=steps, size=size, timeout=timeout)
    result.data["name"] = whole
    if not seen:
        now = _written(last.get("value")) if last.get("there", True) else "gone"
        between = f", and went from {_written(last['low'])} to {_written(last['high'])}" if last.get("low") != last.get("high") else ""
        if not sign:
            message = f"{whole} stayed {now}." if ":" in name else f"{whole} stayed there."
        elif last.get("held"):
            message = f"{whole} {sign} {asked['value']} held from the beginning."
        else:
            message = f"{whole} {sign} {asked['value']} never began to hold. It is {now} at the end{between}."
        result.problem("never_changed", message, hint="Does it need input, or more time? Give --steps as for play, --test, or more --seconds. What is changed and put back within one frame isn't seen.")
        return
    first_run = time.monotonic() - began
    stop_at = [c["look"] - 1 for c in seen]
    hand_over = next(n for n, line in enumerate((HARNESS.parent / "follow.gd").read_text(encoding="utf-8").splitlines(), 1) if "The line at which it stops" in line)
    debugger = Debugger(engine, project, {**job, "follow": {**follow, "stop_at": stop_at}}, Result("debug"), [], size=size, timeout=timeout, arguments=["--breakpoints", f"{OWN}follow.gd:{hand_over}".replace(" ", "%20")])
    began, waiting = time.monotonic(), list(steps)
    todo, follower = list(seen), "0"
    try:
        while todo:
            kind, what = debugger.wait()
            if kind == "ended":
                break
            if kind == "message":
                if what["event"] in ("observation", "error"):
                    debugger.game.send(_next(waiting))
                elif what["event"] == "following":
                    follower = what["id"]
                continue
            if what.startswith("Breakpoint"):
                change = todo.pop(0)
                change["lines"] = _step_through(debugger, follower, change, name.partition(":")[2], waiting)
            if todo:
                debugger.write("c")
    except TimeoutError:
        result.problem("timeout", f"The game wasn't done within {timeout:.0f} seconds. The run was stopped.", hint="Pass --timeout, or fewer --hits.")
    except EOFError:
        pass
    finally:
        debugger.game.stop()
    result.data["changes"] = []
    for change in seen:
        one = {"frame": change["frame"], "from": change["from"], "to": change["to"], "by": change.get("lines", [])}
        if change["test"]:
            one["test"] = change["test"]
        result.data["changes"].append(one)
        if not one["by"]:
            result.problem("change_not_found", f"In frame {change['frame']} {whole} went from {_written(change['from'])} to {_written(change['to'])}, but not in the second run.", severity="warning", hint="Something differs from run to run, such as the clock or a network. Use the seeded random numbers of Godot: randi(), randf().")
    result.data["looked_at"] = {"lines": sum(c.get("lines_run", 0) for c in seen), "seconds": round(first_run + time.monotonic() - began, 1), "seconds_without": round(first_run, 1)}
    place = next((line for c in seen for line in reversed(c.get("lines", [])) if line.get("file")), None)
    if place:
        result.next.append(f'What every variable is there: ./bouldercat debug "{project}" --at {place["file"].removeprefix("res://")}:{place["line"]} --trace 5')


def _behind(project: Path, name: str, node: str) -> tuple[str, str]:
    """The node and the property that agent_state() gets this from, or nothing with how it does it."""
    how = ""
    for path in sorted(project.rglob("*.gd")):
        text = path.read_text(encoding="utf-8-sig", errors="replace") if ".godot" not in path.parts and "addons" not in path.parts else ""
        if "func agent_state" not in text:
            continue
        text = text[text.index("func agent_state") :]
        found = list(re.finditer(rf"""["']?\b{re.escape(name)}\b["']?\s*(?::=|[:=])\s*([^,}}\n]+)""", text))
        if found:  # The one that is the least deep in brackets: not that of a part of the state.
            best = min(found, key=lambda m: sum(text.count(c, 0, m.start()) for c in "([{") - sum(text.count(c, 0, m.start()) for c in ")]}"))
            how = best[1].strip()
            if simple := re.fullmatch(r"(?:\$([\w/]+)\.)?([A-Za-z_]\w*(?:\.\w+)*)", how):
                return f"{node}{'/' + simple[1] if simple[1] else ''}:{simple[2]}", ""
            how = f" ({path.relative_to(project).as_posix()}: {how[:80]})"
    return "", how
