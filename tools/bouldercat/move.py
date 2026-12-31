"""Moves or renames a file or folder of a game, and repairs every path that leads to it. The editor of Godot does that by itself."""

from __future__ import annotations

import posixpath
import re
from pathlib import Path
from typing import Any, Iterator
from urllib.parse import quote, unquote

from .result import EXIT_USAGE, Result, Stop
from .scenes import _walk, near

_TEXTS = {".tscn", ".tres", ".gd", ".cs", ".gdshader", ".gdshaderinc", ".godot", ".cfg", ".json", ".import", ".csv", ".txt", ".md", ".talk", ".quests", ".gltf", ".obj", ".mtl"}
# Resources of Godot that aren't text, whatever their name ends with: .res, .scn, .mesh, .material and more.
_BINARY, _COMPRESSED = b"RSRC", b"RSCC"
_ALONG = (".import", ".uid")  # What the engine keeps next to a file.
# In load() and the like a path without res:// counts from the folder of the project.
_LOADS = re.compile(r"""(\b(?:load|load_threaded_request|change_scene_to_file)\s*\(\s*)(["'])([^"'\n]+)\2""")
# These count from the folder of the file they are in.
_RELATIVE = {
    ".gd": re.compile(r"""(\bpreload\s*\(\s*|^\s*extends\s+|@icon\s*\(\s*|^\s*class_name\s+\w+\s+extends\s+)(["'])([^"'\n]+)\2""", re.M),
    ".gdshader": re.compile(r"""(#include\s+)(")([^"\n]+)\2"""),
    ".gltf": re.compile(r"""("uri"\s*:\s*)(")([^":\n]+)\2"""),
    ".obj": re.compile(r"^(mtllib\s+)()(\S.*?)(?=\s*$)", re.M),
    ".mtl": re.compile(r"^(\s*(?:map_\w+|bump|disp|decal|refl|norm)\s+(?:-[a-z]+(?:\s+(?:on|off|[rgbml]|-?[\d.]+))+\s+)*)()(\S.*?)(?=\s*$)", re.M),
}
_RELATIVE[".gdshaderinc"] = _RELATIVE[".gdshader"]
_TEXT = re.compile(r"""(["'])(res://[^"'\n]*)\1""")
_HOLE = re.compile(r"%(?:[-+0-9.*]*[sdifxXocv%])|\{[^{}]*\}")


def _inside(project: Path, given: str) -> Path:
    path = (project / given.removeprefix("res://").strip("/")).resolve()
    if project not in path.parents:
        raise Stop("outside_project", f"{given} is outside the project.", "Give paths from the folder with project.godot, such as actors/player.gd.", EXIT_USAGE)
    return path


def _plan(project: Path, source: str, target: str) -> tuple[Path, Path]:
    old = _inside(project, source)
    if not old.exists():
        names = [p.relative_to(project).as_posix() for p in _walk(project)]
        raise Stop("file_not_found", f"There is no {old.relative_to(project).as_posix()} in this project.", near(old.relative_to(project).as_posix(), names) or "Give the path from the folder with project.godot.", EXIT_USAGE)
    if old.name == "project.godot" or old.name.startswith("."):
        raise Stop("usage", f"{old.name} has to stay where it is.", exit_code=EXIT_USAGE)
    into = target.endswith("/") or target.strip() in (".", "res://")
    new = project if into and target.strip("/. ") in ("", "res:") else _inside(project, target)
    if old.is_file() and (into or new.is_dir() or old.suffix and not new.suffix) or old.is_dir() and (into or new.is_dir() and new != old and not _same(old, new)):
        new = new / old.name
    if old.is_file() and new.suffix != old.suffix:
        raise Stop("usage", f"{old.name} can't become {new.name}: that is another kind of file.", exit_code=EXIT_USAGE)
    if new == old:
        raise Stop("usage", "It is there already.", exit_code=EXIT_USAGE)
    if old in new.parents:
        raise Stop("usage", "A folder can't go into itself.", exit_code=EXIT_USAGE)
    if new.exists() and not _same(old, new):
        raise Stop("file_exists", f"There is a {new.relative_to(project).as_posix()} already.", "Nothing was moved. Choose another name.", EXIT_USAGE)
    return old, new


def _same(old: Path, new: Path) -> bool:
    """Only capitals are different, on a computer that doesn't look at those."""
    return new.exists() and old.samefile(new)


class Paths:
    """From old paths to new ones."""

    def __init__(self, project: Path, old: Path, new: Path):
        self.old, self.new = ("res://" + p.relative_to(project).as_posix() for p in (old, new))
        self.is_folder = old.is_dir()
        self.find = re.compile(re.escape(self.old) + (r"(?![\w.-])" if self.is_folder else r"(?![\w/-]|\.\w)"))

    def of(self, path: str) -> str:
        if path == self.old or self.is_folder and path.startswith(self.old + "/"):
            return self.new + path[len(self.old):]
        return path

    def repair(self, file: str, text: str) -> str:
        text = self.find.sub(lambda _: self.new, text)
        if file.endswith(".gd"):
            text = _LOADS.sub(lambda m: m[0] if "://" in m[3] else f"{m[1]}{m[2]}{self.of('res://' + m[3]).removeprefix('res://')}{m[2]}", text)
        kind = posixpath.splitext(file)[1]
        relative = _RELATIVE.get(kind)
        if not relative:
            return text
        read, write = (unquote, quote) if kind == ".gltf" else (str, str)  # With %20 for a space.
        here, there = (posixpath.dirname(f.removeprefix("res:/")) for f in (file, self.of(file)))

        def one(m: re.Match[str]) -> str:
            path = read(m[3])
            if "://" in path or path.startswith("/") or "%" in path:
                return m[0]
            leads_to = "res:/" + posixpath.normpath(posixpath.join(here, path))
            now = self.of(leads_to)
            if now == leads_to and here == there:
                return m[0]
            return f"{m[1]}{m[2]}{write(posixpath.relpath(now.removeprefix('res:/'), there))}{m[2]}"

        return relative.sub(one, text)

    def built(self, text: str) -> Iterator[tuple[str, int]]:
        """Paths that a script makes from parts, and that could have led to what moves."""
        for m in _TEXT.finditer(text):
            parts = _HOLE.split(m[2])
            is_start = m[2].endswith("/") and len(m[2]) > len("res://")
            if len(parts) == 1 and not is_start:
                continue
            pattern = re.compile(".*".join(re.escape(p) for p in parts) + (".*" if is_start else ""))
            fits = (lambda path: pattern.match(path)) if self.is_folder else pattern.fullmatch
            if fits(self.old) and not fits(self.new):
                yield m[2], text.count("\n", 0, m.start()) + 1


def move(result: Result, project: Path, source: str, target: str, *, dry_run: bool) -> None:
    """Needs no engine."""
    old, new = _plan(project, source, target)
    paths = Paths(project, old, new)
    changed: dict[Path, tuple[str, list[int]]] = {}
    not_read: list[str] = []
    for file in _walk(project):
        name = "res://" + file.relative_to(project).as_posix()
        if file.suffix not in _TEXTS:
            with file.open("rb") as f:
                kind = f.read(4)
                if kind == _BINARY and paths.old.encode() in f.read():
                    result.problem("path_in_binary", f"{name} leads to {paths.old} and can't be changed as text.", file=name, hint="Save it as .tscn or .tres in Godot, or repair it there.", severity="warning")
                elif kind == _COMPRESSED:
                    not_read.append(name)
            continue
        try:
            text = file.read_bytes().decode("utf-8")
        except UnicodeDecodeError:
            continue
        better = paths.repair(name, text)
        if file.suffix == ".gd":
            for path, line in paths.built(better):
                result.problem("path_built", f'A path is made from "{path}" here, and it could have led to {paths.old}.', file=name, line=line, hint="Look at it yourself: it was left as it is.", severity="warning")
        if better != text:
            lines = [n for n, (a, b) in enumerate(zip(text.split("\n"), better.split("\n")), 1) if a != b]
            changed[file] = (better, lines)
    along = [] if old.is_dir() else [(old.with_name(old.name + end), new.with_name(new.name + end)) for end in _ALONG if old.with_name(old.name + end).is_file()]
    result.data.update({"from": paths.old, "to": paths.new, "dry_run": dry_run, "changed": [{"file": paths.of("res://" + f.relative_to(project).as_posix()), "lines": lines} for f, (_, lines) in changed.items() if f.suffix != ".import"]})
    if not_read:
        result.problem("path_not_seen", f"These are compressed, so a path to {paths.old} in them can't be seen: {', '.join(not_read)}.", hint="check tells after moving whether one of them leads nowhere now.", severity="warning")
    if dry_run:
        result.next.append("Nothing was changed yet. Do it without --dry-run.")
        return
    for file, (text, _) in changed.items():
        file.write_bytes(text.encode("utf-8"))
    new.parent.mkdir(parents=True, exist_ok=True)
    for a, b in [(old, new), *along]:
        a.rename(b)
    # The engine has lists with the old place in them. This makes the next command look again.
    for stale in (".bouldercat/imported", ".godot/uid_cache.bin"):
        (project / stale).unlink(missing_ok=True)
    result.next.append(f'./bouldercat check "{project}"')
