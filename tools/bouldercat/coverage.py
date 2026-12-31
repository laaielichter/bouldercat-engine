"""Which lines of the scripts ran while the tests played, and which functions no test ever called.

The debugger of Godot stops at each line once, the first time that it runs. After that the line costs nothing anymore.
"""

from __future__ import annotations

import itertools
import json
import os
import re
import tempfile
from collections.abc import Callable, Iterator
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .format import _TOKEN
from .result import Result
from .scenes import _walk

VARIABLE = "BOULDERCAT_COVERAGE"  # Tells the harness which file has the lines.
MOST = 40  # Of the functions and of the places that are told.
_STOP = re.compile(r"^\*Frame 0 - (.*):(\d+) in function '")
_DONE = "Removed breakpoint at "  # What the debugger says to delete.
_HARNESS = "BOULDERCAT_COVERAGE "  # Before the number that the harness has as an object.


@dataclass
class _Statement:
    line: int
    indent: int
    text: str  # Its first line.
    inside: str = ""  # The line that begins the function without a name in which it is, when that stands between brackets.
    words: list[str] = field(default_factory=list)
    below: list[_Statement] = field(default_factory=list)

    def head(self) -> list[str]:
        """Without notes such as @onready, and without static."""
        words = self.words
        while words and (words[0].startswith("@") or words[0] == "static"):
            words = words[1:]
            if words[:1] == ["("]:
                words = words[_end(words, 0) + 1:]
        return words


@dataclass
class _Function:
    name: str
    line: int
    lines: list[int]  # Of every statement in it that can run.
    body: list[_Statement]


def _end(words: list[str], start: int) -> int:
    """Where the bracket closes that opens at start."""
    depth = 0
    for i in range(start, len(words)):
        depth += (words[i] in ("(", "[", "{")) - (words[i] in (")", "]", "}"))
        if depth == 0:
            return i
    return len(words) - 1


def _inline(words: list[str]) -> bool:
    """Whether something stands behind the : that ends the head of a block."""
    depth = 0
    for i, word in enumerate(words):
        depth += (word in ("(", "[", "{")) - (word in (")", "]", "}"))
        if word == ":" and depth == 0 and not (i > 1 and words[0] in ("var", "for") and words[i - 1] == words[1]):  # Not the one before a type.
            return i < len(words) - 1
    return False


def _statements(text: str) -> list[_Statement]:
    """The statements of a script as a tree: those of a block stand below the one that opens it."""
    top: list[_Statement] = []
    parents: list[_Statement] = []
    # A function without a name can stand between brackets. Then its lines are statements, and after it the one around it goes on.
    around: list[tuple[_Statement, int, int, str]] = []  # That one, how deep in brackets it was, how far that line goes in, and the line.
    now: _Statement | None = None
    lines = text.splitlines()
    depth, number, begin, space, first, on = 0, 1, 0, "", True, False
    nameless = -1  # Where in the words of this statement the last func is.
    for found in _TOKEN.finditer(text if text.endswith("\n") else text + "\n"):
        kind, value = found.lastgroup, found[0]
        if kind == "space":
            space = value
        elif kind == "on":
            on = True
        elif kind == "line":
            if now and nameless >= 0 and now.words[-1] == ":" and _end(now.words, nameless + now.words[nameless:].index("(")) < len(now.words) - 1 and _balanced(now.words[nameless:]):
                if depth:
                    around.append((now, depth, begin, lines[number - 1].strip()))
                now, depth = None, 0
            elif depth == 0 and not on:
                now = None
            number, space, first, on = number + 1, "", True, False
        elif kind == "comment":
            if now and now.line == number:
                now.text = now.text.removesuffix(value.strip()).rstrip()
        else:
            if first:
                first, begin = False, len(space.replace("\ufeff", "").expandtabs(4))
                while around and begin <= around[-1][2]:
                    now, depth, nameless = *around.pop()[:2], -1
            if value in (")", "]", "}") and depth == 0 and around:
                now, depth, nameless = *around.pop()[:2], -1
            if now is None:
                while parents and parents[-1].indent >= begin:
                    parents.pop()
                now, nameless = _Statement(number, begin, lines[number - 1].strip()), -1
                if around and parents and parents[-1] is around[-1][0]:
                    now.inside = around[-1][3]
                (parents[-1].below if parents else top).append(now)
                parents.append(now)
            if kind == "sign":
                depth += (value in "([{") - (value in ")]}")
            if value == "func" and now.head():
                nameless = len(now.words)
            now.words.append(value)
            number += value.count("\n")
    return top


def _balanced(words: list[str]) -> bool:
    return sum((w in ("(", "[", "{")) - (w in (")", "]", "}")) for w in words) == 0


def _can_run(statement: _Statement, above: _Statement | None) -> bool:
    words = statement.head()
    return bool(words) and words != ["else", ":"] and not (above and above.head()[:1] == ["match"])


def _lines(body: list[_Statement], above: _Statement | None = None) -> Iterator[int]:
    for statement in body:
        if _can_run(statement, above):
            yield statement.line
        yield from _lines(statement.below, statement)


def functions(text: str) -> list[_Function]:
    result: list[_Function] = []

    def look(statements: list[_Statement], inside: str) -> None:
        for statement in statements:
            words = statement.head()
            if words[:1] == ["class"] and len(words) > 1:
                look(statement.below, f"{inside}{words[1]}.")
            elif words[:1] == ["func"] and len(words) > 1:
                add(f"{inside}{words[1]}", statement, words)
            elif words[:1] == ["var"] and len(words) > 1:
                for part in statement.below:
                    if part.words[:1] in (["get"], ["set"]) and (part.below or _inline(part.words)):
                        add(f"{inside}{words[1]}.{part.words[0]}", part, part.words)

    def add(name: str, statement: _Statement, words: list[str]) -> None:
        body = statement.below or ([statement] if _inline(words) else [])
        if body:
            result.append(_Function(name, statement.line, sorted(set(_lines(statement.below))) or [statement.line], statement.below))

    look(_statements(text), "")
    return result


class Coverage:
    """What ran in all games that got it."""

    def __init__(self, project: Path):
        self.functions: dict[str, list[_Function]] = {}
        for path in _walk(project):
            place = path.relative_to(project)
            if path.suffix != ".gd" or place.parts[0] in ("addons", "tests") or path.name.startswith("test_"):
                continue
            found = functions(path.read_text(encoding="utf-8-sig", errors="replace"))
            if found:
                self.functions[f"res://{place.as_posix()}"] = found
        self.left = {(file, line) for file, found in self.functions.items() for function in found for line in function.lines}
        self.total = len(self.left)
        self.harness = "0"
        handle, self.path = tempfile.mkstemp(prefix="bouldercat_", suffix=".json")
        os.close(handle)

    def __enter__(self) -> Coverage:
        return self

    def __exit__(self, *_: object) -> None:
        Path(self.path).unlink(missing_ok=True)

    def environment(self) -> dict[str, str]:
        """Where the next game finds the lines that didn't run yet."""
        lines: dict[str, list[int]] = {}
        for file, line in sorted(self.left):
            lines.setdefault(file, []).append(line)
        Path(self.path).write_text(json.dumps(lines), encoding="utf-8")
        return {VARIABLE: self.path}

    def took(self, line: str, tell: Callable[..., None]) -> bool:
        """Whether a line of output is about these stops. At each the game stands still, at a line that it reached for the first
        time. It goes on without stopping there again. Several threads can stand still at once, so this waits for no answer.
        """
        stop = _STOP.match(line)
        if stop:
            file, number = stop[1], int(stop[2])
            self.left.discard((file, number))
            # The command delete can't read a path with a space.
            tell(f"p instance_from_id({self.harness}).forget_line({json.dumps(file)}, {number})" if " " in file else f"delete {file}:{number}", "c")
        elif line.startswith(_HARNESS):
            self.harness = line.removeprefix(_HARNESS).strip()
        return bool(stop) or line.startswith((_HARNESS, _DONE, 'Enter "help"'))

    def tell(self, result: Result) -> None:
        reached = self.total - len(self.left)
        never: list[dict[str, Any]] = []
        parts: list[dict[str, Any]] = []
        scripts: list[dict[str, Any]] = []
        for file, found in self.functions.items():
            lines = sum(len(f.lines) for f in found)
            left = sum((file, line) in self.left for f in found for line in f.lines)
            if left:
                scripts.append({"file": file, "percent": _percent(lines - left, lines), "lines": lines})
            for function in found:
                if all((file, line) in self.left for line in function.lines):
                    never.append({"function": function.name, "file": file, "line": function.line, "lines": len(function.lines)})
                else:
                    parts += [{"function": function.name, "file": file, **part} for part in self._parts(file, function.body, None)]
        answer: dict[str, Any] = {"percent": _percent(reached, self.total), "lines": self.total, "reached": reached, "scripts": sorted(scripts, key=lambda s: s["percent"])[:MOST]}
        for name, all_ in (("never_called", never), ("not_reached", parts)):
            all_.sort(key=lambda one: -one["lines"])
            answer[name] = all_[:MOST]
            if len(all_) > MOST:
                answer[f"more_{name}"] = len(all_) - MOST
        result.data["coverage"] = answer

    def _parts(self, file: str, body: list[_Statement], above: _Statement | None, behind: str = "") -> Iterator[dict[str, Any]]:
        """The blocks and the ends of blocks that never ran, each once, with what it depends on."""
        for inside, together in itertools.groupby(body, key=lambda s: s.inside):
            yield from self._ends(file, list(together), above, inside or behind)

    def _ends(self, file: str, body: list[_Statement], above: _Statement | None, behind: str) -> Iterator[dict[str, Any]]:
        choice = ""
        for i, statement in enumerate(body):
            head = statement.head()[:1]
            told = f"{statement.text} after {choice}" if head == ["else"] and choice else statement.text
            choice = statement.text if head != ["else"] else choice
            inside = list(_lines([statement], above))
            if inside and all((file, line) in self.left for line in inside):
                rest = [line for line in _lines(body[i:], above) if (file, line) in self.left]
                if above and above.head()[:1] == ["match"] or not _can_run(statement, above):  # The other blocks beside it can have run.
                    yield {"line": inside[0], "lines": len(inside), "behind": told}
                elif i == 0 and above:
                    yield {"line": inside[0], "lines": len(rest), "behind": behind}
                    return
                else:
                    yield {"line": inside[0], "lines": len(rest), "after": body[i - 1].text}
                    return
            else:
                yield from self._parts(file, statement.below, statement, told)


def _percent(part: int, whole: int) -> float:
    return round(100.0 * part / whole, 1) if whole else 100.0
