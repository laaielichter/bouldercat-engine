"""The one shape in which every command answers. See schemas/result.schema.json."""

from __future__ import annotations

import json
import os
import secrets
import shutil
import tempfile
import weakref
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

REPO = Path(__file__).resolve().parents[2]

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
    """Ends a command with a single problem."""

    def __init__(self, code: str, message: str, hint: str = "", exit_code: int = EXIT_MISSING):
        super().__init__(message)
        self.code, self.message, self.hint, self.exit_code = code, message, hint, exit_code


@dataclass
class Result:
    command: str
    data: dict[str, Any] = field(default_factory=dict)
    problems: list[dict[str, Any]] = field(default_factory=list)
    next: list[str] = field(default_factory=list)
    exit_code: int | None = None

    def problem(self, code: str, message: str, *, severity: str = "error", file: str = "", line: int = 0, hint: str = "", count: int = 1) -> None:
        entry: dict[str, Any] = {"severity": severity, "code": code, "message": message}
        if file:
            entry["file"] = file
        if line:
            entry["line"] = line
        if hint:
            entry["hint"] = hint
        if count > 1:
            entry["count"] = count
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
        return {"ok": self.ok, "command": self.command, "data": self.data, "problems": self.problems, "next": self.next}

    def as_json(self) -> str:
        return json.dumps(self.as_dict(), ensure_ascii=False, indent=1)

    def as_text(self) -> str:
        lines = [f"{self.command}: {'ok' if self.ok else 'problems found'}"]
        for p in self.problems:
            place = f"{p['file']}:{p.get('line', 0)}: " if p.get("file") else ""
            lines.append(f"  {p['severity']}: {place}{p['message']} [{p['code']}]")
            if p.get("hint"):
                lines.append(f"    hint: {p['hint']}")
        for key, value in self.data.items():
            lines.append(f"  {key}: {value if isinstance(value, (str, int, float)) else json.dumps(value, ensure_ascii=False)}")
        lines += [f"  next: {n}" for n in self.next]
        return "\n".join(lines)
