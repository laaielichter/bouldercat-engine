"""The one shape in which every command answers. See schemas/result.schema.json."""

from __future__ import annotations

import json
import os
import re
import secrets
import shutil
import tempfile
import weakref
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

REPO = Path(__file__).resolve().parents[2]
COMMAND = os.environ.get("BOULDERCAT_COMMAND", "./bouldercat")  # How it was called. The npm package has another name for it.

EXIT_OK = 0
EXIT_PROBLEMS = 1  # The command ran and found errors.
EXIT_USAGE = 2  # The command was called in the wrong way.
EXIT_MISSING = 3  # Something it needs isn't there, such as the engine.


def usable_cores() -> int:
    """Processor threads this program may use. A container or a taskset often allows fewer than the computer has."""
    count = len(os.sched_getaffinity(0)) if hasattr(os, "sched_getaffinity") else os.cpu_count() or 1
    try:
        limit, period = Path("/sys/fs/cgroup/cpu.max").read_text(encoding="ascii").split()
        count = min(count, max(1, round(int(limit) / int(period))))
    except (OSError, ValueError):
        pass  # Not Linux, or no limit ("max").
    return max(1, count)


def as_called(text: str) -> str:
    """Text of ours, with the commands in it written so that they work for whoever called."""
    return re.sub(r"\./bouldercat(?![\w/-])", lambda _: COMMAND, text)


class TemporaryFolder:
    """Like tempfile.TemporaryDirectory, but also usable in the sandbox of an agent on Windows. Since Python 3.12.4 the folders
    of tempfile are closed there to everyone but the user, and such a sandbox counts as someone else. The folder of the user
    that holds them is closed to others already."""

    def __init__(self) -> None:
        if os.name == "nt":
            self.name = os.path.join(tempfile.gettempdir(), f"bouldercat_{secrets.token_hex(8)}")
            os.mkdir(self.name)
        else:
            self.name = tempfile.mkdtemp(prefix="bouldercat_")
        self.cleanup = weakref.finalize(self, shutil.rmtree, self.name, ignore_errors=True)

    def __enter__(self) -> str:
        return self.name

    def __exit__(self, *_: object) -> None:
        self.cleanup()


class Stop(Exception):
    """Ends a command, mostly with a single problem."""

    def __init__(self, code: str, message: str, hint: str = "", exit_code: int = EXIT_MISSING, problems: list[dict[str, Any]] | None = None):
        super().__init__(message)
        self.code, self.message, self.hint, self.exit_code = code, message, as_called(hint), exit_code
        self.several = problems or []

    @property
    def problems(self) -> list[dict[str, Any]]:
        return self.several or [{"severity": "error", "code": self.code, "message": self.message, **({"hint": self.hint} if self.hint else {})}]


@dataclass
class Result:
    command: str
    data: dict[str, Any] = field(default_factory=dict)
    problems: list[dict[str, Any]] = field(default_factory=list)
    next: list[str] = field(default_factory=list)
    exit_code: int | None = None

    def problem(self, code: str, message: str, *, severity: str = "error", file: str = "", line: int = 0, hint: str = "", count: int = 1, test: str = "") -> None:
        entry: dict[str, Any] = {"severity": severity, "code": code, "message": message}
        if file:
            entry["file"] = file
        if line:
            entry["line"] = line
        if hint:
            entry["hint"] = as_called(hint)
        if count > 1:
            entry["count"] = count
        if test:
            entry["test"] = test
        self.problems.append(entry)

    @property
    def ok(self) -> bool:
        return not any(p["severity"] == "error" for p in self.problems)

    @property
    def code(self) -> int:
        if self.exit_code is not None:
            return self.exit_code
        return EXIT_OK if self.ok else EXIT_PROBLEMS

    def as_dict(self) -> dict[str, Any]:
        return {"ok": self.ok, "command": self.command, "data": self.data, "problems": self.problems, "next": [as_called(n) for n in self.next]}

    def as_json(self) -> str:
        return json.dumps(self.as_dict(), ensure_ascii=False, indent=1)

    def as_text(self) -> str:
        lines = [f"{self.command}: {'ok' if self.ok else 'problems found'}"]
        for p in self.problems:
            place = f"{p['file']}:{p.get('line', 0)}: " if p.get("file") else ""
            lines.append(f"  {p['severity']}: {place}{p['message']} [{p['code']}]")
            if p.get("called_from"):
                lines.append(f"    called from: {', '.join(p['called_from'])}")
            if p.get("values"):
                lines.append(f"    values: {json.dumps(p['values'], ensure_ascii=False)}")
            if p.get("hint"):
                lines.append(f"    hint: {p['hint']}")
        for key, value in self.data.items():
            lines.append(f"  {key}: {value if isinstance(value, (str, int, float)) else json.dumps(value, ensure_ascii=False)}")
        lines += [f"  next: {as_called(n)}" for n in self.next]
        return "\n".join(lines)


def together(answers: list[tuple[Any, list[dict[str, Any]]]], what: str) -> list[dict[str, Any]]:
    """The problems of several runs, such as one for each seed. What went wrong in more than one is told once, and tells where."""
    found: dict[tuple[Any, ...], tuple[dict[str, Any], list[str]]] = {}
    for name, problems in answers:
        for p in problems:
            # The numbers in a message may differ, such as a time or a place.
            found.setdefault((p["severity"], p["code"], p.get("test"), p.get("file"), p.get("line"), re.sub(r"\d[\d.]*", "", p["message"])), (p, []))[1].append(str(name))
    result = []
    for p, names in found.values():
        if len(names) < len(answers):
            listed = ", ".join(names[:8]) + (f" and {len(names) - 8} more" if len(names) > 8 else "")
            p = {**p, "message": f"{p['message']} (with {what} {listed}, not with the {'other' if len(answers) - len(names) == 1 else 'others'})"}
        result.append(p)
    return result
