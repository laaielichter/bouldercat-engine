"""Gives a function, variable, signal, constant or enum of a script another name, everywhere it is used: all changes or none.

What is certain changes first: the script itself, the scripts that extend it, and scenes. Then the compiler of the engine looks
at a copy of the project. It names the class behind every `x.name` that leads nowhere now, so nobody has to guess it. Whatever
the compiler can't know either is left as it is and named as a doubt, unless nothing else has that name.
"""

from __future__ import annotations

import os
import posixpath
import re
import shutil
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Iterator

from . import api, csharp
from .move import _BINARY, _COMPRESSED, _inside
from .project import Game, ensure_imported, output_folder
from .result import EXIT_USAGE, Result, Stop
from .scenes import Scenes, Section, _walk, near, parse
from .scripts import _TOKEN, _plain

_KINDS = {"func": "function", "var": "variable", "signal": "signal", "const": "constant", "enum": "enum"}
_WORDS = set("and as assert await break breakpoint class class_name const continue elif else enum extends false for func if in is match namespace not null or pass preload return self signal static super trait true var void when while yield PI TAU INF NAN".split())
# Functions that take the name of something as a text, with the number of that argument. The second list is about another object.
_OF_ITSELF = {
    **dict.fromkeys(("call", "call_deferred", "callv", "has_method", "rpc", "emit_signal", "has_signal", "connect", "disconnect", "is_connected", "get_signal_connection_list", "get", "set", "set_deferred", "get_indexed"), 0),
    **dict.fromkeys(("set_indexed", "propagate_call", "get_method_argument_count", "call_thread_safe", "set_thread_safe", "call_deferred_thread_group", "set_deferred_thread_group"), 0), "rpc_id": 1,
}
_OF_ANOTHER = {"Callable": 1, "Signal": 1, "tween_property": 1, "call_group": 1, "set_group": 1, "call_group_flags": 2, "set_group_flags": 2}
_OF_A_DICTIONARY = {"get", "set"}  # Those have a function of that name too, with a key that is something else.
# What the compiler says instead for var x := foe.life and const X = Foe.LIMIT. It said nothing before, so the name is ours.
_BECAUSE = re.compile(r"^(?:Parse Error: )?(?:Cannot infer the type of|Assigned value for constant)")
_TYPE = re.compile(r'(?:inferred type|in base|in class) "?([^"\s]+?)"?(?: \(but |\.?$)')


@dataclass(eq=False)
class Place:
    start: int
    end: int
    line: int
    kind: str  # declared, own, inner (bare in a class inside the script), member (after a dot), text, same (a text that only looks the same)
    call: str = ""  # For a text: the function that it is given to.
    itself: bool = False  # That function belongs to the script itself.
    begin: int = 0  # The line where the statement begins, because that is the line the compiler gives.


def _read(text: str, name: str) -> list[Place]:
    """Every place in a script where this name stands, except in comments."""
    tokens = [("", "", 0, 0, 0)] * 4
    line, at = 1, 0
    for m in _TOKEN.finditer(text):
        line += text.count("\n", at, m.start())
        at = m.start()
        if m.lastgroup != "skip":
            tokens.append((str(m.lastgroup), m[0], m.start(), m.end(), line))
    tokens += [("", "", len(text), len(text), line)] * 3
    places: list[Place] = []
    opened: list[tuple[str, str, bool, int]] = []  # Sign, the word before it, whether that is a function of the script itself, commas.
    block: list[Place] = []  # From one line without a tab in front to the next: a function, a variable, a class.
    head = ""
    local = False
    begin, declares = 1, 0

    def close() -> None:
        # A variable of the function hides the one of the script, except after self.
        places.extend(p for p in block if not (local and p.kind == "own" and not p.itself))
        block.clear()

    for i in range(4, len(tokens) - 3):
        kind, value, start, end, line = tokens[i]
        before = tokens[i - 1][1]
        if line != tokens[i - 1][4] and not opened and not text[:start].rstrip(" \t").endswith(("\\\n", "\\\r\n")):
            begin = line
        if (start == 0 or text[start - 1] == "\n") and not opened:
            close()
            head, local = "", False
        if not head and (value in _KINDS or value == "class"):
            head, declares = value, i + 1
        if value in ("(", "[", "{"):
            own = tokens[i - 2][1] != "." or tokens[i - 3][1] in ("self", "super") and tokens[i - 4][1] != "."
            word = before if tokens[i - 1][0] == "word" else ""
            if value == "(" and word in _OF_ANOTHER and _OF_ANOTHER[word] == 1 and tokens[i + 1][1] == "self" and tokens[i + 2][1] == ",":
                own = True
            elif word in _OF_ANOTHER:
                own = False
            if value == "(" and (word == "func" or tokens[i - 2][1] in ("func", "signal") or word == "set" and head == "var" and own):
                word = "func"  # What follows are the names of what it is given.
            opened.append((value, word, own, 0))
        elif value in (")", "]", "}") and opened:
            opened.pop()
        elif value == "," and opened:
            opened[-1] = (*opened[-1][:3], opened[-1][3] + 1)
        elif kind == "text":
            plain = _plain(value)
            if plain == name or plain.startswith(name + ":"):
                sign, call, own, number = opened[-1] if opened else ("", "", False, 0)
                known = sign == "(" and (_OF_ITSELF.get(call) == number or _OF_ANOTHER.get(call) == number)
                inside = start + value.index(name)
                block.append(Place(inside, inside + len(name), line, "text" if known else "same", call, own, begin))
        elif kind == "word" and value == name and before != "@":
            place = Place(start, end, line, "inner" if head == "class" else "own", begin=begin)
            block.append(place)
            if before == ".":
                place.itself = tokens[i - 2][1] in ("self", "super") and tokens[i - 3][1] != "."
                place.kind = place.kind if place.itself else "member"
            elif i == declares and head != "class":
                place.kind = "declared"
            elif before in ("var", "const", "for") or opened and opened[-1][1] == "func" and before in ("(", ","):
                local = True
            elif before in ("func", "signal", "enum", "class"):
                block.pop()  # The name of a lambda, or something of a class inside the script.
            elif opened and opened[-1][0] == "{" and before in ("{", ",") and tokens[i + 1][1] == "=":
                place.kind = "same"  # A key of a dictionary.
    close()
    return places


@dataclass
class Code:
    """A script, as far as its text tells."""

    text: str
    name: str = ""  # Its class_name.
    base: str = ""  # What it extends: a path, or a class of the engine.
    members: dict[str, tuple[str, int]] = None  # type: ignore[assignment]  # Name: kind and line.
    in_csharp: bool = False


_CLASS = re.compile(r"^(?:@\w+(?:\([^)\n]*\))?\s*)*class_name\s+(\w+)", re.M)
_EXTENDS = re.compile(r"^(?:class_name\s+\w+\s+)?extends\s+(?:[\"']([^\"'\n]+)[\"']|(\w+))\s*(?=$|#)", re.M)
_MEMBER = re.compile(r"^(?:@\w+(?:\([^\n]*?\))?[ \t]+)*(?:static[ \t]+)?(func|var|signal|const|enum)[ \t]+(\w+)", re.M)


def _codes(project: Path, in_csharp: bool = False) -> dict[str, Code]:
    codes = {}
    for path in _walk(project):
        if path.suffix == ".gd":
            try:
                text = path.read_bytes().decode("utf-8")
            except UnicodeDecodeError:
                continue
            named, base = _CLASS.search(text), _EXTENDS.search(text)
            members = {m[2]: (m[1], text.count("\n", 0, m.start(2)) + 1) for m in _MEMBER.finditer(text)}
            codes["res://" + path.relative_to(project).as_posix()] = Code(text, named[1] if named else "", (base[1] or base[2]) if base else "RefCounted", members)
        elif path.suffix == ".cs" and in_csharp:
            text = path.read_text(encoding="utf-8-sig", errors="replace")
            codes["res://" + path.relative_to(project).as_posix()] = Code(text, *csharp.of_class(text), {name: (kind, line) for kind, name, line, _, _ in csharp.members(text)}, True)
    names = {code.name: file for file, code in codes.items() if code.name}
    for file, code in codes.items():
        if code.base.startswith("uid://"):
            code.base = next((f for f in codes if (uid := project / (f[6:] + ".uid")).is_file() and uid.read_text(encoding="utf-8").strip() == code.base), "?")
        elif code.base.endswith(".gd") and "://" not in code.base:
            code.base = "res:/" + posixpath.normpath(posixpath.join(posixpath.dirname(file[5:]), code.base))
        else:
            code.base = names.get(code.base, code.base)
    return codes


class Renaming:
    def __init__(self, project: Path, engine: str, file: str, old: str, new: str):
        self.project, self.old, self.new = project, old, new
        self.codes = _codes(project)
        self.classes = api.load(engine)
        self.root = self._root(file)
        self.kind = self.codes[self.root].members[old][0]
        self.family = {f for f in self.codes if self.root in self._chain(f)}
        self.family_names = self.family | {self.codes[f].name for f in self.family} - {""}
        # What an object can be called when it could still be one of ours.
        self.above = {n for f in self._chain(self.root)[1:] for n in (f, self.codes[f].name if f in self.codes else f) if n} | {"Variant"}
        self.above |= set(self._engine_classes(self.above))
        others = {f for f, code in self.codes.items() if f not in self.family and (old in code.members or re.search(rf"^[ \t]+(?:static[ \t]+)?(?:func|var|signal|const|enum)[ \t]+{old}\b", code.text, re.M) and "\nclass " in "\n" + code.text)}
        self.others = sorted(others) + [name for name, about in self.classes.items() if not name.startswith("@") and any(i["name"] == old for i in about["items"])]
        self.places = {f: _read(code.text, old) for f, code in self.codes.items()}
        self.ours: dict[str, set[Place]] = {f: set() for f in self.codes}
        self.doubts: list[tuple[str, int, str]] = []
        self.left: list[tuple[str, int]] = []
        self.not_read: list[str] = []
        self.files: dict[str, str] = {}  # Of scenes and resources: the new text.
        self.lines: dict[str, set[int]] = {}

    def _chain(self, file: str) -> list[str]:
        """A script, what it extends, and so on up to a class of the engine."""
        chain = [file]
        while chain[-1] in self.codes and self.codes[chain[-1]].base not in chain:
            chain.append(self.codes[chain[-1]].base)
        return chain

    def _engine_classes(self, names: Any) -> Iterator[str]:
        for name in names:
            while name in self.classes:
                yield name
                name = self.classes[name]["inherits"]

    def _root(self, file: str) -> str:
        """The script that has the name first. Those that extend it and have it too, change along."""
        chain = self._chain(file)
        found = [f for f in chain if f in self.codes and self.old in self.codes[f].members]
        natives = list(self._engine_classes(chain[-1:]))
        owner = next((c for c in natives if any(i["name"] == self.old for i in self.classes[c]["items"])), "")
        if owner:
            raise Stop("name_of_the_engine", f"{self.old} belongs to {owner}, a class of the engine. The engine wouldn't find it under another name.", "Nothing was changed.", EXIT_USAGE)
        if not found:
            names = [n for f in chain if f in self.codes for n in self.codes[f].members]
            meant = near(self.old, names)
            raise Stop("name_not_found", f"{file} has no function, variable, signal, constant or enum called {self.old}.", Scenes.meant(meant) or (f"It has: {', '.join(names[:40])}." if names else ""), EXIT_USAGE)
        root = found[-1]
        if not re.fullmatch(r"[A-Za-z_]\w*", self.new) or self.new in _WORDS:
            raise Stop("usage", f"'{self.new}' can't be a name in a script.", "Letters, digits and _, and not a word of GDScript itself.", EXIT_USAGE)
        taken = next((c for c in [*natives, "@GlobalScope", "@GDScript"] if any(i["name"] == self.new and i["kind"] != "annotations" for i in self.classes.get(c, {"items": []})["items"])), "")
        taken = taken or next((c for c in (self.new,) if c in self.classes or any(code.name == c for code in self.codes.values())), "")
        if taken:
            raise Stop("name_taken", f"{self.new} is a name of {taken} already." if taken != self.new else f"There is a class {self.new} already.", "Nothing was changed. Choose another name.", EXIT_USAGE)
        for f in self.codes:
            if root in self._chain(f):
                for place in _read(self.codes[f].text, self.new):
                    if place.kind in ("own", "declared"):
                        raise Stop("name_taken", f"{f} uses the name {self.new} already, on line {place.line}.", "Nothing was changed. Choose another name.", EXIT_USAGE)
        return root

    def _doubt(self, file: str, line: int, text: str) -> None:
        if (file, line, text.strip()) not in self.doubts:
            self.doubts.append((file, line, text.strip()))

    def _line(self, file: str, line: int) -> str:
        return self.codes[file].text.split("\n")[line - 1]

    # ----------------------------------------------------------------------------------------------------------------------
    # Scripts

    def certain(self) -> None:
        for file, places in self.places.items():
            for p in places:
                if file in self.family and (p.kind in ("declared", "own") or p.kind == "text" and p.itself) or p.kind == "text" and not self.others and p.call not in _OF_A_DICTIONARY:
                    self.ours[file].add(p)
                elif p.kind == "text":
                    self._doubt(file, p.line, self._line(file, p.line))
                elif p.kind == "same":
                    self.left.append((file, p.line))

    def text_of(self, file: str) -> str:
        """The script as it becomes."""
        text = self.codes[file].text
        for p in sorted(self.ours[file], key=lambda p: -p.start):
            text = text[:p.start] + self.new + text[p.end:]
        names = "|".join(map(re.escape, self.family_names))
        return re.sub(rf"(##[^\n]*?\[(?:method|member|signal|constant|enum) )((?:{names})\.)?{self.old}\]", lambda m: f"{m[1]}{m[2] or ''}{self.new}]" if m[2] or file in self.family else m[0], text)

    def ask(self, engine: str, timeout: float) -> list[dict[str, Any]]:
        """Lets the compiler look at a copy, until it has nothing left that is ours. Gives the mistakes that are new."""
        copy = output_folder(self.project) / f"rename_{os.getpid()}"
        shutil.rmtree(copy, ignore_errors=True)
        try:
            self._copy(copy)
            judged: set[Place] = set()
            while True:
                problems = self._compile(engine, copy, {f: self.text_of(f) for f in self.codes}, timeout)
                if not self._judge(problems, judged):
                    break
            problems = self._untangle(problems, lambda: self._compile(engine, copy, {f: self.text_of(f) for f in self.codes}, timeout))
            wrong = [p for p in problems if p["code"] == "script_error" and p.get("file") in self.codes]
            if wrong:
                before = {(p["message"], p.get("file"), p.get("line")) for p in self._compile(engine, copy, {f: code.text for f, code in self.codes.items()}, timeout)}
                old = next((p for p in wrong if (p["message"], p["file"], p.get("line")) in before and self.places[p["file"]]), None)
                if old:
                    raise Stop("rename_failed", f"{old['file']} uses {self.old} and has a mistake of its own on line {old.get('line', 0)}: {old['message'].removeprefix('Parse Error: ')} The compiler doesn't tell about the rest of that script.", "Nothing was changed. Repair that first: ./bouldercat check", 1)
                wrong = [p for p in wrong if (p["message"], p["file"], p.get("line")) not in before]
            return wrong
        finally:
            shutil.rmtree(copy, ignore_errors=True)

    def _copy(self, copy: Path) -> None:
        def bring(source: Path, target: Path) -> None:
            target.parent.mkdir(parents=True, exist_ok=True)
            try:
                os.link(source, target)  # The same file under another name: no time and no room.
            except OSError:
                shutil.copyfile(source, target)

        for path in _walk(self.project):
            if path.suffix != ".gd" and path.name != "project.godot":
                bring(path, copy / path.relative_to(self.project))
        cache = self.project / ".godot"
        for path in cache.iterdir():
            if path.is_file():  # The engine can write in these, so not the same file.
                target = copy / ".godot" / path.name
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, target)
        for path in (cache / "imported").glob("*"):
            bring(path, copy / ".godot" / "imported" / path.name)
        settings = re.sub(r"^gdscript/warnings/.*\n", "", (self.project / "project.godot").read_text(encoding="utf-8"), flags=re.M)
        loud = "".join(f"gdscript/warnings/{name}\n" for name in ("enable=true", "unsafe_method_access=1", "unsafe_property_access=1", "directory_rules={}"))
        (copy / "project.godot").write_text(f"{settings}\n[debug]\n\n{loud}", encoding="utf-8")

    def _compile(self, engine: str, copy: Path, texts: dict[str, str], timeout: float) -> list[dict[str, Any]]:
        for file, text in texts.items():
            path = copy / file[6:]
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(re.sub(r"unsafe_(?:method|property)_access", "unused_variable", text).encode("utf-8"))
        tried = Result("rename")
        Game(engine, copy, {"mode": "check", "only": ["gd"]}, tried).finish(timeout)
        stopped = next((p for p in tried.problems if p["code"] in ("timeout", "engine_stopped", "harness_failed")), None)
        if stopped:
            raise Stop(stopped["code"], stopped["message"], "Nothing was changed. " + stopped.get("hint", ""), 1)
        return tried.problems

    def _judge(self, problems: list[dict[str, Any]], judged: set[Place]) -> bool:
        """Goes through what leads nowhere now. True when that gave something new to change."""
        found: dict[Place, tuple[str, set[bool | None]]] = {}
        for problem in problems:
            file, line, message = problem.get("file", ""), problem.get("line", 0), problem["message"]
            if file not in self.codes or not re.search(rf'"{self.old}(?:\(\))?"', message) and not _BECAUSE.search(message):
                continue
            named = None if _BECAUSE.search(message) else _TYPE.search(message)
            type = named[1] if named else ""
            ours: bool | None = True if type in self.family_names or not type else (None if self.others else True) if type in self.above else False
            here = [p for p in self.places[file] if p.kind in ("member", "inner") and p not in judged]
            for p in [p for p in here if p.line == line] or [p for p in here if p.begin <= line <= p.line]:
                found.setdefault(p, (file, set()))[1].add(ours)
        more = False
        for place, (file, answers) in found.items():
            judged.add(place)
            if answers == {True}:
                self.ours[file].add(place)
                more = True
            elif answers != {False}:
                self._doubt(file, place.line, self._line(file, place.line))
        return more

    def _untangle(self, problems: list[dict[str, Any]], compile: Callable[[], list[dict[str, Any]]]) -> list[dict[str, Any]]:
        """On a line such as foe.hurt(coin.hurt()) the compiler names both classes, not which is which. So each is tried."""
        def astray(problems: list[dict[str, Any]], name: str, ours: bool) -> set[tuple[str, int]]:
            return {(p.get("file", ""), p.get("line", 0)) for p in problems if re.search(rf'"{name}(?:\(\))?"', p["message"]) and (found := _TYPE.search(p["message"])) and (found[1] in self.family_names) == ours}

        tangled = {}
        for file, line in astray(problems, self.new, False) if self.others else ():
            places = sorted((p for p in self.ours.get(file, ()) if p.kind == "member" and p.begin <= line <= p.line), key=lambda p: p.start)
            if places:
                tangled[file, line] = places
        for n in range(max((len(places) for places in tangled.values()), default=0)):
            for (file, _), places in tangled.items():
                self.ours[file] = self.ours[file] - {*places[n:n + 1]}
            problems = compile()
            wrong = astray(problems, self.new, False) | astray(problems, self.old, True)
            for (file, line), places in [*tangled.items()]:
                if (file, line) not in wrong:
                    del tangled[file, line]
                else:
                    self.ours[file] |= {*places}
        for (file, _), places in tangled.items():
            self.ours[file] -= {*places}
            for p in places:
                self._doubt(file, p.line, self._line(file, p.line))
        return compile() if tangled else problems

    # ----------------------------------------------------------------------------------------------------------------------
    # Scenes, resources and the rest

    def scenes(self) -> None:
        scenes = Scenes(self.project)
        word = re.compile(rf"\b{self.old}\b")
        for path in _walk(self.project):
            file = "res://" + path.relative_to(self.project).as_posix()
            if file in scenes.files:
                raw = path.read_bytes().decode("utf-8")
                if word.search(raw):
                    self._scene(scenes, file, raw)
            elif path.suffix in (".talk", ".quests", ".cs"):
                for number, line in enumerate(path.read_text(encoding="utf-8", errors="replace").split("\n"), 1):
                    if word.search(line):
                        self._doubt(file, number, line)
            elif path.suffix in (".scn", ".res"):
                data = path.read_bytes()
                if data[:4] == _BINARY and re.search(rb"\b" + self.old.encode() + rb"\b", data):
                    self._doubt(file, 0, "it is in a file that isn't text")
                elif data[:4] == _COMPRESSED and path.suffix == ".scn":
                    self.not_read.append(file)

    def _scene(self, scenes: Scenes, file: str, raw: str) -> None:
        edits: list[int] = []
        tree = scenes.tree(file) if file.endswith(".tscn") else {}
        skip = 1 if raw.startswith("\ufeff") else 0
        sections = parse(raw[skip:])
        header = sections[0] if sections else Section("", 0, {})
        # What the paths in an animation begin at.
        roots = [posixpath.normpath(posixpath.join(scenes.path_of(s), _node_path(s.value(name)) or "..")) for s in sections if s.kind == "node" for type, name in (("AnimationPlayer", "root_node"), ("AnimationTree", "root_node"), ("MultiplayerSynchronizer", "root_path")) if s.get("type") == type]

        def place(start: int, end: int, pattern: str) -> int:
            found = re.compile(pattern).search(raw, start + skip, end + skip)
            return found.start(1) if found else -1

        def decide(at: int, ours: bool | None) -> None:
            if at >= 0 and ours:
                edits.append(at)
            elif at >= 0 and ours is None:
                number = raw.count("\n", 0, at) + 1
                self._doubt(file, number, raw.split("\n")[number - 1][:200])

        def node(path: str) -> bool | None:
            found = scenes.find(tree, path)
            return False if found is None else None if found.script == "?" or found.closed and not found.script else found.script in self.family

        def in_animation(path: str) -> bool | None:
            answers = {node(posixpath.join(root, path)) for root in roots} or {None}
            return True if True in answers else (None if self.others else True) if None in answers else False

        for s in sections:
            if s.kind == "connection":
                for name, end, kind in (("method", "to", "func"), ("signal", "from", "signal")):
                    if s.get(name) == self.old and self.kind == kind:
                        decide(place(*s.places[name], rf'"({self.old})"'), node(s.get(end)))
                continue
            script: Any = None
            if s.kind == "node":
                script = node(scenes.path_of(s))
            elif s.kind in ("resource", "sub_resource"):
                script = scenes.script_of(file, s) in self.family
            if self.kind == "var" and "node_paths" in s.places:  # Variables that hold a node are listed in the header too.
                decide(place(*s.places["node_paths"], rf'"({self.old})"'), script)
            for name, value, _ in s.properties:
                start, end = s.places_of_values[name]
                track = re.fullmatch(r"(tracks|properties)/(\d+)/(path|keys)", name)
                if name == self.old and self.kind == "var":
                    decide(place(start, end, rf'"?({self.old})'), script)
                elif track and track[3] == "path" and self.kind == "var" and (m := re.match(rf'NodePath\("([^":]*):{self.old}[":]', value)):
                    decide(place(start, end, rf':({self.old})[":]'), in_animation(m[1] or "."))
                elif track and track[3] == "keys" and self.kind == "func":
                    pattern = rf'"method": &?"({self.old})"'
                    whose = in_animation(_node_path(s.value(f"tracks/{track[2]}/path")) or ".") if re.search(pattern, value) else False
                    for m in re.compile(pattern).finditer(raw, start + skip, end + skip):
                        decide(m.start(1), whose)
                elif name == "script/source" and re.search(rf"\b{self.old}\b", value):
                    decide(start + skip, None)
        if edits:
            self.lines[file] = {raw.count("\n", 0, at) + 1 for at in edits}
            for at in sorted(edits, reverse=True):
                raw = raw[:at] + self.new + raw[at + len(self.old):]
            self.files[file] = raw


def _node_path(value: str | None) -> str:
    found = re.match(r'NodePath\("([^":]*)', value or "")
    return found[1] if found else ""


def rename(result: Result, engine: str, project: Path, source: str, old: str, new: str, *, dry_run: bool, timeout: float) -> None:
    path = _inside(project, source)
    if path.suffix == ".cs" and path.is_file():
        raise Stop("usage", "rename knows GDScript, and this is C#.", "Change the name yourself. Then check names every place that still has the old one: the compiler does so for scripts, and check itself for scenes.", EXIT_USAGE)
    if path.suffix != ".gd" or not path.is_file():
        scripts = [p.relative_to(project).as_posix() for p in _walk(project) if p.suffix == ".gd"]
        raise Stop("file_not_found", f"There is no script {source} in this project.", Scenes.meant(near(source, scripts)) or "Give the script that has the name, such as actors/player.gd.", EXIT_USAGE)
    if old == new:
        raise Stop("usage", "That is its name already.", exit_code=EXIT_USAGE)
    renaming = Renaming(project, engine, "res://" + path.relative_to(project).as_posix(), old, new)
    ensure_imported(engine, project, timeout)
    renaming.certain()
    renaming.scenes()
    wrong = renaming.ask(engine, timeout)
    if wrong:
        result.problem("rename_failed", f"With {new} instead of {old} the compiler finds {len(wrong)} new mistake{'s' if len(wrong) > 1 else ''}, so nothing was changed.", file=wrong[0]["file"], line=wrong[0].get("line", 0), hint="The mistakes are those that follow. Mostly the new name means something else there.")
        for p in wrong[:20]:
            result.problem("script_error", p["message"], file=p["file"], line=p.get("line", 0), hint=p.get("hint", ""))
        return
    texts = dict(renaming.files)
    lines = {file: sorted(numbers) for file, numbers in renaming.lines.items()}
    for file, code in renaming.codes.items():
        text = renaming.text_of(file)
        if text != code.text:
            texts[file] = text
            lines[file] = [n for n, (a, b) in enumerate(zip(code.text.split("\n"), text.split("\n")), 1) if a != b]
    result.data.update({"script": renaming.root, "kind": _KINDS[renaming.kind], "from": old, "to": new, "dry_run": dry_run, "changed": [{"file": f, "lines": lines[f]} for f in sorted(texts)]})
    if renaming.left:
        result.data["same_text"] = [f"{file}:{line}" for file, line in renaming.left[:40]]
    if renaming.not_read:
        result.data["not_read"] = renaming.not_read
    why = f", and {renaming.others[0]} has something with that name too" if renaming.others else ""
    for file, line, text in renaming.doubts[:40]:
        result.problem("rename_unsure", f"This could be the same {old}: {text}", file=file, line=line, hint=f"It was left as it is, because the type isn't known there{why}. Look at it yourself.", severity="warning")
    if dry_run:
        result.next.append("Nothing was changed yet. Do it without --dry-run.")
        return
    halves = []
    for file, text in texts.items():
        half = project / f"{file[6:]}.{os.getpid()}"
        half.write_bytes(text.encode("utf-8"))
        halves.append((half, project / file[6:]))
    for half, whole in halves:
        os.replace(half, whole)
    result.next += [f'./bouldercat check "{project}"', f'./bouldercat test "{project}"']
