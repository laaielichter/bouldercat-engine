"""Finds areas, bodies and rays that can never notice anything, because nothing in the game is on a layer that they look at.

Godot says nothing about it, and an agent looks for the mistake in the script. A layer counts as used when any scene, set of
tiles or script puts something on it. When a script puts something on a layer that isn't written there as a number, nothing is said.
"""

from __future__ import annotations

import ast
import posixpath
import re
from typing import TYPE_CHECKING, Any, Iterator

if TYPE_CHECKING:
    from .scenes import Scenes

_BODIES = {"PhysicsBody2D", "PhysicsBody3D", "TileMap", "TileMapLayer", "GridMap", "CSGShape3D", "SoftBody3D"}
_AREAS = {"Area2D", "Area3D"}
_RAYS = {"RayCast2D", "RayCast3D", "ShapeCast2D", "ShapeCast3D"}
_SIGNALS = {f"{what}_{how}": what for what in ("body", "area") for how in ("entered", "exited", "shape_entered", "shape_exited")}
_COMMENT = re.compile(r'"(?:[^"\\\n]|\\.)*"|\'(?:[^\'\\\n]|\\.)*\'|(#[^\n]*)')
_NEW = re.compile(r"\b(\w+(?:Body|Bone|Area)[23]D|TileMap|TileMapLayer|GridMap|CSG\w+3D)\.new\b")
_MADE = "addons/bouldercat/"  # Its bodies are on layer 1, and the masks in there belong to questions, not to nodes.


class _Unclear(Exception):
    """Something in the game puts things on layers that can't be read here."""


def _number(text: str) -> int:
    """The value of a sum such as 1 << 2 | 8."""
    def value(node: ast.AST) -> int:
        if isinstance(node, ast.Constant) and type(node.value) is int:
            return node.value
        if isinstance(node, ast.BinOp) and isinstance(node.op, (ast.LShift, ast.BitOr, ast.Add)):
            a, b = value(node.left), value(node.right)
            return a | b if isinstance(node.op, ast.BitOr) else a + b if isinstance(node.op, ast.Add) else a << min(b, 32)
        raise _Unclear
    try:
        return value(ast.parse(text.strip(), mode="eval").body)
    except (SyntaxError, ValueError):
        raise _Unclear from None


def _script_layers(text: str) -> int:
    """The layers that a script puts something on."""
    layers = 0
    for m in re.finditer(r"\bcollision_layer\b(\"|')?\s*(\|?=(?!=))?([^\n;]*)|\bset_collision_layer(_value)?\b([^\n;]*)|\b(?:body_create|area_create|body_set_collision_layer|area_set_collision_layer)\b", text):
        if m[2] and not m[1]:
            layers |= _number(m[3])
        elif m[5] is not None:
            given = re.match(r"\(\s*([^,()]+)\s*(?:,\s*\w+\s*)?\)\s*$", m[5])
            if not given:
                raise _Unclear
            layers |= 1 << max(0, _number(given[1]) - 1) if m[4] else _number(given[1])
        elif m[1] or m[0].startswith(("body", "area")):
            raise _Unclear
    return layers


class Layers:
    def __init__(self, scenes: Scenes):
        self.scenes = scenes
        self.used: dict[tuple[str, str], int] = {}  # Of ("body" or "area", "2D" or "3D").
        self.places: dict[tuple[str, str, int], str] = {}  # Something that is on a layer, for the hint.
        self.files = scenes.all_files()
        self.scripts: dict[str, str] = {}
        for file in self.files:
            if file.endswith(".gd"):
                text = (scenes.project / file[6:]).read_text(encoding="utf-8-sig", errors="replace")
                self.scripts[file] = _COMMENT.sub(lambda m: "" if m[1] else m[0], text)
        self.names: dict[str, str] = {}

    def kind(self, type: str) -> str:
        parents = {type, *self.scenes.classes.get(type, {}).get("parents", [])}
        return "body" if parents & _BODIES else "area" if parents & _AREAS else "ray" if parents & _RAYS else ""

    def put(self, what: str, dimension: str, layers: int, place: str) -> None:
        self.used[what, dimension] = self.used.get((what, dimension), 0) | layers
        for n in range(32):
            if layers >> n & 1:
                self.places.setdefault((what, dimension, n + 1), place)

    def collect(self) -> None:
        """All layers that anything in the game is on. Raises _Unclear when that can't be known."""
        scenes = self.scenes
        attached = {node.script for file in scenes.files if file.endswith(".tscn") for node in scenes.tree(file).values()}
        for file in self.files:
            if file.endswith((".gdextension", ".scn")):
                raise _Unclear
            elif file.endswith((".res", ".tmx")) and b"collision_layer" in (scenes.project / file[6:]).read_bytes():
                raise _Unclear
        own = "\n".join(text for file, text in self.scripts.items() if _MADE not in file)
        for file, text in self.scripts.items():
            if _MADE in file:
                name = re.search(r"^class_name (\w+)", text, re.M)
                if file not in attached and not (name and re.search(rf"\b{name[1]}\b", own)):
                    continue
            else:
                for dimension in ("2D", "3D"):
                    for what in ("body", "area"):
                        self.put(what, dimension, _script_layers(text), file)
            for m in _NEW.finditer(text):
                self.put("area" if "Area" in m[1] else "body", "2D" if "2D" in m[1] or "TileMap" in m[1] else "3D", 1, file)
        for file, sections in scenes.files.items():
            main = sections[0].get("type") if sections else ""
            tree = scenes.tree(file) if file.endswith(".tscn") else {}
            if any(node.closed for node in tree.values()):  # A model can bring bodies along.
                self.put("body", "3D", 1, file)
            for s in sections:
                if s.kind == "node":
                    node = tree[scenes.path_of(s)]
                    what = self.kind(node.type)
                    given = s.value("collision_layer")
                    if what in ("body", "area") and (given or "type" in s.attributes) and not (node.type.startswith("CSG") and s.value("use_collision") != "true"):
                        self.put(what, "2D" if "2D" in node.type or "TileMap" in node.type else "3D", _number(given or "1"), f"{file[6:]} {scenes.path_of(s)}".replace(" .", ""))
                elif (main if s.kind == "resource" else s.get("type")) == "TileSet":
                    for name, value, _ in s.properties:
                        if re.fullmatch(r"physics_layer_\d+/\w+", name):
                            self.put("body", "2D", _number(value) if name.endswith("/collision_layer") else 0, file)
                    if any("physics_layer_" in name for name, _, _ in s.properties) and not any(name.endswith("/collision_layer") for name, _, _ in s.properties):
                        self.put("body", "2D", 1, file)
                elif any(name.startswith("tracks/") and ":collision_layer" in value for name, value, _ in s.properties):
                    raise _Unclear
        for file in self.files:
            if file.endswith(".import"):
                for number in re.findall(r"\"physics/layer\": (\d+)", (scenes.project / file[6:]).read_text(encoding="utf-8", errors="replace")):
                    self.put("body", "3D", int(number), file)
        for dimension, number, name in re.findall(r"^(2|3)d_physics/layer_(\d+)=\"([^\"\n]+)\"", (scenes.project / "project.godot").read_text(encoding="utf-8", errors="replace"), re.M):
            self.names[f"{dimension}D{number}"] = name

    def said(self, dimension: str, layers: int) -> str:
        """Layers in words: layer 1 ("World") and 3."""
        found = [f"{n + 1}" + (f" (\"{self.names[f'{dimension}{n + 1}']}\")" if f"{dimension}{n + 1}" in self.names else "") for n in range(32) if layers >> n & 1]
        if len(found) > 6:
            return f"{len(found)} layers"
        return ("layer " if len(found) == 1 else "layers ") + " and ".join(filter(None, (", ".join(found[:-1]), found[-1])))


def _origins(scenes: Scenes, file: str, path: str) -> Iterator[tuple[str, str]]:
    """Where the values of a node come from: this scene first, then the scene that the node was made in, and so on."""
    for _ in range(20):
        yield file, path
        instances = {scenes.path_of(s): s.attributes["instance"] for s in scenes.files.get(file, []) if s.kind == "node" and "instance" in s.attributes}
        above = path
        while above not in instances:
            if above == ".":
                return
            above = posixpath.dirname(above) or "."
        file, path = scenes.external(file, instances[above]), posixpath.relpath(path, above)


def _value(scenes: Scenes, file: str, path: str, name: str) -> str | None:
    for origin, at in _origins(scenes, file, path):
        for s in scenes.files.get(origin, []):
            if s.kind == "node" and scenes.path_of(s) == at and (value := s.value(name)) is not None:
                return value
    return None


def _sets_masks(layers: Layers) -> bool:
    """Whether a script or an animation could give a mask to a node other than its own."""
    for file, text in layers.scripts.items():
        if _MADE in file:
            continue
        for m in re.finditer(r"(\w*)[\"')\]]*\.(?:collision_mask\s*\|?=(?!=)|set_collision_mask)|[\"']collision_mask", text):
            asks = m[1] and re.search(rf"\b{m[1]}\s*(?::\s*|:?=\s*)Physics\w*QueryParameters", text)
            if m[1] != "self" and not asks:
                return True
    return any(":collision_mask" in value for sections in layers.scenes.files.values() for s in sections for name, value, _ in s.properties if name.startswith("tracks/"))


def _listened(scenes: Scenes, layers: Layers) -> Iterator[tuple[str, str, int, str]]:
    """Every signal of a touch that something is connected to: scene, path of the node, line and signal."""
    for file, sections in scenes.files.items():
        for s in sections if file.endswith(".tscn") else ():
            if s.kind == "connection" and s.get("signal") in _SIGNALS:
                yield file, posixpath.normpath(s.get("from")), s.line, s.get("signal")
            elif s.kind == "node" and (script := scenes.script_of(file, s)):
                for text in _with_parents(scenes, layers, script):
                    for m in re.finditer(r"(?<![\w.])(?:self\.)?(?:(\w+)\.connect\(|connect\(\s*&?[\"'](\w+))", text):
                        if (signal := m[1] or m[2]) in _SIGNALS:
                            yield file, scenes.path_of(s), s.line, signal


def _with_parents(scenes: Scenes, layers: Layers, script: str) -> Iterator[str]:
    seen: set[str] = set()
    while script and script not in seen:
        seen.add(script)
        yield layers.scripts.get(script, "")
        script = scenes.scripts.get(script, {}).get("parent", "")


def compare(scenes: Scenes) -> Iterator[dict[str, Any]]:
    layers = Layers(scenes)
    if any(file.endswith(".cs") for file in layers.files):
        return
    try:
        layers.collect()
        clear = not _sets_masks(layers)
    except _Unclear:
        clear = False
    written = [(file, scenes.path_of(s), s) for file, sections in scenes.files.items() if file.endswith(".tscn") for s in sections if s.kind == "node" and s.value("collision_mask") is not None]
    replaced = {origin for file, path, _ in written for origin in list(_origins(scenes, file, path))[1:]}
    done: set[tuple[str, str]] = set()

    def look(file: str, path: str, line: int, signal: str) -> Iterator[dict[str, Any]]:
        node = scenes.tree(file).get(path)
        kind = layers.kind(node.type) if node else ""
        if not node or not kind or node.script == "?" or (file, path) in done:
            return
        dimension = "2D" if "2D" in node.type else "3D"
        parents = scenes.classes.get(node.type, {}).get("parents", [])
        texts = list(_with_parents(scenes, layers, node.script))
        problem = {"code": "scene_never_touches", "severity": "warning", "file": file, "line": line}
        name = file.rpartition("/")[2] if path == "." else path
        if signal and f"RigidBody{dimension}" in parents:
            if signal.startswith("body") and _value(scenes, file, path, "contact_monitor") != "true" and not any("contact_monitor" in text for text in layers.scripts.values()):
                done.add((file, path))
                yield {**problem, "message": f"\"{name}\" never says {signal}: a {node.type} only does so with contact_monitor.", "hint": "Set contact_monitor = true and max_contacts_reported = 4 on it."}
            return
        if not clear or (file, path) in replaced or any("collision_mask" in text for text in texts) or not signal and kind == "body" and not {f"RigidBody{dimension}", f"CharacterBody{dimension}"} & set(parents) or signal and kind != "area":
            return
        try:
            mask = _number(_value(scenes, file, path, "collision_mask") or "1")
        except _Unclear:
            return
        wanted = ("body",) if signal.startswith("body") or kind == "body" else ("area",) if signal else ("body", "area")
        there = 0
        for what in wanted:
            there |= layers.used.get((what, dimension), 0)
        if mask & there or not signal and mask in (0, 1 << 31):  # Only the last layer is a way to say none.
            return
        done.add((file, path))
        things = "bodies" if wanted == ("body",) else "areas" if wanted == ("area",) else "bodies and areas"
        so = f"so {signal} never comes" if signal else "so it touches nothing" if kind == "body" else "so it never finds anything"
        message = f"\"{name}\" looks at {layers.said(dimension, mask)}, but no {things.replace(' and ', ' or ')} are on that, {so}." if mask else f"\"{name}\" has collision_mask = 0, so it looks at no layer, {so.replace('so ', 'and ', 1)}."
        found = [n for n in range(1, 33) if there >> (n - 1) & 1]
        hint = f"The {things} are on {', '.join(f'{layers.said(dimension, 1 << (n - 1))} in {next(layers.places[what, dimension, n] for what in wanted if (what, dimension, n) in layers.places)}' for n in found[:4])}. " if found else f"There are no {things} on any layer in the game. "
        yield {**problem, "message": message, "hint": hint + "A mask is a sum: 1 for layer 1, 2 for layer 2, 4 for layer 3, 8 for layer 4."}

    for file, path, line, signal in _listened(scenes, layers):
        yield from look(file, path, line, signal)
    for file, path, s in written:
        yield from look(file, path, next(n for name, _, n in s.properties if name == "collision_mask"), "")
