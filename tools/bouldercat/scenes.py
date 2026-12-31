"""Finds the mistakes in .tscn and .tres files that the engine passes over in silence.

Godot leaves out what it doesn't know: a misspelled property, a value of the wrong kind, a child of a node that isn't there.
So the text is read here, with line numbers, and compared with what the engine itself says about its classes and about the
scripts of the project (the facts, collected by runtime/harness.gd). Whatever can't be known for certain is not reported.
"""

from __future__ import annotations

import difflib
import posixpath
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any, Iterator

from . import api, scripts, touching

SKIP_FOLDERS = {".godot", ".git", ".bouldercat"}  # The same as in runtime/harness.gd.

_STRING = r'"(?:[^"\\]|\\.)*"'
_TOKEN = re.compile(rf"{_STRING}|[\[({{\])}}\n]", re.S)
_ATTRIBUTE = re.compile(rf"(\w+)\s*=\s*({_STRING}|\w+\((?:{_STRING}|[^()\"])*\)|\[(?:{_STRING}|[^\[\]\"])*\]|[^\s\]]+)", re.S)
_PROPERTY = re.compile(rf"({_STRING}|[^\s=\"]+)[ \t]*=[ \t]*")
REFERENCE = re.compile(r'(Ext|Sub)Resource\(\s*"?([^"\s)]+)"?\s*\)')

# Kinds of values, by the numbers of Variant.Type. Within a kind the engine converts, between them the value is lost.
_KINDS = {
    "a number or boolean": (1, 2, 3), "a text": (4, 21, 22), "a vector": (5, 6, 9, 10, 12, 13), "a rectangle": (7, 8), "a transform": (11, 15, 17, 18, 19),
    "a plane": (14,), "a box": (16,), "a color": (20,), "a resource": (24,), "a dictionary": (27,), "a list": (28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38),
}
KIND = {number: kind for kind, numbers in _KINDS.items() for number in numbers}
_WRITTEN = {
    **dict.fromkeys(("Vector2", "Vector2i", "Vector3", "Vector3i", "Vector4", "Vector4i"), "a vector"), **dict.fromkeys(("Rect2", "Rect2i"), "a rectangle"),
    **dict.fromkeys(("Transform2D", "Transform3D", "Basis", "Quaternion", "Projection"), "a transform"), "Plane": "a plane", "AABB": "a box", "Color": "a color",
    "NodePath": "a text", "ExtResource": "a resource", "SubResource": "a resource", "Array": "a list", "Dictionary": "a dictionary",
}

# What a node needs to show or play something.
EMPTY = {
    **dict.fromkeys(("Sprite2D", "Sprite3D", "TextureRect", "NinePatchRect", "PointLight2D"), ("texture",)), **dict.fromkeys(("AnimatedSprite2D", "AnimatedSprite3D"), ("sprite_frames",)),
    **dict.fromkeys(("MeshInstance2D", "MeshInstance3D"), ("mesh",)), **dict.fromkeys(("MultiMeshInstance2D", "MultiMeshInstance3D"), ("multimesh",)),
    "GPUParticles2D": ("process_material",), "GPUParticles3D": ("process_material", "draw_pass_1"), "WorldEnvironment": ("environment",),
    **dict.fromkeys(("AudioStreamPlayer", "AudioStreamPlayer2D", "AudioStreamPlayer3D"), ("stream",)),
}
_FILE = 'ExtResource("...")'
_EXAMPLES = dict.fromkeys(("sprite_frames", "mesh", "multimesh", "process_material", "draw_pass_1", "environment"), 'SubResource("...")')


@dataclass
class Section:
    kind: str  # node, sub_resource, ext_resource, connection, resource, gd_scene, ...
    line: int
    attributes: dict[str, str]
    properties: list[tuple[str, str, int]] = field(default_factory=list)  # Name, text of the value, line.
    # Where it is in the text, for whoever changes it: the header, its attributes, and the properties with their values.
    start: int = 0
    header_end: int = 0
    places: dict[str, tuple[int, int]] = field(default_factory=dict)
    places_of_values: dict[str, tuple[int, int]] = field(default_factory=dict)

    def get(self, name: str) -> str:
        return plain_text(self.attributes.get(name, ""))

    def value(self, name: str) -> str | None:
        return next((value for n, value, _ in self.properties if n == name), None)


@dataclass
class Node:
    """What is known about one node. An empty type means: unknown, so nothing is said about it."""

    type: str = ""
    script: str = ""  # res:// path, "" for none, "?" when it can't be known.
    closed: bool = False  # An instance of something that can't be read here, such as a .glb. Anything may be inside.


def plain_text(value: str) -> str:
    return re.sub(r"\\(.)", r"\1", value[1:-1], flags=re.S) if value.startswith('"') else value


def parse(text: str) -> list[Section]:
    sections: list[Section] = []
    at, line = 0, 1

    def end_of(start: int, header: bool) -> int:
        """Where the header or value that begins here ends, past brackets and texts of several lines."""
        depth = 0
        for token in _TOKEN.finditer(text, start):
            if token[0] in ("[", "(", "{"):
                depth += 1
            elif token[0] in ("]", ")", "}"):
                depth -= 1
                if header and depth == 0:
                    return token.end()
            elif token[0] == "\n" and depth <= 0:
                return token.start()
        return len(text)

    while at < len(text):
        if text[at] in " \t\r\n":
            line += text[at] == "\n"
            at += 1
            continue
        found = None
        if text[at] == "[":
            end = end_of(at, True)
            header = text[at + 1:end - 1]
            found_there = list(_ATTRIBUTE.finditer(header))
            places = {m[1]: (at + 1 + m.start(), at + 1 + m.end()) for m in found_there}
            sections.append(Section(header.split(None, 1)[0] if header.strip() else "", line, {m[1]: m[2] for m in found_there}, start=at, header_end=end, places=places))
        elif text[at] != ";" and sections and (found := _PROPERTY.match(text, at)):
            end = end_of(found.end(), False)
            sections[-1].properties.append((plain_text(found[1]), text[found.end():end].strip(), line))
            sections[-1].places_of_values[plain_text(found[1])] = (at, found.end() + len(text[found.end():end].rstrip()))
        else:  # A comment, or something the engine itself reports.
            end = text.find("\n", at)
            end = len(text) if end < 0 else end
        line += text.count("\n", at, end)
        at = end
    return sections


def _walk(folder: Path) -> Iterator[Path]:
    for path in sorted(folder.iterdir()):
        if path.is_dir():
            if path.name not in SKIP_FOLDERS and not path.is_symlink() and not (path / ".gdignore").exists():
                yield from _walk(path)
        else:
            yield path


def _kind_of(value: str) -> str:
    """The kind of a value as it is written, "" when it isn't clear."""
    if value.startswith(('"', '&"', '^"')):
        return "a text"
    if value[:1] in ("[", "{"):
        return "a list" if value[0] == "[" else "a dictionary"
    if value in ("true", "false") or re.fullmatch(r"[-+]?[\d.][\w.+-]*", value):
        return "a number or boolean"
    name = re.match(r"(\w+)[(\[]", value)
    if name:
        return "a list" if name[1].startswith("Packed") and name[1].endswith("Array") else _WRITTEN.get(name[1], "")
    return ""


def near(name: str, names: Any) -> str:
    same = [n for n in names if n.lower() == name.lower() and n != name]
    if len(same) == 1:
        return same[0]
    close = difflib.get_close_matches(name, list(names), 1, 0.7)
    return close[0] if close else ""


def near_path(path: str, paths: Any) -> str:
    """What to say about the path of a node that isn't there."""
    name = path.rpartition("/")[2].lower()
    same = [p for p in paths if p != path and p.rpartition("/")[2].lower() == name]
    if len(same) > 1:
        return "Did you mean one of these? " + ", ".join(f'"{p}"' for p in same[:6])
    return Scenes.meant(same[0] if same else near(path, paths))


class Scenes:
    def __init__(self, project: Path):
        self.project = project
        self.files: dict[str, list[Section]] = {}
        for path in _walk(project):
            if path.suffix not in (".tscn", ".tres"):
                continue
            try:
                self.files["res://" + path.relative_to(project).as_posix()] = parse(path.read_text(encoding="utf-8-sig"))
            except (OSError, UnicodeDecodeError):
                pass  # The engine reports a file that can't be read.
        self.trees: dict[str, dict[str, Node]] = {}
        self.problems: list[dict[str, Any]] = []
        self.classes: dict[str, Any] = {}
        self.scripts: dict[str, Any] = {}
        self.names: list[str] = []
        self.texts: dict[str, scripts.Script] | None = None
        self.strict = False  # See scripts.compare().
        self.given: set[str] = set()
        self.warned: set[str] = set()  # Pictures.
        self.stored: dict[str, list[str]] = {}  # Every file, by its path in small letters. On Linux there can be two.

    def all_files(self) -> list[str]:
        return ["res://" + path.relative_to(self.project).as_posix() for path in _walk(self.project)]

    def types(self) -> dict[str, list[str]]:
        """The classes the engine has to tell about, with the properties that are used of each."""
        found: dict[str, set[str]] = {}
        for file, sections in self.files.items():
            main = sections[0].get("type") if sections else ""
            for s in sections:
                if s.kind in ("node", "sub_resource", "resource"):
                    name = main if s.kind == "resource" else s.get("type")
                    if s.kind == "node" and not name:  # Of a node inside an instance.
                        name = self.tree(file)[self.path_of(s)].type
                    found.setdefault(name, set()).update(n for n, _, _ in s.properties if "/" not in n)
        return {name: sorted(names) for name, names in found.items() if name}

    def compare(self, facts: dict[str, Any]) -> list[dict[str, Any]]:
        from . import translations  # That one needs this file.

        self.classes, self.scripts, self.names = facts.get("classes", {}), facts.get("scripts", {}), facts.get("names", [])
        if self.texts is None:
            self.texts = scripts.read_all(self.project, facts.get("files", []))
        self.given = self._given()
        for path in self.all_files():
            self.stored.setdefault(path.lower(), []).append(path)
        for file in self.files:
            self._file(file)
        self.problems += touching.compare(self)
        self.problems += scripts.compare(self, self.texts, facts.get("actions", []), facts.get("virtuals", {}), self.strict)
        self.problems += translations.compare(self, facts.get("spoken", {}))
        return self.problems

    def _given(self) -> set[str]:
        """Properties that a node may get later: from a script, from the scene that it is put in, or from an animation."""
        found = set().union(*(s.sets | s.texts for s in (self.texts or {}).values()))
        for sections in self.files.values():
            for s in sections:
                for name, value, _ in s.properties:
                    if s.kind == "node" and "type" not in s.attributes:
                        found.add(name)
                    elif name.startswith("tracks/"):
                        found.update(re.findall(r"^NodePath\(\"[^\"]*:(\w+)\"\)", value))
        return found

    # ----------------------------------------------------------------------------------------------------------------------

    def _add(self, code: str, message: str, file: str, line: int, hint: str = "", severity: str = "error") -> None:
        self.problems.append({"code": code, "message": message, "severity": severity, "file": file, "line": line, "hint": hint})

    def external(self, file: str, value: str | None) -> str:
        """The path behind ExtResource("id"); "?" when it is something else."""
        found = REFERENCE.search(value or "")
        if found and found[1] == "Ext":
            for s in self.files[file]:
                if s.kind == "ext_resource" and s.get("id") == found[2]:
                    path = s.get("path")
                    return path if "://" in path else "res://" + posixpath.normpath(posixpath.join(posixpath.dirname(file[6:]), path))
        return "?"

    def script_of(self, file: str, section: Section) -> str:
        value = section.value("script")
        return "" if value in (None, "null") else self.external(file, value)

    @staticmethod
    def path_of(section: Section) -> str:
        """Of a node, seen from the root of its scene."""
        parent = section.attributes.get("parent")
        if parent is None:
            return "."
        parent = plain_text(parent)
        return section.get("name") if parent == "." else f"{parent}/{section.get('name')}"

    def tree(self, file: str) -> dict[str, Node]:
        """All nodes of a scene by path, with what is inside its instances."""
        if file in self.trees:
            return self.trees[file]
        self.trees[file] = {".": Node("", "?", True)}  # For a scene that can't be read or contains itself.
        if file not in self.files:
            return self.trees[file]
        tree: dict[str, Node] = {}
        for s in self.files[file]:
            if s.kind != "node":
                continue
            path = self.path_of(s)
            if "instance" in s.attributes or "instance_placeholder" in s.attributes:
                for name, node in self.tree(self.external(file, s.attributes.get("instance"))).items():
                    tree[path if name == "." else name if path == "." else f"{path}/{name}"] = Node(node.type, node.script, node.closed)
            elif "type" in s.attributes:
                tree[path] = Node(s.get("type"))
            node = tree.setdefault(path, Node("", "?"))
            if s.value("script") is not None:
                node.script = self.script_of(file, s)
        self.trees[file] = tree
        return tree

    @staticmethod
    def find(tree: dict[str, Node], path: str) -> Node | None:
        """None when there is certainly no such node."""
        path = posixpath.normpath(path)
        if path in tree:
            return tree[path]
        parts = path.split("/")
        above = [".", *("/".join(parts[:n]) for n in range(1, len(parts)))]
        if path.startswith(("..", "/")) or any(a in tree and tree[a].closed for a in above):
            return Node("", "?", True)
        return None

    # ----------------------------------------------------------------------------------------------------------------------

    def _file(self, file: str) -> None:
        sections = self.files[file]
        inner = {s.get("id"): s for s in sections if s.kind == "sub_resource"}
        header = sections[0] if sections else Section("", 0, {})
        for s in sections:
            if (header if s.kind == "resource" else s).get("type") in ("StandardMaterial3D", "ORMMaterial3D"):
                self._pictures(file, s)
            if s.kind == "ext_resource":
                self._capitals(file, s)
            if s.kind == "sub_resource":
                if self._type(file, s, s.get("type")):
                    self._properties(file, s, Node(s.get("type"), self.script_of(file, s)), inner)
            elif s.kind == "resource" and header.get("type"):
                self._properties(file, s, Node(header.get("type"), self.script_of(file, s)), inner)
        if any(s.kind == "node" for s in sections):
            self._nodes(file, sections, inner)

    def _capitals(self, file: str, s: Section) -> None:
        """Windows and a Mac open main.gd for Main.gd, so there the engine finds nothing wrong. Elsewhere it does by itself."""
        path = s.get("path")
        stored = self.stored.get(path.lower(), [])
        if stored and path not in stored and (self.project / path[6:]).is_file():
            self._add("scene_file_capitals", f"{path} is called {stored[0]}. This computer finds it, but a finished game doesn't, and neither does Linux.", file, s.line, self.meant(stored[0]))

    def _pictures(self, file: str, s: Section) -> None:
        """Only the editor sees that a picture is used in 3D, and then imports it for that. An agent has no editor."""
        if (s.value("texture_filter") or "3") in ("0", "1") or s.value("no_depth_test") == "true":
            return  # Meant that way, or something of the screen.
        for name, value, line in s.properties:
            picture = self.external(file, value) if name.endswith("_texture") else "?"
            if picture == "?" or picture in self.warned:
                continue
            try:
                text = (self.project / f"{picture[6:]}.import").read_text(encoding="utf-8")
            except OSError:
                continue
            if "\nmipmaps/generate=false" in text:
                self.warned.add(picture)
                wanted = "mipmaps/generate=true and compress/mode=2" + (" and compress/normal_map=1" if name == "normal_texture" else "")
                self._add("texture_flickers", f"{picture} has no smaller copies of itself, so far away it flickers in 3D. It also takes more memory of the graphics card than it needs.", file, line, f"Write {wanted} in {picture[6:]}.import.", "warning")

    def _nodes(self, file: str, sections: list[Section], inner: dict[str, Section]) -> None:
        tree = self.tree(file)
        for s in sections:
            if s.kind == "node":
                path = self.path_of(s)
                parent = plain_text(s.attributes.get("parent", "."))
                if self.find(tree, parent) is None:
                    meant = near_path(parent, [p for p in tree if p != parent and not p.startswith(parent + "/")])
                    self._add("scene_parent_missing", f"The parent \"{parent}\" of node \"{s.get('name')}\" doesn't exist, so the node is left out.", file, s.line, meant or "The path is written from the root, without the name of the root: parent=\".\" is a child of the root.")
                    continue
                if "type" in s.attributes:
                    if not self._type(file, s, s.get("type")):
                        continue
                elif not {"instance", "instance_placeholder"} & set(s.attributes) and tree[path] == Node("", "?") and self.find({k: v for k, v in tree.items() if k != path}, path) is None:
                    self._add("scene_no_type", f"The node \"{path}\" has no type, and no instance has a node with that path.", file, s.line, "Add type=\"...\" or instance=ExtResource(\"...\").")
                    continue
                self._properties(file, s, tree[path], inner)
                if s.get("type") in ("CollisionShape2D", "CollisionShape3D") and s.value("shape") in (None, "null"):
                    self._add("scene_no_shape", f"\"{path}\" has no shape, so it touches nothing.", file, s.line, "Add shape = SubResource(\"...\"), unless a script gives it one.", "warning")
                self._empty(file, s, path)
            elif s.kind == "connection":
                self._connection(file, s, tree)

    def _empty(self, file: str, s: Section, path: str) -> None:
        kind = s.get("type")
        own = (self.texts or {}).get(self.script_of(file, s))
        if own and "_draw" in own.functions:
            return
        for name in EMPTY.get(kind, ()):
            if s.value(name) in (None, "null") and name not in self.given and (name != "stream" or s.value("autoplay") == "true"):
                what = "plays" if name == "stream" else "gives light" if "Light" in kind else "does" if kind == "WorldEnvironment" else "shows"
                self._add("scene_empty_node", f"\"{path}\" has no {name}, so it {what} nothing.", file, s.line, f"Add {name} = {_EXAMPLES.get(name, _FILE)}, unless this is meant.", "warning")
                return

    def _type(self, file: str, s: Section, name: str) -> bool:
        if name in self.classes:
            return True
        own = next((path for path, facts in self.scripts.items() if facts["name"] == name), "")
        if own:
            hint = f"{name} is the class_name of {own}. Write type=\"{self.scripts[own]['base']}\" and script = ExtResource(\"...\")."
        else:
            hint = self.meant(api.now(name) or near(name, self.names))
        self._add("scene_unknown_type", f"There is no class \"{name}\" in the engine that can be made.", file, s.line, hint)
        return False

    @staticmethod
    def meant(name: str) -> str:
        return f"Did you mean \"{name}\"?" if name else ""

    def known(self, node: Node, what: str) -> dict[str, Any] | None:
        """The properties, signals or methods of a node with its script. None when they can't be known."""
        if node.type not in self.classes or node.script and node.script not in self.scripts:
            return None
        return {**self.classes[node.type][what], **(self.scripts[node.script][what] if node.script else {})}

    def _properties(self, file: str, s: Section, node: Node, inner: dict[str, Section]) -> None:
        facts = self.classes.get(node.type)
        script = self.scripts.get(node.script)
        if facts and script and script["base"] not in facts["parents"]:
            line = next((n for name, _, n in s.properties if name == "script"), s.line)
            self._add("scene_wrong_script", f"{node.script} extends {script['base']}, but this is a {node.type}. The engine doesn't attach it.", file, line, f"Use type=\"{script['base']}\", or write 'extends {node.type}' in the script.")
            return
        known = self.known(node, "properties")
        if known is None:
            return
        for name, value, line in s.properties:
            if name in known:
                self._value(file, name, value, line, known[name], inner)
            # Names with a slash or a number are made up while loading, such as those of a TileSet.
            elif name == "libraries" and node.type in ("AnimationPlayer", "AnimationTree"):
                pass  # How Godot 4.0 wrote them. It still reads that.
            elif name == "__meta__":
                pass  # What the editor of Godot 3 remembered.
            elif (not re.search(r"/|_\d+$", name) or name.startswith("theme_override_")) and not (script and script["own_set"]):
                now = api.OLD.get(name, "").rpartition(".")[2]
                self._add("scene_unknown_property", f"{node.type}{' with ' + node.script if node.script else ''} has no property \"{name}\", so the engine leaves it out.", file, line, self.meant(now if now in known else near(name, known)))

    def _value(self, file: str, name: str, value: str, line: int, wanted: Any, inner: dict[str, Section]) -> None:
        number, classes = wanted if isinstance(wanted, list) else (wanted, [])
        kind, given = KIND.get(int(number), ""), _kind_of(value)
        # What begins with _ is for the engine itself, and there it isn't exact about the kind. Nor for a resource of no class.
        if not kind or not given or name.startswith("_") or kind == "a resource" and not classes:
            return
        if kind != given:
            # The path of a node, for an exported node. And a color may be written as a text.
            if not (kind == "a resource" and value.startswith("NodePath(") or kind == "a color" and given == "a text"):
                self._add("scene_wrong_value", f"\"{name}\" is {kind}, not {given}: {value[:60]}", file, line)
            return
        found = REFERENCE.match(value)
        if classes and found and found[1] == "Sub" and found[2] in inner:
            resource = inner[found[2]]
            facts = self.classes.get(resource.get("type"))
            if facts and resource.value("script") is None and not set(classes) & set(facts["parents"]):
                self._add("scene_wrong_value", f"\"{name}\" takes {' or '.join(classes)}, not a {resource.get('type')}.", file, line)

    def _connection(self, file: str, s: Section, tree: dict[str, Node]) -> None:
        nodes = []
        for end in ("from", "to"):
            node = self.find(tree, s.get(end))
            if node is None:
                self._add("scene_node_missing", f"The connection of \"{s.get('signal')}\" is {end} \"{s.get(end)}\", but that node doesn't exist.", file, s.line, near_path(s.get(end), tree))
                return
            nodes.append(node)
        for node, what, name in ((nodes[0], "signals", s.get("signal")), (nodes[1], "methods", s.get("method"))):
            known = self.known(node, what)
            if known is not None and name not in known:
                place = f"{node.type}{' with ' + node.script if node.script else ' without a script'}"
                self._add(f"scene_unknown_{what[:-1]}", f"{place} has no {'signal' if what == 'signals' else 'function'} \"{name}\".", file, s.line, self.meant(near(name, known)))
