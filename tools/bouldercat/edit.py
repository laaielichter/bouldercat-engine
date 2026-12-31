"""Looks at scenes and changes them, and the input actions of a project, without writing their text by hand.

A change of a scene happens completely or not at all. The text is only touched where it has to be, so that a diff stays
small. What a value should look like comes from the engine (the facts, see scenes.py), so nobody has to know it.
"""

from __future__ import annotations

import difflib
import json
import os
import posixpath
import re
from pathlib import Path
from typing import Any

from . import api
from .result import Result, Stop, TemporaryFolder
from .scenes import REFERENCE, Node, Scenes, Section, near, parse, plain_text

EXAMPLES = {
    "add": '{"add": "Sprite2D", "name": "Hat", "parent": "Player", "set": {"position": [0, -20]}}',
    "node": '{"node": "Player", "set": {"speed": 300}}',
    "move": '{"move": "Player/Hat", "to": "Enemy", "name": "Cap"}',
    "copy": '{"copy": "Enemy", "name": "Enemy2", "set": {"position": [300, 0]}}',
    "remove": '{"remove": "Player/Hat"}',
    "connect": '{"connect": "pressed", "from": "Menu/Start", "to": ".", "method": "_on_start_pressed"}',
    "disconnect": '{"disconnect": "pressed", "from": "Menu/Start", "to": ".", "method": "_on_start_pressed"}',
}
FIELDS = {
    "add": {"name", "parent", "before", "set", "script", "groups"}, "node": {"set", "script", "groups"}, "move": {"to", "name", "before"}, "copy": {"to", "name", "before", "own", "set", "script", "groups"},
    "remove": set(), "connect": {"from", "to", "method"}, "disconnect": {"from", "to", "method"},
}
_BY_ENDING = {
    "gd": "Script", "cs": "Script", "tscn": "PackedScene", "scn": "PackedScene", "gdshader": "Shader",
    **dict.fromkeys(("png", "jpg", "jpeg", "webp", "svg", "bmp", "tga", "ktx", "exr", "hdr", "dds"), "Texture2D"), **dict.fromkeys(("wav", "ogg", "mp3"), "AudioStream"),
    **dict.fromkeys(("ttf", "otf", "woff", "woff2"), "FontFile"), **dict.fromkeys(("glb", "gltf", "fbx", "blend"), "PackedScene"), "obj": "Mesh",
}
# By the numbers of Variant.Type: how it is written, and how many numbers it has.
_NUMBERS = {5: ("Vector2", 2), 6: ("Vector2i", 2), 7: ("Rect2", 4), 8: ("Rect2i", 4), 9: ("Vector3", 3), 10: ("Vector3i", 3), 11: ("Transform2D", 6), 12: ("Vector4", 4), 13: ("Vector4i", 4), 14: ("Plane", 4), 15: ("Quaternion", 4), 16: ("AABB", 6), 17: ("Basis", 9), 18: ("Transform3D", 12), 19: ("Projection", 16)}
_WHOLE = {2, 6, 8, 10, 13, 29, 30, 31}
_PACKED = {29: ("PackedByteArray", 0), 30: ("PackedInt32Array", 0), 31: ("PackedInt64Array", 0), 32: ("PackedFloat32Array", 0), 33: ("PackedFloat64Array", 0), 34: ("PackedStringArray", 0), 35: ("PackedVector2Array", 2), 36: ("PackedVector3Array", 3), 37: ("PackedColorArray", 4), 38: ("PackedVector4Array", 4)}
_WRITTEN_OUT = re.compile(r"&\"|\^\"|(?:" + "|".join([name for name, _ in _NUMBERS.values()] + [name for name, _ in _PACKED.values()] + ["Color", "NodePath", "Array", "Dictionary", "ExtResource", "SubResource"]) + r")[(\[]")


class Wrong(Exception):
    """One change that can't be made."""

    def __init__(self, code: str, message: str, hint: str = ""):
        super().__init__(message)
        self.code, self.message, self.hint = code, message, hint


def quote(text: str) -> str:
    return '"' + text.replace("\\", "\\\\").replace('"', '\\"') + '"'


def scene_path(project: Path, given: str) -> tuple[Path, str]:
    """The file and its res:// path. Never outside the project."""
    path = (project / given.removeprefix("res://")).resolve()
    if project not in path.parents:
        raise Stop("outside_project", f"{given} is outside the project.", "Give the path from the folder with project.godot, such as levels/one.tscn.", 2)
    if path.suffix != ".tscn":
        raise Stop("usage", f"{given} is not a .tscn file.", "Scenes in another form can't be read or changed as text.", 2)
    return path, "res://" + path.relative_to(project).as_posix()


def _scenes_there(scenes: Scenes) -> str:
    return "Scenes: " + ", ".join([f[6:] for f in scenes.files if f.endswith(".tscn")][:20])


def main_scene(project: Path) -> str:
    found = re.search(r'^run/main_scene="(res://[^"]+)"', (project / "project.godot").read_text(encoding="utf-8", errors="replace"), re.M)
    return found[1] if found else ""


# --------------------------------------------------------------------------------------------------------------------------
# Looking


def tree(result: Result, project: Path, given: str, *, node: str = "", open_all: bool = False) -> None:
    """Needs no engine."""
    scenes = Scenes(project)
    given = given or main_scene(project)
    if not given.endswith(".tscn"):
        raise Stop("scene_not_found", "Which scene?" if not given else f"{given} is not a .tscn file.", _scenes_there(scenes), 2)
    _, file = scene_path(project, given)
    if file not in scenes.files:
        raise Stop("scene_not_found", f"There is no scene {file}.", _scenes_there(scenes), 2)
    result.data["scene"] = file
    sections = scenes.files[file]
    if node:
        try:
            path = _find(scenes, file, node)
        except Wrong as wrong:
            raise Stop(wrong.code, wrong.message, wrong.hint, 2) from None
        result.data["node"] = _one(scenes, file, path)
        return
    own = {scenes.path_of(s): s for s in sections if s.kind == "node"}
    lines = []
    for path, found in _in_order(scenes.tree(file)):
        inside = path not in own
        if inside and not open_all:
            continue
        s = own.get(path)
        name = _root_name(sections) if path == "." else path.rpartition("/")[2]
        instance = scenes.external(file, s.attributes["instance"]) if s and "instance" in s.attributes else ""
        about = [found.type or ("" if instance else "?")]
        if instance:
            about.append(instance)
        if found.script and found.script != "?" and (not s or s.value("script") is not None):
            about.append(found.script)
        if s and "groups" in s.attributes:
            about.append("groups " + ", ".join(plain_text(g) for g in re.findall(r'"(?:[^"\\]|\\.)*"', s.attributes["groups"])))
        lines.append("  " * (0 if path == "." else path.count("/") + 1) + f"{name} ({', '.join(a for a in about if a)})")
    result.data["tree"] = lines
    connections = [f"{s.get('from')}.{s.get('signal')} -> {s.get('to')}.{s.get('method')}" for s in sections if s.kind == "connection"]
    if connections:
        result.data["connections"] = connections
    result.next.append("--node <path> gives everything of one node. The path begins below the root, such as Player/Shape.")


def _in_order(nodes: dict[str, Node]) -> list[tuple[str, Node]]:
    """Children below their parent. In the file, those of an instance can stand anywhere after it."""
    children: dict[str, list[str]] = {}
    for path in nodes:
        if path != ".":
            children.setdefault(posixpath.dirname(path) or ".", []).append(path)
    ordered, waiting = [], ["."]
    while waiting:
        path = waiting.pop()
        if path in nodes:
            ordered.append((path, nodes[path]))
        waiting += reversed(children.get(path, []))
    return ordered


def _root_name(sections: list[Section]) -> str:
    return next((s.get("name") for s in sections if s.kind == "node"), "")


def _one(scenes: Scenes, file: str, path: str) -> dict[str, Any]:
    sections = scenes.files[file]
    found = scenes.tree(file)[path]
    s = next((s for s in sections if s.kind == "node" and scenes.path_of(s) == path), None)
    inner = {r.get("id"): r for r in sections if r.kind == "sub_resource"}

    def value(text: str, inside: tuple[str, ...] = ()) -> Any:
        match = REFERENCE.fullmatch(text)
        if match and match[1] == "Ext":
            return scenes.external(file, text)
        if match and match[2] in inner and match[2] not in inside:
            r = inner[match[2]]
            return {"type": r.get("type"), **{n: value(v, (*inside, match[2])) for n, v, _ in r.properties}}
        return text if len(text) <= 300 else text[:300] + f"... ({len(text)} characters)"

    one: dict[str, Any] = {"path": path, "type": found.type or "?"}
    if s and "instance" in s.attributes:
        one["instance"] = scenes.external(file, s.attributes["instance"])
    if found.script not in ("", "?"):
        one["script"] = found.script
    if s:
        one["line"] = s.line
        one["properties"] = {n: value(v) for n, v, _ in s.properties if n != "script"}
        if "groups" in s.attributes:
            one["groups"] = [plain_text(g) for g in re.findall(r'"(?:[^"\\]|\\.)*"', s.attributes["groups"])]
    one["children"] = [p.rpartition("/")[2] for p in scenes.tree(file) if p != "." and (posixpath.dirname(p) or ".") == path]
    one["connections"] = [f"{c.get('from')}.{c.get('signal')} -> {c.get('to')}.{c.get('method')}" for c in sections if c.kind == "connection" and path in (c.get("from"), c.get("to"))]
    return {k: v for k, v in one.items() if v not in ([], {})}


def _find(scenes: Scenes, file: str, given: str) -> str:
    """The path of a node from the root. The name of the root in front, which many write, is left out."""
    nodes = scenes.tree(file)
    path = posixpath.normpath(given or ".")
    if path in nodes:
        return path
    root = _root_name(scenes.files[file])
    if path == root:
        return "."
    if path.startswith(root + "/") and path[len(root) + 1:] in nodes:
        return path[len(root) + 1:]
    same = [p for p in nodes if p.rpartition("/")[2] == path.rpartition("/")[2]]
    meant = same[0] if len(same) == 1 else near(path, nodes)
    raise Wrong("node_not_found", f"There is no node \"{given}\" in {file}.", f"Did you mean \"{meant}\"?" if meant else f"./bouldercat tree <project> {file[6:]}")


# --------------------------------------------------------------------------------------------------------------------------
# Changing


class Editor:
    """The text of one scene, in blocks: each header with its properties."""

    def __init__(self, scenes: Scenes, project: Path, file: str, text: str, facts: dict[str, Any]):
        self.scenes, self.project, self.file, self.facts = scenes, project, file, facts
        self.warnings: list[dict[str, Any]] = []
        self.above = ""  # New resources go above the one with this id, because it is going to use them.
        self.split(text)

    def split(self, text: str) -> None:
        starts = [s.start for s in parse(text)]
        self.head = text[:starts[0]] if starts else text
        self.blocks = [text[a:b] for a, b in zip(starts, [*starts[1:], len(text)])]
        self.changed()

    def text(self) -> str:
        return self.head + "".join(self.blocks)

    def changed(self) -> None:
        self.sections = [parse(block)[0] for block in self.blocks]
        self.scenes.files[self.file] = self.sections
        self.scenes.trees.clear()

    # Blocks ----------------------------------------------------------------------------------------------------------------

    def insert(self, at: int, block: str) -> None:
        """A list of external resources has no empty lines, everything else has one in between."""
        listed = block.startswith(("[ext_resource", "[connection", "[editable"))
        kind = block[1:].split(None, 1)[0]
        if at > 0:
            before = self.blocks[at - 1].rstrip("\n")
            self.blocks[at - 1] = before + ("\n" if listed and self.sections[at - 1].kind == kind else "\n\n")
        last = at == len(self.blocks)
        together = not last and listed and self.sections[at].kind == kind
        self.blocks.insert(at, block.rstrip("\n") + ("\n" if last or together else "\n\n"))
        self.changed()

    def remove(self, numbers: set[int]) -> None:
        self.blocks = [b for i, b in enumerate(self.blocks) if i not in numbers]
        if self.blocks:
            self.blocks[-1] = self.blocks[-1].rstrip("\n") + "\n"
        self.changed()

    def after(self, *kinds: str) -> int:
        """Behind the last block of one of these kinds."""
        return max((i + 1 for i, s in enumerate(self.sections) if s.kind in kinds), default=0)

    def block_of(self, path: str) -> int | None:
        return next((i for i, s in enumerate(self.sections) if s.kind == "node" and self.scenes.path_of(s) == path), None)

    def attribute(self, at: int, name: str, value: str | None) -> None:
        """Sets an attribute in a header, or takes it out."""
        section, block = self.sections[at], self.blocks[at]
        header, rest = block[:section.header_end], block[section.header_end:]
        if name in section.places:
            begin, end = section.places[name]
            header = header[:begin].rstrip(" ") + header[end:] if value is None else header[:begin] + f"{name}={value}" + header[end:]
        elif value is not None:
            header = header[:-1].rstrip() + f" {name}={value}]"
        self.blocks[at] = header + rest
        self.changed()

    def property(self, at: int, name: str, value: str | None) -> None:
        section, block = self.sections[at], self.blocks[at]
        if name in section.places_of_values:
            begin, end = section.places_of_values[name]
            if value is None:
                line_end = block.find("\n", end)
                block = block[:begin].rstrip(" \t") + (block[line_end + 1:] if line_end >= 0 else "")
            else:
                found = block.index("=", begin + (len(quote(name)) if block[begin] == '"' else len(name)))
                block = block[:found + 1] + " " + value + block[end:]
        elif value is not None:
            written = name if re.fullmatch(r"[\w/.:-]+", name) else quote(name)
            # The script comes first: the engine only knows its properties once it is there.
            place = section.header_end if name == "script" else max([section.header_end, *(e for _, e in section.places_of_values.values())])
            block = block[:place] + f"\n{written} = {value}" + block[place:]
        self.blocks[at] = block
        self.changed()

    # Resources -------------------------------------------------------------------------------------------------------------

    def _new_id(self, wish: str) -> str:
        used = {s.get("id") for s in self.sections if s.kind in ("ext_resource", "sub_resource")}
        number = 1
        while (name := f"{wish}_{number}") in used:
            number += 1
        return name

    def resource_type(self, path: str) -> str:
        if path.endswith(".tres"):
            sections = self.scenes.files.get(path) or []
            return sections[0].get("type") if sections and sections[0].get("type") else "Resource"
        return _BY_ENDING.get(path.rpartition(".")[2].lower(), "Resource")

    def external(self, given: str) -> str:
        path = "res://" + posixpath.normpath(given.removeprefix("res://"))
        target = (self.project / path[6:]).resolve()
        if self.project not in target.parents or not target.is_file():
            names = [p.relative_to(self.project).as_posix() for p in self.project.rglob("*" + posixpath.splitext(path)[1]) if not p.relative_to(self.project).parts[0].startswith(".")]
            ends = {n.rpartition("/")[2]: n for n in names}
            close = near(path[6:], names) or ends.get(near(path.rpartition("/")[2], ends), "")
            raise Wrong("file_not_found", f"There is no file {path}.", f"Did you mean \"res://{close}\"?" if close else "")
        if path == self.file:
            raise Wrong("scene_in_itself", f"{path} can't be used inside itself.")
        for s in self.sections:
            if s.kind == "ext_resource" and self.scenes.external(self.file, f'ExtResource("{s.get("id")}")') == path:
                return f'ExtResource("{s.get("id")}")'
        name = self._new_id(re.sub(r"\W+", "_", posixpath.splitext(posixpath.basename(path))[0]) or "file")
        self.insert(self.after("ext_resource") or 1, f"[ext_resource type=\"{self.resource_type(path)}\" path={quote(path)} id=\"{name}\"]\n")
        return f'ExtResource("{name}")'

    def inner(self, given: dict[str, Any]) -> str:
        """A resource inside the scene, from {"type": "CircleShape2D", "radius": 10}."""
        type = given["type"]
        script = next((p for p, f in self.facts["scripts"].items() if f["name"] == type), "")
        base = self.facts["scripts"][script]["base"] if script else type
        if base not in self.facts["classes"]:
            raise Wrong("unknown_type", f"There is no resource \"{type}\" in the engine that can be made.", self.meant(api.now(str(type)) or near(str(type), self.facts["names"])))
        if "Resource" not in self.facts["classes"][base]["parents"]:
            raise Wrong("unknown_type", f"{type} is a node or something else, not a resource.", "Add nodes with \"add\".")
        lines = [f"script = {self.external(script)}"] if script else []
        known = {**self.facts["classes"][base]["properties"], **(self.facts["scripts"][script]["properties"] if script else {})}
        for name, value in given.items():
            if name != "type":
                lines.append(f"{name} = {self.value(name, value, self._wanted(name, known, type), None)}")
        name = self._new_id(type)
        place = next((i for i, s in enumerate(self.sections) if s.kind == "sub_resource" and s.get("id") == self.above), 0) or self.after("sub_resource") or self.after("ext_resource") or 1
        self.insert(place, "\n".join([f"[sub_resource type=\"{base}\" id=\"{name}\"]", *lines]) + "\n")
        return f'SubResource("{name}")'

    def unused(self) -> set[tuple[str, str]]:
        return {(s.kind[:3], s.get("id")) for s in self.sections if s.kind in ("ext_resource", "sub_resource")} - self.used()

    def drop_unused(self, before: set[tuple[str, str]]) -> None:
        """Resources that nothing uses any more. Those that nothing used before either are not our business."""
        while True:
            gone = self.unused() - before
            unused = {i for i, s in enumerate(self.sections) if (s.kind[:3], s.get("id")) in gone}
            if not unused:
                return
            self.remove(unused)

    def used(self) -> set[tuple[str, str]]:
        found = set()
        for s in self.sections:
            for text in [*s.attributes.values(), *(v for _, v, _ in s.properties)]:
                found |= {(kind.lower(), name) for kind, name in REFERENCE.findall(text)}
        return found

    # Values ----------------------------------------------------------------------------------------------------------------

    @staticmethod
    def meant(name: str) -> str:
        return f"Did you mean \"{name}\"?" if name else ""

    def _wanted(self, name: str, known: dict[str, Any] | None, of: str) -> Any:
        """The type of a property: a number, or [number, classes]. 0 when it can't be known."""
        if known is None or name in known:
            return (known or {}).get(name, 0)
        if ("/" in name or re.search(r"_\d+$", name)) and not name.startswith("theme_override_"):
            return 0
        raise Wrong("unknown_property", f"{of} has no property \"{name}\".", self.meant(near(name, known)) or f"./bouldercat api {of}")

    def value(self, name: str, value: Any, wanted: Any, node: str | None) -> str:
        """JSON, written as the engine reads it. node is the path of the node it is for."""
        number, classes = (int(wanted[0]), wanted[1]) if isinstance(wanted, list) else (int(wanted), [])

        def no(expected: str) -> Wrong:
            return Wrong("wrong_value", f"\"{name}\" is {expected}, not {json.dumps(value, ensure_ascii=False)[:60]}.")

        if isinstance(value, dict) and "type" in value and number in (0, 24):
            if not isinstance(value["type"], str):
                raise no("a resource with the name of its type")
            return self.inner(value)
        if isinstance(value, str) and number not in (4, 21) and _WRITTEN_OUT.match(value):
            if len(parse(f"[a]\nb = {value}\n")) != 1 or parse(f"[a]\nb = {value}\n")[0].properties[0][1] != value:
                raise no("one value")
            return value
        if number == 0:
            if isinstance(value, str) and value.startswith("res://") and not value.endswith("/"):
                return self.external(value)
            return self.plain(value)
        if number == 1:
            if not isinstance(value, bool):
                raise no("true or false")
            return json.dumps(value)
        if number in (2, 3):
            if isinstance(value, bool) or not isinstance(value, (int, float)) or number == 2 and value != int(value):
                raise no("a whole number" if number == 2 else "a number")
            return self.number(value, number)
        if number in (4, 21):
            if not isinstance(value, str):
                raise no("a text")
            return ("&" if number == 21 else "") + quote(value)
        if number == 22:
            if not isinstance(value, str):
                raise no("the path of a node")
            return f"NodePath({quote(value)})"
        if number in _NUMBERS:
            written, size = _NUMBERS[number]
            numbers = self.flat(value)
            if numbers is None or len(numbers) != size:
                raise no(f"a list of {size} numbers")
            if number in _WHOLE and any(n != int(n) for n in numbers):
                raise no(f"a list of {size} whole numbers")
            return f"{written}({', '.join(self.number(n, 2 if number in _WHOLE else 0) for n in numbers)})"
        if number == 20:
            color = self.color(value)
            if not color:
                raise no("a color such as \"#ff8800\", or a list of 3 or 4 numbers from 0 to 1")
            return color
        if number == 24:
            if value is None:
                return "null"
            if not isinstance(value, str):
                raise no("a file such as \"res://picture.png\", or a new resource such as {\"type\": \"CircleShape2D\", \"radius\": 10}")
            if classes or value.startswith("res://"):
                return self.external(value)
            return f"NodePath({quote(self.node_path(name, value, node))})"
        if number == 27:
            if not isinstance(value, dict):
                raise no("a dictionary")
            return self.plain(value)
        if number in _PACKED:
            written, size = _PACKED[number]
            if not isinstance(value, list):
                raise no("a list")
            if number == 34:
                if not all(isinstance(v, str) for v in value):
                    raise no("a list of texts")
                return f"{written}({', '.join(quote(v) for v in value)})"
            if number == 37:
                colors = [self.color(v) for v in value]
                if not all(colors):
                    raise no("a list of colors")
                return f"{written}({', '.join(c[6:-1] for c in colors)})"
            numbers = self.flat(value)
            if numbers is None or size and len(numbers) % size:
                raise no("a list of numbers" + (f", {size} for each point" if size else ""))
            return f"{written}({', '.join(self.number(n, 2 if number in _WHOLE else 0) for n in numbers)})"
        if number == 28:
            if not isinstance(value, list):
                raise no("a list")
            return self.plain(value)
        raise Wrong("wrong_value", f"\"{name}\" can't be set in a scene.")

    @staticmethod
    def number(value: float, kind: int = 0) -> str:
        """kind is 2 for whole, 3 for one with a point, 0 for whatever it is."""
        if kind == 2 or not kind and value == int(value) and abs(value) < 1e15:
            return str(int(value))
        return repr(float(value))

    def flat(self, value: Any) -> list[float] | None:
        """[[1, 2], [3, 4]] and {"x": 1, "y": 2} as a list of numbers."""
        if isinstance(value, dict) and list(value) == ["x", "y", "z", "w"][:len(value)]:
            value = list(value.values())
        if not isinstance(value, list):
            return None
        found: list[float] = []
        for item in value:
            if isinstance(item, (list, dict)):
                inside = self.flat(item)
                if inside is None:
                    return None
                found += inside
            elif isinstance(item, bool) or not isinstance(item, (int, float)):
                return None
            else:
                found.append(item)
        return found

    def color(self, value: Any) -> str:
        if isinstance(value, str) and re.fullmatch(r"#?(?:[0-9a-fA-F]{3,4}|[0-9a-fA-F]{6}|[0-9a-fA-F]{8})", value):
            digits = value.lstrip("#")
            digits = digits if len(digits) > 4 else "".join(d * 2 for d in digits)
            numbers: list[float] | None = [round(int(digits[i:i + 2], 16) / 255, 6) for i in range(0, len(digits), 2)]
        else:
            numbers = self.flat(value)
        if numbers is None or len(numbers) not in (3, 4):
            return ""
        return f"Color({', '.join(self.number(n) for n in [*numbers, 1][:4])})"

    def plain(self, value: Any) -> str:
        """Where the engine doesn't say which type it wants."""
        if value is None or isinstance(value, bool):
            return json.dumps(value)
        if isinstance(value, (int, float)):
            return str(value) if isinstance(value, int) else repr(value)
        if isinstance(value, str):
            return self.external(value) if value.startswith("res://") and (self.project / value[6:]).is_file() else quote(value)
        if isinstance(value, list):
            return "[" + ", ".join(self.inner(v) if isinstance(v, dict) and v.get("type") in self.facts["classes"] else self.plain(v) for v in value) + "]"
        return "{" + ", ".join(f"{quote(str(k))}: {self.plain(v)}" for k, v in value.items()) + "}"

    def node_path(self, name: str, value: str, node: str | None) -> str:
        """For an exported node. The engine is silent about one that isn't there."""
        nodes = self.scenes.tree(self.file)
        if node is None or value.startswith(("%", "/")):
            return value
        target = posixpath.normpath(posixpath.join(node, value))
        if self.scenes.find(nodes, target) is None:
            hint = ""
            try:
                hint = f"The path is seen from {node}: \"{posixpath.relpath(_find(self.scenes, self.file, value), node)}\"."
            except Wrong as wrong:
                hint = wrong.hint
            raise Wrong("node_not_found", f"\"{name}\" of {node} points to \"{value}\", but that node doesn't exist.", hint)
        return value

    # The changes ------------------------------------------------------------------------------------------------------------

    def node(self, given: Any) -> str:
        return _find(self.scenes, self.file, str(given))

    def apply(self, change: dict[str, Any]) -> None:
        kind = next(k for k in FIELDS if k in change)
        getattr(self, f"do_{kind}")(change)

    def _place(self, parent: str, before: Any) -> int:
        """Where a child of this parent goes in the file: behind all others, or before one of them."""
        if before is not None:
            path = self.node(str(before) if "/" in str(before) or parent == "." else f"{parent}/{before}")
            at = self.block_of(path)
            if at is None or (posixpath.dirname(path) or ".") != parent or path == ".":
                raise Wrong("node_not_found", f"\"{before}\" is not a child of \"{parent}\" in this file.")
            return at
        inside = [i for i, s in enumerate(self.sections) if s.kind == "node" and (parent == "." or self._below(self.scenes.path_of(s), parent))]
        return max(inside, default=self.after("node", "sub_resource", "ext_resource") - 1) + 1

    @staticmethod
    def _below(path: str, parent: str) -> bool:
        return path == parent or path.startswith(parent + "/")

    @staticmethod
    def _allowed(name: Any) -> None:
        if not isinstance(name, str) or not name or re.search(r'[.:@/"%]', name):
            raise Wrong("wrong_name", f"{json.dumps(name)} can't be the name of a node.", "Give a name without . : @ / \" and %.")

    def _free(self, parent: str, name: Any) -> str:
        self._allowed(name)
        path = name if parent == "." else f"{parent}/{name}"
        if path in self.scenes.tree(self.file):
            raise Wrong("name_taken", f"There is a node \"{path}\" already.", f"To change it: {{\"node\": \"{path}\", \"set\": ...}}")
        return path

    def do_add(self, change: dict[str, Any]) -> None:
        type, first = str(change["add"]), not any(s.kind == "node" for s in self.sections)
        script = next((p for p, f in self.facts["scripts"].items() if f["name"] == type), "")
        default = re.sub(r"\W", "", posixpath.splitext(posixpath.basename(type))[0].title().replace("_", "")) if "/" in type or "." in type else type
        name = change.get("name", default)
        if first and "parent" in change:
            raise Wrong("no_root", "The first node of a scene is its root, and has no parent.")
        parent = "" if first else self.node(change.get("parent", "."))
        self._allowed(name)
        path = "." if first else self._free(parent, name)
        if type.endswith((".tscn", ".scn", ".glb", ".gltf", ".fbx", ".blend")):
            what = f"instance={self.external(type)}"
        elif script:
            what = f"type=\"{self.facts['scripts'][script]['base']}\""
        elif type in self.facts["classes"]:
            if "Node" not in self.facts["classes"][type]["parents"]:
                raise Wrong("unknown_type", f"{type} is not a node.", "A resource is the value of a property: {\"shape\": {\"type\": \"CircleShape2D\", \"radius\": 10}}")
            what = f"type=\"{type}\""
        else:
            raise Wrong("unknown_type", f"There is no node \"{type}\" in the engine that can be made.", self.meant(api.now(type) or near(type, self.facts["names"])) or "The name of a class, or a scene such as res://enemy.tscn.")
        place = self.after("gd_scene", "ext_resource", "sub_resource") if first else self._place(parent, change.get("before"))
        # In the order of the editor: type, parent, instance.
        parts = [what, *([] if first else [f"parent={quote(parent)}"])]
        self.insert(place, f"[node name={quote(name)} {' '.join(parts if what.startswith('type') else reversed(parts))}]\n")
        self._change(path, {"script": script, **change} if script else change)

    def do_node(self, change: dict[str, Any]) -> None:
        if not {"set", "script", "groups"} & set(change):
            raise Wrong("usage", "Nothing to change.", EXAMPLES["node"])
        path = self.node(change["node"])
        if self.block_of(path) is None:
            self._open(path)
        self._change(path, change)

    def _open(self, path: str) -> None:
        """A node inside an instance gets a block of its own, for what is different here."""
        parent, _, name = path.rpartition("/")
        around = [p for p in (path.rsplit("/", n)[0] for n in range(1, path.count("/") + 1)) if (at := self.block_of(p)) is not None and "instance" in self.sections[at].attributes]
        self.insert(self._place(around[0] if around else ".", None), f"[node name={quote(name)} parent={quote(parent or '.')}]\n")
        for p in around[:1]:
            if not any(s.kind == "editable" and s.get("path") == p for s in self.sections):
                self.insert(len(self.blocks), f"[editable path={quote(p)}]\n")

    def _change(self, path: str, change: dict[str, Any]) -> None:
        if "script" in change:
            script = change["script"]
            script = next((p for p, f in self.facts["scripts"].items() if f["name"] == script), script) if script else None
            written = None if script is None else self.external(str(script))  # First, because it moves the blocks.
            self.property(self._at(path), "script", written)
        if "groups" in change:
            groups = change["groups"]
            if not isinstance(groups, list) or not all(isinstance(g, str) for g in groups):
                raise Wrong("wrong_value", "groups is a list of names.")
            self.attribute(self._at(path), "groups", f"[{', '.join(quote(g) for g in groups)}]" if groups else None)
        values = change.get("set", {})
        if not isinstance(values, dict):
            raise Wrong("usage", "set is an object with properties and their values.", EXAMPLES["node"])
        for name, value in values.items():
            self._set(path, name, value)

    def _at(self, path: str) -> int:
        at = self.block_of(path)
        assert at is not None
        return at

    def _set(self, path: str, name: str, value: Any) -> None:
        if name in ("name", "parent", "type"):
            raise Wrong("usage", f"\"{name}\" is not a property to set.", EXAMPLES["move"] if name != "type" else "Add a node of the other type and remove this one.")
        if name == "script":
            return self._change(path, {"script": value})
        node = self.scenes.tree(self.file)[path]
        known = self.scenes.known(node, "properties")
        outer, _, rest = name.partition(":")
        if rest:  # Of a resource that is the value of a property.
            now = self.sections[self._at(path)].value(outer)
            found = REFERENCE.fullmatch(now or "")
            at = next((i for i, s in enumerate(self.sections) if found and found[1] == "Sub" and s.kind == "sub_resource" and s.get("id") == found[2]), None)
            if at is None or ":" in rest:
                raise Wrong("no_resource", f"\"{outer}\" of {path} holds no resource inside this scene, so \"{rest}\" can't be set.", f"Set {outer} to a new one: {{\"type\": \"...\", \"{rest}\": ...}}" if now is None else "Is it in a file of its own? Then change that file.")
            section = self.sections[at]
            inside = Node(section.get("type"), self.scenes.script_of(self.file, section))
            self.above = section.get("id")
            written = None if value is None else self.value(rest, value, self._wanted(rest, self.scenes.known(inside, "properties"), inside.type), None)
            self.above = ""
            at = next(i for i, s in enumerate(self.sections) if s.kind == "sub_resource" and s.get("id") == section.get("id"))
            self.property(at, rest, written)
            return
        wanted = self._wanted(name, known, node.type or path)
        written = None if value is None else self.value(name, value, wanted, path)
        at = self._at(path)
        self.property(at, name, written)
        if (int(wanted[0]) if isinstance(wanted, list) else int(wanted)) == 24:  # An exported node is only found when its name is in the header.
            listed = [plain_text(p) for p in re.findall(r'"(?:[^"\\]|\\.)*"', self.sections[at].attributes.get("node_paths", ""))]
            names = [p for p in listed if p != name] + [name] * (written or "").startswith("NodePath(")
            if names != listed:
                self.attribute(at, "node_paths", f"PackedStringArray({', '.join(quote(p) for p in names)})" if names else None)

    def _own(self, path: str) -> int:
        """The block of a node that can be moved or removed."""
        at = self.block_of(path)
        if path == ".":
            raise Wrong("no_root", "The root of a scene can't be moved, copied or removed.")
        if at is None or not {"type", "instance", "instance_placeholder"} & set(self.sections[at].attributes):
            raise Wrong("inside_instance", f"\"{path}\" comes from another scene that is used here.", "Change that scene, or hide the node here with {\"visible\": false}.")
        return at

    def do_remove(self, change: dict[str, Any]) -> None:
        path = self.node(change["remove"])
        self._own(path)
        for node, name, value, target in self._paths():
            if self._below(target, path) and not self._below(node, path):
                self.warnings.append({"code": "path_broken", "message": f"\"{name}\" of \"{node}\" pointed to \"{target}\", which is gone.", "severity": "warning"})
        self.remove({i for i, s in enumerate(self.sections) if s.kind == "node" and self._below(self.scenes.path_of(s), path) or s.kind == "connection" and (self._below(s.get("from"), path) or self._below(s.get("to"), path)) or s.kind == "editable" and self._below(s.get("path"), path)})

    def _paths(self) -> list[tuple[str, str, str, str]]:
        """Every path to a node in a property of a node: whose, which property, its value, and where it leads."""
        found = []
        for s in self.sections:
            if s.kind == "node":
                for name, value, _ in s.properties:
                    match = re.fullmatch(r'NodePath\(("(?:[^"\\]|\\.)*")\)', value)
                    path = plain_text(match[1]).partition(":")[0] if match else ""
                    if path and not path.startswith(("/", "%")):
                        found.append((self.scenes.path_of(s), name, value, posixpath.normpath(posixpath.join(self.scenes.path_of(s), path))))
        return found

    def do_move(self, change: dict[str, Any]) -> None:
        old = self.node(change["move"])
        if old == "." and set(change) == {"move", "name"}:  # Paths don't contain the name of the root.
            self._allowed(change["name"])
            self.attribute(self._at("."), "name", quote(change["name"]))
            return
        self._own(old)
        if not {"to", "name", "before"} & set(change):
            raise Wrong("usage", "Move it where?", EXAMPLES["move"])
        parent = self.node(change["to"]) if "to" in change else posixpath.dirname(old) or "."
        if self._below(parent, old):
            raise Wrong("wrong_parent", f"\"{old}\" can't be moved into itself.")
        name = change.get("name", old.rpartition("/")[2])
        new = old if old == (name if parent == "." else f"{parent}/{name}") else self._free(parent, name)
        paths = self._paths()

        def moved(path: str) -> str:
            return new + path[len(old):] if self._below(path, old) else path

        if "to" in change and parent != (posixpath.dirname(old) or ".") or "before" in change:
            before = None
            if change.get("before") is not None:
                before = self.sections[self._place(parent, change["before"])]
                if self._below(self.scenes.path_of(before), old):
                    raise Wrong("node_not_found", "A node can't be put before itself.")
            numbers = [i for i, s in enumerate(self.sections) if s.kind == "node" and self._below(self.scenes.path_of(s), old)]
            taken = [self.blocks[i] for i in numbers]
            target = self.scenes.path_of(before) if before else None
            self.remove(set(numbers))
            at = self.block_of(target) if target else self._place(parent, None)
            for n, block in enumerate(taken):
                self._insert_raw(at + n, block)
        self._rename(old, new, parent, name, moved)
        for node, prop, value, target in paths:
            if moved(node) == node and moved(target) == target:
                continue
            tail = plain_text(value[9:-1]).partition(":")
            changed = posixpath.relpath(moved(target), moved(node)) + tail[1] + tail[2]
            if changed != plain_text(value[9:-1]):
                self.property(self._at(moved(node)), prop, f"NodePath({quote(changed)})")
        self._warn_animations(old)

    def do_copy(self, change: dict[str, Any]) -> None:
        old = self.node(change["copy"])
        at = self._own(old)
        parent = self.node(change["to"]) if "to" in change else posixpath.dirname(old) or "."
        if self._below(parent, old):
            raise Wrong("wrong_parent", f"\"{old}\" can't be copied into itself.")
        name = change.get("name")
        if name is None:  # The next number that is free.
            begin = old.rpartition("/")[2].rstrip("0123456789")
            there, number = self.scenes.tree(self.file), 2
            while (begin + str(number) if parent == "." else f"{parent}/{begin}{number}") in there:
                number += 1
            name = f"{begin}{number}"
        new = self._free(parent, name)

        def moved(path: str) -> str:
            return new + path[len(old):] if self._below(path, old) else path

        numbers = [i for i, s in enumerate(self.sections) if s.kind == "node" and self._below(self.scenes.path_of(s), old)]
        paths = [found for found in self._paths() if self._below(found[0], old)]
        if change.get("before") is not None or parent != (posixpath.dirname(old) or "."):
            at = self._place(parent, change.get("before"))
        else:  # Right behind the first one.
            at = max(numbers) + 1
        copies = []
        for i in numbers:
            whole = old == self.scenes.path_of(self.sections[i])
            values = {"parent": parent if whole else moved(self.sections[i].get("parent")), **({"name": name} if whole else {}), "unique_id": None, "parent_id_path": None, **({"index": None} if whole else {})}
            copies.append(self._with(self.blocks[i], values))
        for n, block in enumerate(copies):
            self._insert_raw(at + n, block)
        for s in [s for s in self.sections if s.kind in ("connection", "editable")]:
            # What the copy sends to others goes along, as in the editor. What others send to the first one doesn't.
            if self._below(s.get("from") if s.kind == "connection" else s.get("path"), old):
                values = {key: moved(s.get(key)) for key in (("from", "to") if s.kind == "connection" else ("path",))}
                self.insert(self.after(s.kind), self._with(self.blocks[self.sections.index(s)], values))
        self.changed()
        for node, prop, value, target in paths:
            tail = plain_text(value[9:-1]).partition(":")
            path = posixpath.relpath(moved(target), moved(node)) + tail[1] + tail[2]
            if path != plain_text(value[9:-1]):
                self.property(self._at(moved(node)), prop, f"NodePath({quote(path)})")
        inside = [self.scenes.path_of(s) for s in self.sections if s.kind == "node" and self._below(self.scenes.path_of(s), new)]
        for path in inside:
            if self.sections[self._at(path)].value("unique_name_in_owner") == "true":
                self.property(self._at(path), "unique_name_in_owner", None)
                self.warnings.append({"code": "path_broken", "message": f"\"{path}\" has no unique name, because only one node can be %{path.rpartition('/')[2]}.", "severity": "warning"})
        if change.get("own", any(":" in name for name in change.get("set") or {})):
            self._own_resources(inside)
        self._change(new, change)

    def _own_resources(self, nodes: list[str]) -> None:
        """Gives these nodes copies of the resources inside the scene, also of those that other resources use."""
        renamed: dict[str, str] = {}
        blocks = {s.get("id"): i for i, s in enumerate(self.sections) if s.kind == "sub_resource"}
        waiting = [self.blocks[self._at(path)] for path in nodes]
        while waiting:
            for kind, id in REFERENCE.findall(waiting.pop()):
                if kind == "Sub" and id in blocks and id not in renamed:
                    renamed[id] = self._new_id(re.sub(r"_\w{1,6}$", "", id) or id)
                    while renamed[id] in list(renamed.values())[:-1]:
                        renamed[id] += "_"
                    waiting.append(self.blocks[blocks[id]])

        def with_new(block: str) -> str:
            return re.sub(r'SubResource\(\s*"([^"]*)"\s*\)', lambda m: f'SubResource("{renamed.get(m[1], m[1])}")', block)

        for path in nodes:
            at = self._at(path)
            self.blocks[at] = with_new(self.blocks[at])
        for id in sorted(renamed, key=lambda id: blocks[id]):  # In the same order, so that each stands above what uses it.
            self.insert(self.after("sub_resource"), with_new(self._with(self.blocks[blocks[id]], {"id": renamed[id]})))
        self.changed()

    @staticmethod
    def _with(block: str, values: dict[str, str | None]) -> str:
        """A block with other values in its header. None takes one out; what isn't there stays away."""
        for name, value in values.items():
            places = parse(block)[0].places
            if name in places:
                begin, end = places[name]
                block = block[:begin].rstrip(" ") + block[end:] if value is None else block[:begin] + f"{name}={quote(value)}" + block[end:]
        return block

    def _insert_raw(self, at: int, block: str) -> None:
        self.blocks[at - 1] = self.blocks[at - 1].rstrip("\n") + "\n\n"
        self.blocks.insert(at, block.rstrip("\n") + ("\n" if at == len(self.blocks) else "\n\n"))
        self.sections.insert(at, parse(block)[0])

    def _rename(self, old: str, new: str, parent: str, name: str, moved: Any) -> None:
        for i in range(len(self.blocks)):
            s = parse(self.blocks[i])[0]
            values: dict[str, str | None] = {}
            if s.kind == "node" and "parent" in s.attributes:
                path = self.scenes.path_of(s)
                if path == old:
                    values = {"name": name, "parent": parent, **(dict.fromkeys(("index", "parent_id_path")) if parent != (posixpath.dirname(old) or ".") else {})}
                elif self._below(path, old):
                    values = {"parent": moved(s.get("parent"))}
            elif s.kind == "connection":
                values = {end: moved(s.get(end)) for end in ("from", "to")}
            elif s.kind == "editable":
                values = {"path": moved(s.get("path"))}
            for key, value in values.items():
                if value is None and key in s.attributes or value is not None and s.get(key) != value:
                    self.sections[i] = parse(self.blocks[i])[0]
                    self._attribute_raw(i, key, None if value is None else quote(value))
        self.changed()

    def _attribute_raw(self, at: int, name: str, value: str | None) -> None:
        begin, end = self.sections[at].places[name]
        block = self.blocks[at]
        self.blocks[at] = block[:begin].rstrip(" ") + block[end:] if value is None else block[:begin] + f"{name}={value}" + block[end:]

    def _warn_animations(self, old: str) -> None:
        name = old.rpartition("/")[2]
        if any(s.kind == "sub_resource" and s.get("type") == "Animation" and re.search(rf'(?<![\w]){re.escape(name)}(?![\w])', v) for s in self.sections for n, v, _ in s.properties if n.endswith("/path")):
            self.warnings.append({"code": "path_broken", "message": f"An animation in this scene has a track for \"{name}\". Its path was not changed.", "severity": "warning"})

    def do_connect(self, change: dict[str, Any]) -> None:
        ends = self._ends(change)
        if self._connection(ends) is not None:
            raise Wrong("already_connected", "This connection is there already.")
        self.insert(self.after("connection") or self.after("node"), f"[connection {' '.join(f'{k}={quote(v)}' for k, v in ends.items())}]\n")

    def do_disconnect(self, change: dict[str, Any]) -> None:
        at = self._connection(self._ends(change))
        if at is None:
            there = [f"{s.get('from')}.{s.get('signal')} -> {s.get('to')}.{s.get('method')}" for s in self.sections if s.kind == "connection"]
            raise Wrong("not_connected", "There is no such connection in this scene.", "There are: " + "; ".join(there) if there else "It has none. A connection made in a script isn't here.")
        self.remove({at})

    def _ends(self, change: dict[str, Any]) -> dict[str, str]:
        return {"signal": str(change.get("connect", change.get("disconnect"))), "from": self.node(change["from"]), "to": self.node(change.get("to", ".")), "method": str(change["method"])}

    def _connection(self, ends: dict[str, str]) -> int | None:
        return next((i for i, s in enumerate(self.sections) if s.kind == "connection" and all(s.get(k) == v for k, v in ends.items())), None)


def _changes(given: Any) -> list[dict[str, Any]]:
    """Says what is wrong with the shape before anything is started."""
    if not isinstance(given, list) or not given or not all(isinstance(c, dict) for c in given):
        raise Stop("usage", "Changes are a JSON list of objects.", f"For example [{EXAMPLES['add']}]", 2)
    needed = {"connect": ("from", "method"), "disconnect": ("from", "method")}
    for number, change in enumerate(given, 1):
        kinds = [k for k in FIELDS if k in change]
        if len(kinds) != 1:
            raise Stop("usage", f"Change {number} needs exactly one of: {', '.join(FIELDS)}.", "For example " + " or ".join(EXAMPLES[k] for k in (kinds or FIELDS)), 2)
        wrong = [k for k in change if k != kinds[0] and k not in FIELDS[kinds[0]]] + [k for k in needed.get(kinds[0], ()) if k not in change]
        if wrong or not isinstance(change[kinds[0]], str):
            raise Stop("usage", f"Change {number}: " + (f"unknown or missing: {', '.join(wrong)}." if wrong else f"\"{kinds[0]}\" is a text."), f"For example {EXAMPLES[kinds[0]]}", 2)
    return given


def _types_in(value: Any) -> set[str]:
    """The names of the classes that the changes speak of."""
    if isinstance(value, list):
        return set().union(*map(_types_in, value))
    if not isinstance(value, dict):
        return set()
    own = {value[k] for k in ("add", "type") if isinstance(value.get(k), str) and re.fullmatch(r"\w+", value[k])}
    return own.union(*map(_types_in, value.values()))


def _errors(scenes: Scenes, facts: dict[str, Any]) -> list[dict[str, Any]]:
    scenes.problems = []
    return scenes.compare(facts)


def scene(result: Result, engine: str, project: Path, given: str, changes: Any, *, dry_run: bool, timeout: float) -> None:
    from .project import Game, ensure_imported, output_folder

    path, file = scene_path(project, given)
    changes = _changes(changes)
    scenes = Scenes(project)
    there = path.exists()
    if there and file not in scenes.files:
        raise Stop("scene_not_read", f"{file} can't be read, or is in a folder the engine skips.", _scenes_there(scenes), 2)
    if not there and "add" not in changes[0]:
        raise Stop("scene_not_found", f"There is no scene {file}.", f"{_scenes_there(scenes)}. To make a new one, begin with its root: [{{\"add\": \"Node2D\", \"name\": \"Main\"}}]", 2)
    raw = path.read_bytes().decode("utf-8-sig") if there else "[gd_scene format=3]\n"
    old = raw.replace("\r\n", "\n")
    if there and (not parse(old) or parse(old)[0].kind != "gd_scene"):
        raise Stop("scene_not_read", f"{file} doesn't begin with [gd_scene].", "", 1)
    ensure_imported(engine, project, timeout)

    names = {n for c in changes for n in (c.get("set") if isinstance(c.get("set"), dict) else {})}
    wanted = {t: sorted({*p, *names}) for t, p in {**{t: [] for t in _types_in(changes)}, **scenes.types()}.items()}
    result.data.update({"scene": file, "written": False})
    asked = Result("facts")
    with TemporaryFolder() as folder:
        types = Path(folder) / "types.json"
        types.write_text(json.dumps(wanted), encoding="utf-8")
        facts = Game(engine, project, {"mode": "facts", "types": str(types)}, asked).finish(timeout).get("facts")
    if not facts:
        result.problems += asked.problems
        result.data.update(asked.data)
        return

    scenes.strict = True
    scenes.classes, scenes.scripts, scenes.names = facts["classes"], facts["scripts"], facts["names"]
    known = {(p["code"], p["message"], p["file"]) for p in _errors(scenes, facts)}
    editor = Editor(scenes, project, file, old, facts)
    before = editor.unused()
    for number, change in enumerate(changes, 1):
        try:
            editor.apply(change)
        except Wrong as wrong:
            result.problem(wrong.code, f"Change {number}: {wrong.message}", file=file, hint=wrong.hint)
            return
    editor.drop_unused(before)
    new = editor.text()
    scenes.files[file] = parse(new)
    scenes.trees.clear()
    fresh = [p for p in _errors(scenes, facts) if (p["code"], p["message"], p["file"]) not in known]
    for p in fresh + [{**w, "file": file} for w in editor.warnings]:
        serious = p["severity"] == "error"
        # The line is of a text that was never written.
        result.problem(p["code"], p["message"], severity=p["severity"], file=p["file"], line=0 if serious and p["file"] == file else p.get("line", 0), hint=p.get("hint", ""))
    if not result.ok:
        return

    # The last word is of the engine itself. In a folder it doesn't import, because the scene isn't there yet.
    trial = output_folder(project) / f"trial_{os.getpid()}.tscn"
    trial.write_text(new, encoding="utf-8", newline="\n")
    try:
        tried = Result("facts")
        Game(engine, project, {"mode": "facts", "load": f"res://.bouldercat/{trial.name}"}, tried).finish(timeout)
    finally:
        trial.unlink(missing_ok=True)
    for p in tried.problems:
        if p["severity"] == "error" and trial.name in p["message"] + p.get("file", ""):
            result.problem(p["code"], f"{p['message']}", file=file, hint=p.get("hint", ""))
    if not result.ok:
        return

    lines = [line.rstrip("\n") for line in difflib.unified_diff(old.splitlines() if there else [], new.splitlines(), lineterm="", n=1)][2:]
    result.data.update({"changes": len(changes), "written": not dry_run and new != old, "diff": lines[:80] + ([f"... and {len(lines) - 80} lines more"] if len(lines) > 80 else [])})
    if not dry_run and (new != old or not there):
        path.parent.mkdir(parents=True, exist_ok=True)
        half = path.with_name(f"{path.name}.{os.getpid()}")
        half.write_bytes((new.replace("\n", "\r\n") if "\r\n" in raw else new).encode())
        os.replace(half, path)
    result.next.append(f'./bouldercat check "{project}"')
