"""Finds names in scripts that lead nowhere: nodes that aren't in the scene, input actions and files that don't exist.

The engine only finds out when that line runs. Only names written as plain text are looked at, and whatever a script could
have made while the game runs is not reported.
"""

from __future__ import annotations

import posixpath
import re
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, Any, Iterator

if TYPE_CHECKING:
    from .scenes import Scenes

_TEXT = r'"(?:[^"\\\n]|\\.)*"|\'(?:[^\'\\\n]|\\.)*\''
_TOKEN = re.compile(rf'(?P<skip>#[^\n]*|"""(?:[^\\]|\\.)*?"""|\'\'\'(?:[^\\]|\\.)*?\'\'\')|(?P<node>\$(?:{_TEXT}|%?\w+(?:/%?\w+)*))|(?P<unique>%(?:{_TEXT}|[A-Za-z_]\w*))|(?P<text>[&^r]?(?:{_TEXT}))|(?P<word>[A-Za-z_]\w*)|(?P<sign>[^\s])', re.S)
_ACTIONS = {"is_action": 1, "is_action_pressed": 1, "is_action_just_pressed": 1, "is_action_released": 1, "is_action_just_released": 1, "get_action_strength": 1, "get_action_raw_strength": 1, "action_press": 1, "action_release": 1, "get_axis": 2, "get_vector": 4}
_LOADS = {"load", "load_threaded_request", "change_scene_to_file"}
_BEFORE_A_VALUE = {"", "return", "in", "and", "or", "not", "if", "elif", "else", "while", "await", "is", "as", "match"} | set("=([,:{!<>+-*/|&~;")


@dataclass
class Script:
    nodes: list[tuple[str, int]] = field(default_factory=list)  # Path, line. A unique name begins with %.
    actions: list[tuple[str, int]] = field(default_factory=list)
    texts: set[str] = field(default_factory=set)  # All others: a node may get such a name.
    adds: set[str] = field(default_factory=set)  # Actions that the script itself makes. "?" when the name can't be known.
    functions: set[str] = field(default_factory=set)
    loads: list[tuple[str, int]] = field(default_factory=list)  # Path of a file, line.
    sets: set[str] = field(default_factory=set)  # Properties that it gives a value, of whatever object.
    instantiates: bool = False


def _tokens(text: str) -> Iterator[tuple[str, str, int]]:
    inner = False  # In a class inside the script. That one isn't attached to a node of a scene.
    line, at = 1, 0
    before = ""
    for m in _TOKEN.finditer(text):
        line += text.count("\n", at, m.start())
        at = m.start()
        kind, value = str(m.lastgroup), m[0]
        if m.start() == 0 or text[m.start() - 1] == "\n":
            inner = value == "class"
        if kind == "skip":
            continue
        if kind == "unique" and before not in _BEFORE_A_VALUE:  # The rest of a division, or a text with values filled in.
            yield "sign", "%", line
            kind, value = "text" if value[1] in "\"'" else "word", value[1:]
        if inner and kind in ("node", "unique"):
            kind = "sign"
        yield kind, value, line
        before = value


def _plain(value: str) -> str:
    if value[0] == "$" or value[0] in "&^r" and value[1:2] in ("'", '"'):
        value = value[1:]
    return re.sub(r"\\(.)", r"\1", value[1:-1]) if value[:1] in ("'", '"') else value


def read(text: str) -> Script:
    script = Script()
    tokens = [("", "", 0)] * 3 + list(_tokens(text)) + [("", "", 0)] * 9
    used = set()
    for i in range(3, len(tokens) - 9):
        kind, value, line = tokens[i]
        if kind == "node":
            script.nodes.append((_plain(value), line))
        elif kind == "unique":
            script.nodes.append(("%" + _plain(value[1:]), line))
        elif kind == "word":
            if tokens[i - 1][1] == "func":
                script.functions.add(value)
            elif value in ("instantiate", "duplicate"):
                script.instantiates = True
            elif tokens[i + 1][1] == "=" != tokens[i + 2][1]:
                script.sets.add(value)
            elif tokens[i + 1][1] == "(" and value.startswith("set_"):
                script.sets.add(value[4:])
            elif value in _LOADS and tokens[i + 1][1] == "(" and (value != "load" or tokens[i - 1][1] != "." or tokens[i - 2][1] == "ResourceLoader"):
                if tokens[i + 2][0] == "text" and tokens[i + 3][1] in (",", ")"):
                    script.loads.append((_plain(tokens[i + 2][1]), line))
                    used.add(i + 2)
            elif tokens[i + 1][1] == "(" and (value in _ACTIONS or value in ("get_node", "add_action")):
                own = tokens[i - 1][1] != "." or tokens[i - 2][1] == "self" and tokens[i - 3][1] != "."
                for n in range(_ACTIONS.get(value, 1)):
                    at = i + 2 + 2 * n
                    if tokens[at][0] != "text" or tokens[at + 1][1] not in (",", ")"):  # Something that is put together.
                        if value == "add_action":
                            script.adds.add("?")
                        break
                    name = _plain(tokens[at][1])
                    if value == "add_action":
                        script.adds.add(name)
                    elif value == "get_node":
                        if own:
                            script.nodes.append((name, line))
                            used.add(at)
                    else:
                        script.actions.append((name, line))
        elif kind == "text" and i not in used:
            script.texts.add(_plain(value))
    return script


def _users(scenes: Scenes, facts: dict[str, Any]) -> dict[str, list[tuple[str, str]]]:
    """In which scenes, and on which node, each script is. A script also counts where one that extends it is."""
    found: dict[str, list[tuple[str, str]]] = {}
    for file in scenes.files:
        if file.endswith(".tscn"):
            for path, node in scenes.tree(file).items():
                script, seen = node.script, set()
                while script and script not in seen:
                    seen.add(script)
                    found.setdefault(script, []).append((file, path))
                    script = facts.get(script, {}).get("parent", "")
    return found


def compare(scenes: Scenes, texts: dict[str, Script], actions: list[str], strict: bool) -> Iterator[dict[str, Any]]:
    """With strict also what could be made while the game runs: for comparing before and after a change."""
    from .scenes import near

    def problem(code: str, message: str, file: str, line: int, hint: str) -> dict[str, Any]:
        return {"code": code, "message": message, "severity": "warning", "file": file, "line": line, "hint": hint}

    users = _users(scenes, scenes.scripts)
    unique = {s.get("name") for sections in scenes.files.values() for s in sections if s.kind == "node" and s.value("unique_name_in_owner") == "true"}
    named = set().union(*(s.texts for s in texts.values()))
    if any(s.instantiates for s in texts.values()):  # A scene that is added has the name of its root.
        named |= {s.get("name") for sections in scenes.files.values() for s in sections if s.kind == "node" and "parent" not in s.attributes}
    if strict:
        named = set()
    for file, script in texts.items():
        for path, line in script.nodes:
            places = users.get(file, [])
            if not places or not path or path.startswith("/") or ":" in path:
                continue
            parts = path.split("/")
            if any(p in named or p.lstrip("%") in named for p in parts):
                continue
            if "%" in path:
                name = path[1:]
                if not path.startswith("%") or "/" in path or name in unique or any(n.closed for f, _ in places for n in scenes.tree(f).values()):
                    continue
                there = any(p.rpartition("/")[2] == name for f, _ in places for p in scenes.tree(f))
                yield problem("script_node_missing", f"There is no node with the unique name %{name}.", file, line, f"\"{name}\" is there, but needs unique_name_in_owner = true." if there else scenes.meant(near(name, unique)))
                continue
            if any(scenes.find(scenes.tree(f), posixpath.join(at, path)) is not None for f, at in places):
                continue
            scene, at = places[0]
            below = {posixpath.relpath(p, at): p for p in scenes.tree(scene) if p != at}
            same = [p for p in below if p.rpartition("/")[2] == parts[-1]]
            meant = same[0] if len(same) == 1 else near(path, below)
            yield problem("script_node_missing", f"\"{path}\" leads to no node, seen from {'the root' if at == '.' else at} in {scene}.", file, line, scenes.meant(meant) or "If a script adds it later: get_node_or_null() doesn't give this warning.")
    said = set().union(*(s.texts for s in texts.values()))  # A script that writes the file, or asks whether it exists, names it too.
    files: list[str] = []
    for file, script in texts.items():
        for path, line in script.loads:
            if path.startswith("res://") and path not in said:
                files = files or scenes.all_files()
                if path not in files and not (path.lower() not in map(str.lower, files) and (scenes.project / path[6:]).exists()):
                    yield problem("script_file_missing", f"There is no file {path}.", file, line, scenes.meant(near(path, files)))
    made = set().union(*(s.adds for s in texts.values()))
    own = set().union(*(s.functions for s in texts.values())) & set(_ACTIONS)
    if actions and "?" not in made and not own:
        for file, script in texts.items():
            for name, line in script.actions:
                if name not in made and name not in actions:
                    yield problem("script_action_missing", f"There is no input action \"{name}\".", file, line, scenes.meant(near(name, actions)) or f"To make it: ./bouldercat input <project> {name} --keys Space")


def read_all(project: Path, paths: list[str]) -> dict[str, Script]:
    found = {}
    for path in paths:
        try:
            found[path] = read((project / path[6:]).read_text(encoding="utf-8-sig"))
        except (OSError, UnicodeDecodeError):
            pass  # The engine reports it.
    return found
