#!/usr/bin/env python3
"""Decides whether there is something new to release, and gives it a number. The workflow npm.yml runs it once a day.

    python3 tools/release.py prepare    # raises the version when users get something new since the last one
    python3 tools/release.py notes      # what CHANGELOG.md says about the version in package.json

New lines under "Unreleased" in CHANGELOG.md give 0.3.0 after 0.2.1; without those a change gives 0.2.2. Whoever raises the
number by hand is followed.
"""

from __future__ import annotations

import datetime
import json
import re
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parent.parent
HEAD = "## Unreleased\n"


def git(*arguments: str) -> str:
    return subprocess.run(["git", *arguments], cwd=REPO, capture_output=True, text=True, encoding="utf-8", check=True).stdout.strip()


def numbers(version: str) -> tuple[int, ...]:
    return tuple(int(n) for n in version.removeprefix("v").split("."))


def section(changelog: str, title: str) -> str:
    """The text under a heading that begins with this title."""
    found = re.search(rf"(?ms)^## {re.escape(title)}\b[^\n]*\n(.*?)(?=^## |\Z)", changelog)
    return found[1].strip() if found else ""


def following(version: str, unreleased: str) -> str:
    major, minor, patch = numbers(version)
    return f"{major}.{minor + 1}.0" if unreleased else f"{major}.{minor}.{patch + 1}"


def with_heading(changelog: str, version: str, day: str) -> str:
    """What was unreleased becomes this version, and there is an empty place for what comes next."""
    if section(changelog, version):
        return changelog
    text = "" if section(changelog, "Unreleased") else "\nSmall repairs.\n"
    return changelog.replace(HEAD, f"{HEAD}\n## {version} ({day})\n{text}", 1)


def raise_number(old: str, new: str) -> None:
    for name, line in (("package.json", '"version": "{}"'), ("server.json", '"version": "{}"'), ("tools/bouldercat/__init__.py", '__version__ = "{}"')):
        path = REPO / name
        text = path.read_text(encoding="utf-8")
        if line.format(old) not in text:
            raise SystemExit(f"{name} doesn't have version {old}.")
        path.write_text(text.replace(line.format(old), line.format(new)), encoding="utf-8", newline="\n")


def prepare() -> None:
    package = json.loads((REPO / "package.json").read_text(encoding="utf-8"))
    version = package["version"]
    tags = sorted((t for t in git("tag", "--list", "v*").split() if re.fullmatch(r"v\d+\.\d+\.\d+", t)), key=numbers)
    # Without a tag, everything is new since the first version, which was published by hand.
    last = tags[-1] if tags else "v0.1.0"
    if numbers(version) < numbers(last):
        print("This commit is older than the last release.", file=sys.stderr)
        return
    if numbers(version) == numbers(last):
        if tags and not git("diff", "--name-only", last, "HEAD", "--", *package["files"], "package.json"):
            print(f"Nothing new since {last}.", file=sys.stderr)
            return
        changelog = (REPO / "CHANGELOG.md").read_text(encoding="utf-8")
        version = following(version, section(changelog, "Unreleased"))
        raise_number(package["version"], version)
    path = REPO / "CHANGELOG.md"
    day = datetime.datetime.now(datetime.timezone.utc).date().isoformat()
    path.write_text(with_heading(path.read_text(encoding="utf-8"), version, day), encoding="utf-8", newline="\n")
    print(version)


def main() -> None:
    if sys.argv[1:] == ["prepare"]:
        prepare()
    elif sys.argv[1:] == ["notes"]:
        version = json.loads((REPO / "package.json").read_text(encoding="utf-8"))["version"]
        print(section((REPO / "CHANGELOG.md").read_text(encoding="utf-8"), version))
    else:
        raise SystemExit(__doc__)


if __name__ == "__main__":
    main()
