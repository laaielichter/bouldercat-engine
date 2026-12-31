"""Finds the files of a game that nothing leads to: no setting, scene, script or text that is itself in use. Needs no engine."""

from __future__ import annotations

import posixpath
import re
from pathlib import Path
from typing import Any

from . import csharp
from .move import _BINARY, _COMPRESSED, _HOLE, _LOADS, _RELATIVE, _TEXTS
from .recording import ENDING
from .scenes import _walk

# Only what belongs to a game. A script for building it, a license or a text about it is left alone.
_GAME = {
    ".gd", ".cs", ".gdshader", ".gdshaderinc", ".tscn", ".scn", ".tres", ".res", ".mesh", ".material", ".anim", ".theme", ".png", ".jpg", ".jpeg", ".webp", ".svg", ".bmp", ".tga", ".exr", ".hdr", ".ktx", ".dds",
    ".wav", ".ogg", ".mp3", ".glb", ".gltf", ".fbx", ".obj", ".blend", ".dae", ".ttf", ".otf", ".woff", ".woff2", ".fnt", ".csv", ".json", ".talk", ".quests",
}
_CLASS = re.compile(r"^\s*(?:@\w+(?:\([^)\n]*\))?\s*)*class_name\s+(\w+)", re.M)
_COMMENT = re.compile(r'"(?:[^"\\\n]|\\.)*"|\'(?:[^\'\\\n]|\\.)*\'|(#[^\n]*)')
_PATH = re.compile(r"res://[^\"'\n\\*:]+")
_UID = re.compile(r"uid://[a-z0-9]+")
_ANY_TEXT = re.compile(r"\"((?:[^\"\\\n]|\\.)*)\"|'((?:[^'\\\n]|\\.)*)'")
_LINK = re.compile(r"(\]\(\s*|src=\")()([^)\s\"]+)")
_WORD = re.compile(r"\b[A-Za-z_]\w*\b")


def _could_be(text: str) -> str:
    """A pattern for what a text with holes such as %d and {name} could become."""
    return "".join(re.escape(part) if i % 2 == 0 else r"-?\d+" if re.fullmatch(r"%[\d+-]*[di]", part) else ".*" for i, part in enumerate(re.split(f"({_HOLE.pattern})", text)))


class Leads:
    """What leads to what."""

    def __init__(self, project: Path):
        self.files = ["res://" + path.relative_to(project).as_posix() for path in _walk(project)]
        self.there = set(self.files)
        self.folders = {posixpath.dirname(f) for f in self.files} - {"res:", "res:/"}
        self.texts: dict[str, str] = {}
        self.classes: dict[str, str] = {}
        self.types: dict[str, set[str]] = {}  # Of C#. Several files can hold parts of one.
        self.uids: dict[str, str] = {}
        self.imports: dict[str, str] = {}
        self.closed: list[str] = []  # Compressed by Godot: what is in there can't be read here.
        for file in self.files:
            path = project / file[6:]
            kind = path.suffix.lower()
            if kind == ".uid" or kind == ".import":
                text = path.read_text(encoding="utf-8", errors="replace")
                source = file[:-len(path.suffix)]
                if found := _UID.search(text):
                    self.uids[found[0]] = source
                if kind == ".import":  # A model can have materials of its own there.
                    self.imports[source] = text
            elif kind in _TEXTS:
                text = path.read_text(encoding="utf-8-sig", errors="replace")
                if kind == ".gd":
                    text = _COMMENT.sub(lambda m: "" if m[1] else m[0], text)
                    for name in _CLASS.findall(text):
                        self.classes[name] = file
                elif kind == ".cs":
                    for name in csharp.types(text):
                        self.types.setdefault(name, set()).add(file)
                elif kind in (".tscn", ".tres"):
                    found = re.match(r"\[gd_(?:scene|resource)[^\]\n]*\buid=\"(uid://\w+)\"", text)
                    if found:
                        self.uids[found[1]] = file
                self.texts[file] = text
            else:
                with path.open("rb") as opened:
                    data = opened.read(4)
                    if data == _BINARY:
                        data += opened.read()
                if data == _COMPRESSED:
                    self.closed.append(file)
                elif data[:4] == _BINARY:  # The paths are in there as text, between other things.
                    self.texts[file] = "\n".join(m.decode("utf-8", "replace") for m in re.findall(rb"res://[^\x00-\x1f\"]+|uid://[a-z0-9]+", data))

    def from_file(self, file: str) -> set[str]:
        """The files that this one names."""
        text = self.texts.get(file, "") + self.imports.get(file, "")
        named = {p.rstrip() for p in _PATH.findall(text)} | {p.partition("[")[0] for p in _PATH.findall(text)} | {self.uids.get(u, "") for u in _UID.findall(text)}
        if file.endswith(".gd"):
            named |= {"res://" + m[3] for m in _LOADS.finditer(text)}
            named |= {self.classes[word] for word in _WORD.findall(text) if word in self.classes}
        if self.types and file.endswith((".gd", ".cs")):
            named = named.union(*(self.types[word] for word in _WORD.findall(csharp.bare(text) if file.endswith(".cs") else text) if word in self.types))
        named |= {re.sub(r"\.[^./]+\.translation$", ".csv", p) for p in named if p.endswith(".translation")}  # Made of it.
        relative = _LINK if file.endswith(".md") else _RELATIVE.get(posixpath.splitext(file)[1])
        for m in relative.finditer(text) if relative else ():
            if "://" not in m[3]:
                named.add("res:/" + posixpath.normpath(posixpath.join(posixpath.dirname(file[5:]), m[3])))
        return named & self.there - {file}

    def reached(self, begin: set[str]) -> set[str]:
        done: set[str] = set()
        todo = set(begin)
        while todo:
            file = todo.pop()
            done.add(file)
            todo |= self.from_file(file) - done
        return done

    def built(self, users: set[str]) -> list[tuple[str, int, str, re.Pattern[str]]]:
        """Where a script or a list makes paths from parts, or goes through a folder: file, line, the text and what it could become."""
        found = []
        for file in sorted(users):
            if not file.endswith((".gd", ".json", ".cfg", ".tscn", ".tres", ".talk", ".quests")):
                continue
            text = self.texts.get(file, "")
            for m in _ANY_TEXT.finditer(text):
                value = m[1] if m[1] is not None else m[2]
                line = text.count("\n", 0, m.start()) + 1
                if value.startswith("res://") and value not in self.there:
                    whole = value.rstrip("/")
                    if whole == "res:":
                        continue  # That could be everything. The names of the files help, below.
                    found.append((file, line, value, re.compile(re.escape(whole) + "/.*" if whole in self.folders else _could_be(value) + ("" if _HOLE.search(value) else ".*"))))
                elif "." in value and "/" not in value.strip("/") or value.count("/") and "://" not in value:  # "slime.tscn" or "enemies/slime.tscn"
                    if posixpath.splitext(value)[1].lower() in _GAME:
                        found.append((file, line, value, re.compile(r"res://(?:.*/)?" + _could_be(value.strip("/")))))
        return found


def unused(project: Path) -> dict[str, Any]:
    leads = Leads(project)
    main = {f for f in leads.files if f in ("res://project.godot", "res://export_presets.cfg", "res://default_bus_layout.tres", "res://openxr_action_map.tres", "res://override.cfg") or f.endswith((".gdextension", "/plugin.cfg", ".md", ".csproj"))}
    tests = {f for f in leads.files if posixpath.basename(f).startswith("test_") and f.endswith(".gd") or f.endswith(ENDING)}
    for plugin in [f for f in main if f.endswith("/plugin.cfg")]:  # It names its script without the folder.
        main |= {f for f in leads.files if posixpath.dirname(f) == posixpath.dirname(plugin) and f.endswith(".gd")}
    # Add-ons are the work of others, and come as a whole.
    looked_at = [f for f in leads.files if posixpath.splitext(f)[1].lower() in _GAME and not f.startswith("res://addons/") and f not in main | tests]
    in_game = leads.reached(main)
    in_tests = leads.reached(tests) - in_game
    used = in_game | in_tests
    built = leads.built(used)
    maybe: dict[str, str] = {}
    more = True
    while more:  # What could be used may lead to more.
        more = False
        for file in looked_at:
            if file in used or file in maybe:
                continue
            because = next((f"{c[6:]} is compressed, and may lead to what is next to it" for c in leads.closed if c in used and posixpath.dirname(c) == posixpath.dirname(file)), "") or next((f"{user[6:]}:{line} has \"{text}\"" for user, line, text, pattern in built if pattern.fullmatch(file)), "")
            if because:
                maybe[file] = because
                for other in leads.reached({file}) - used - maybe.keys() - {file}:
                    maybe[other] = f"{file[6:]} uses it"
                more = True
    certain = [f for f in looked_at if f not in used and f not in maybe]
    named_by: dict[str, list[str]] = {}
    for file in certain:
        for other in leads.from_file(file):
            named_by.setdefault(other, []).append(file)
    return {
        "unused": [{"file": f, "kb": round((project / f[6:]).stat().st_size / 1024, 1), **({"only_used_by": named_by[f]} if f in named_by else {})} for f in certain],
        "maybe_unused": [{"file": f, "because": why} for f, why in sorted(maybe.items()) if f in looked_at],
        "only_in_tests": sorted(f for f in in_tests & set(looked_at) if not {"test", "tests"} & set(f.split("/")[2:-1])),  # A helper of the tests belongs there.
    }
