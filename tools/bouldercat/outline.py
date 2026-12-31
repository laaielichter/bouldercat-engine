"""A whole game in few words, and where something is made and who uses it. For whoever has to work in a game that somebody else made.
Needs no engine."""

from __future__ import annotations

import posixpath
import re
from collections import Counter
from pathlib import Path
from typing import Any, Iterator

from . import csharp, edit
from .rename import _MEMBER, Code, _codes, _read
from .result import Result, Stop
from .scenes import Scenes, near, plain_text
from .scripts import read
from .unused import Leads

_MOST = 60  # Places in one answer.
_KIND = {"func": "function", "var": "variable", "signal": "signal", "const": "constant", "enum": "enum"}
_INNER = re.compile(r"^class[ \t]+(\w+)(?:[ \t]+extends[ \t]+([\w.\"'/:]+))?", re.M)
_INSIDE = re.compile(r"^([ \t]+)(?:@\w+(?:\((?:[^()\n\"']|\"(?:[^\"\\\n]|\\.)*\"|'(?:[^'\\\n]|\\.)*'|\([^()\n]*\))*\))?[ \t]+)*(?:static[ \t]+)?(func|var|signal|const|enum)[ \t]+(\w+)", re.M)


def _until(text: str, start: int, ends: str) -> str:
    """The text from here to one of these signs, outside brackets and texts, on one line."""
    depth, i, quote = 0, start, ""
    while i < len(text):
        c = text[i]
        if quote:
            i += c == "\\"
            quote = "" if c == quote else quote
        elif c in "\"'":
            quote = c
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif depth <= 0 and (c in ends or c in "\n#"):
            break
        i += 1
    return re.sub(r"(?<=[(\[{]) | (?=[)\]}])", "", re.sub(r"\s+", " ", re.sub(r"[ \t]*#[^\n]*", "", text[start:i]))).strip()


def _about(lines: list[str], line: int) -> str:
    """The first sentence of the comment above a line, which counts from 1."""
    found: list[str] = []
    at = line - 2
    while at >= 0 and (lines[at].startswith("#") or not found and lines[at].startswith("@")):
        if lines[at].startswith("#"):
            found.insert(0, lines[at].lstrip("# \t").rstrip())
        at -= 1
    return _first(" ".join(found))


def _first(text: str) -> str:
    text = re.split(r"(?<=[.!?])\s", re.sub(r"\s*\[/?\w+\]\s*", " ", text).strip(), maxsplit=1)[0]
    return text if len(text) <= 160 else text[:157].rsplit(" ", 1)[0] + "..."


def _head(code: Code) -> str:
    """What the comment of the script itself says."""
    found: list[str] = []
    if code.in_csharp:
        return ""
    for text in code.text.split("\n"):
        if text.startswith("##"):
            found.append(text.lstrip("# \t"))
        elif found or text.strip() and not text.startswith(("extends", "class_name", "@", "#")):
            break
    return _first(" ".join(found))


def _members(code: Code) -> Iterator[tuple[str, str, int, str, str]]:
    """Of a script: kind, name, line, how it is written, and what the comment above it says. An exported variable has the kind export."""
    if code.in_csharp:
        yield from csharp.members(code.text)
        return
    lines = code.text.split("\n")
    for m in _MEMBER.finditer(code.text):
        line = code.text.count("\n", 0, m.start(2)) + 1
        kind = m[1]
        if kind == "var" and ("@export" in m[0] or line > 1 and lines[line - 2].startswith("@export")):
            kind = "export"
        written = _until(code.text, m.start(2), ":" if kind == "func" else "")
        if kind == "func" and "->" not in written:
            written = _until(code.text, m.start(2), ":")
        if kind in ("var", "export"):  # Without the setter that can follow.
            written = re.sub(r"\s*:$", "", written)
        yield kind, m[2], line, written if len(written) <= 140 else written[:137] + "...", _about(lines, line)


def _is(code: Code, base: str) -> str:
    return " ".join(part for part in (code.name, f"extends {base}" if base else "") if part)


def _path(project: Path, given: str) -> str:
    """The res:// path of a file that somebody names, or nothing."""
    short = given.replace("\\", "/").removeprefix("res://").removeprefix("./")
    return "res://" + short if short and (project / short).is_file() else ""


def _node(path: str) -> str:
    return "the root" if path == "." else path


def _of_somebody_else(file: str) -> bool:
    return file.startswith("res://addons/")


def _settings(scenes: Scenes) -> dict[str, dict[str, str]]:
    """The sections of project.godot."""
    found: dict[str, dict[str, str]] = {}
    section = ""
    for line in (scenes.project / "project.godot").read_text(encoding="utf-8", errors="replace").split("\n"):
        if re.fullmatch(r"\[\w+\]\s*", line):
            section = line.strip("[] \t\r")
        elif m := re.match(r'([\w/.\-]+|"[^"]+")=(.*)', line):
            found.setdefault(section, {})[m[1].strip('"')] = m[2].strip()
    return found


def _autoloads(settings: dict[str, dict[str, str]]) -> dict[str, str]:
    return {name: plain_text(value).lstrip("*") for name, value in settings.get("autoload", {}).items()}


def _scene_line(scenes: Scenes, file: str) -> str:
    sections = [s for s in scenes.files[file] if s.kind == "node"]
    tree = scenes.tree(file)
    root = tree.get(".")
    others = Counter(scenes.external(file, s.attributes["instance"]) for s in sections if "instance" in s.attributes)
    scripts = Counter(scenes.script_of(file, s) for s in sections if s.value("script"))
    parts = [f"{root.type if root and root.type else '?'}, {len(sections)} node{'s' * (len(sections) != 1)}"]
    if scripts:
        parts.append("scripts " + ", ".join(f[6:] for f in scripts))
    if others:
        parts.append("uses " + ", ".join(f"{f[6:]}{f' x{n}' if n > 1 else ''}" for f, n in others.most_common()))
    return "; ".join(parts)


def _all(result: Result, scenes: Scenes, codes: dict[str, Code]) -> None:
    settings = _settings(scenes)
    application = settings.get("application", {})
    data = result.data
    data["name"] = plain_text(application.get("config/name", '""'))
    data["main_scene"] = edit.main_scene(scenes.project)
    if autoloads := _autoloads(settings):
        data["autoloads"] = autoloads
    if actions := [name for name in settings.get("input", {}) if not name.startswith("ui_")]:
        data["input"] = actions
    data["scripts"] = {}
    names = {file: code.name or file for file, code in codes.items()}
    for file, code in sorted(codes.items()):
        if _of_somebody_else(file) or posixpath.basename(file).startswith("test_"):
            continue
        told: dict[str, Any] = {"is": _is(code, names.get(code.base, code.base))}
        if head := _head(code):
            told["about"] = head
        members = list(_members(code))
        for label, kind in (("signals", "signal"), ("enums", "enum"), ("exports", "export"), ("functions", "func")):
            if found := [written.removesuffix(" -> void") for k, name, _, written, _ in members if k == kind and not name.startswith("_")]:
                told[label] = found
        told["lines"] = code.text.count("\n") + 1
        data["scripts"][file] = told
    data["scenes"] = {file: _scene_line(scenes, file) for file in sorted(scenes.files) if file.endswith(".tscn") and not _of_somebody_else(file)}
    if tests := [f for f in sorted(codes) if posixpath.basename(f).startswith("test_") and not _of_somebody_else(f)]:
        data["tests"] = tests
    rest = Counter(posixpath.splitext(f)[1] for f in scenes.all_files() if not _of_somebody_else(f))
    for known in (".gd", ".cs", ".csproj", ".sln", ".tscn", ".godot", ".import", ".uid", ".md", ""):
        rest.pop(known, None)
    if rest:
        data["other_files"] = dict(rest.most_common(12))
    addons = Counter(f.split("/")[3] for f in codes if _of_somebody_else(f) and f.count("/") > 3)
    if addons:
        data["addons"] = {name: f"{n} scripts" for name, n in addons.items()}
    result.next.append("./bouldercat outline <project> <script>: every function with its line, and who uses the script")
    result.next.append("./bouldercat find <project> <name>: where a function, signal, node, action or file is made, and who uses it")


def _one(result: Result, scenes: Scenes, codes: dict[str, Code], file: str) -> None:
    data = result.data
    data["file"] = file
    if file in codes:
        code = codes[file]
        data["is"] = _is(code, codes[code.base].name or code.base if code.base in codes else code.base)
        if head := _head(code):
            data["about"] = head
        for label, kind in (("signals", "signal"), ("enums", "enum"), ("constants", "const"), ("exports", "export"), ("variables", "var"), ("functions", "func")):
            if found := [f"{line}: {written}{f'  # {about}' if about else ''}" for k, _, line, written, about in _members(code) if k == kind]:
                data[label] = found
        inner = [] if code.in_csharp else list(_INNER.finditer(code.text))
        if inner:
            data["classes"] = [f"{code.text.count(chr(10), 0, m.start()) + 1}: {m[1]}{f' extends {m[2]}' if m[2] else ''}" for m in inner]
        data["on_nodes"] = [f"{f[6:]}: {_node(path)}" for f in sorted(scenes.files) if f.endswith(".tscn") for path, node in scenes.tree(f).items() if node.script == file][:_MOST]
        extended = [f for f, other in codes.items() if other.base == file]
        if extended:
            data["extended_by"] = extended
    elif file.endswith(".tscn"):
        edit.tree(result, scenes.project, file)
    leads = Leads(scenes.project)
    data["used_by"] = sorted(f for f in leads.files if f != file and file in leads.from_file(f))
    autoload = [name for name, path in _autoloads(_settings(scenes)).items() if path == file]
    if autoload:
        data["autoload"] = autoload[0]
    if not data["used_by"]:
        result.next.append("Nothing leads to it. ./bouldercat check --unused looks further, also at paths that a script puts together.")


def outline(result: Result, project: Path, given: str) -> None:
    scenes, codes = Scenes(project), _codes(project, True)
    if not given:
        _all(result, scenes, codes)
        return
    file = _path(project, given)
    if not file:
        named = [f for f, code in codes.items() if code.name == given]
        if not named:
            files = [f[6:] for f in scenes.all_files()]
            same = [f for f in files if posixpath.basename(f) == posixpath.basename(given)]
            meant = same[0] if same else near(given, files + [code.name for code in codes.values() if code.name])
            raise Stop("file_not_found", f"There is no file or class {given}.", Scenes.meant(meant) or "Without a name: all files of the game.", 2)
        file = named[0]
    _one(result, scenes, codes, file)


# ----------------------------------------------------------------------------------------------------------------------------------
# Finding a name.


def _in_scenes(scenes: Scenes, name: str, files: set[str]) -> Iterator[tuple[bool, dict[str, Any]]]:
    """Whether it is made there, and the place."""
    word = re.compile(rf"(?<![\w]){re.escape(name)}(?![\w])")
    for file, sections in sorted(scenes.files.items()):
        for s in sections:
            if s.kind == "node":
                path = scenes.path_of(s)
                shown = _node(path)
                if s.get("name") == name:
                    yield True, {"file": file, "line": s.line, "what": "node", "text": f"{shown} ({s.get('type') or scenes.external(file, s.attributes.get('instance')) or '?'})"}
                if name in [plain_text(g) for g in re.findall(r'"(?:[^"\\]|\\.)*"', s.attributes.get("groups", ""))]:
                    yield True, {"file": file, "line": s.line, "what": "group", "text": f"{shown} is in the group {name}"}
                for given, value, line in s.properties:
                    if given == name:
                        yield False, {"file": file, "line": line, "text": f"{shown}: {name} = {value[:100]}"}
                if s.get("type") == name:
                    yield False, {"file": file, "line": s.line, "text": f"{shown} is a {name}"}
                if "instance" in s.attributes and scenes.external(file, s.attributes["instance"]) in files:
                    yield False, {"file": file, "line": s.line, "text": f"{shown} is a copy of it"}
                elif s.value("script") and scenes.script_of(file, s) in files:
                    yield False, {"file": file, "line": s.line, "text": f"the script of {shown}"}
            elif s.kind == "connection":
                if name in (s.get("method"), s.get("signal")):
                    yield False, {"file": file, "line": s.line, "text": f"{_node(s.get('from'))}.{s.get('signal')} -> {_node(s.get('to'))}.{s.get('method')}()"}
            elif s.kind == "ext_resource" and s.get("path") in files and s.get("type") not in ("Script", "PackedScene"):
                yield False, {"file": file, "line": s.line, "text": f"loads it as a {s.get('type')}"}
            elif s.kind in ("sub_resource", "resource") and any(word.search(value) for _, value, _ in s.properties) and re.fullmatch(r"\w+", name):
                yield False, {"file": file, "line": s.line, "text": f"named in a {s.get('type') or 'resource'}, such as an animation"}


def _function_at(code: Code, line: int) -> str:
    found = ""
    for name, (kind, at) in sorted(code.members.items(), key=lambda one: one[1][1]):
        if at > line:
            break
        found = name if kind == "func" else ""
    return found


def find(result: Result, project: Path, name: str) -> None:
    scenes, codes = Scenes(project), _codes(project, True)
    settings = _settings(scenes)
    made: list[dict[str, Any]] = []
    used: list[dict[str, Any]] = []
    file = _path(project, name)
    if not file:
        same = [f for f in scenes.all_files() if posixpath.basename(f) == name]
        file = same[0] if len(same) == 1 else ""
    given = name
    if not file and re.fullmatch(r"[\w.]+(\(\))?", name):  # Such as Player.hurt().
        name = name.rstrip("()").rpartition(".")[2]
    files = {file} if file else set()
    if file:
        made.append({"file": file, "what": "file"})
    word = re.compile(rf"(?<!\w){re.escape(file[6:] if file else name)}(?!\w)")
    nodes = {s.get("name") for sections in scenes.files.values() for s in sections if s.kind == "node"}
    actions = settings.get("input", {})
    makers = 0
    for path, code in codes.items():
        lines = code.text.split("\n")
        if code.name == name:
            files.add(path)
            made.append({"file": path, "line": next((i for i, text in enumerate(lines, 1) if f"class{'' if code.in_csharp else '_name'} {name}" in text), 1), "what": "class", "text": f"class {name}" if code.in_csharp else f"class_name {name}", "about": _head(code)})
        for kind, member, line, written, about in _members(code):
            if member == name:
                makers += 1
                made.append({"file": path, "line": line, "what": _KIND.get(kind, "variable"), "text": written if code.in_csharp else f"{'@export var' if kind == 'export' else kind} {written}", "about": about})
        for m in () if code.in_csharp else (*_INNER.finditer(code.text), *_INSIDE.finditer(code.text)):
            inside = m.re is _INSIDE
            if m[3 if inside else 1] == name and (not inside or m[2] in ("func", "signal", "enum") and "\nclass " in "\n" + code.text[:m.start()]):
                line = code.text.count("\n", 0, m.start(m.lastindex if not inside else 3)) + 1
                makers += 1
                made.append({"file": path, "line": line, "what": f"{_KIND[m[2]]} of a class inside the script" if inside else "class inside the script", "text": lines[line - 1].strip()})
    known = {(one["file"], one.get("line")) for one in made}
    for path, code in codes.items():
        lines = code.text.split("\n")
        if code.in_csharp:
            places = {line: "own" for _, value, line in csharp.tokens(code.text) if value == name}
        else:
            places = {p.line: p.kind for p in reversed(_read(code.text, name)) if p.kind != "declared"} if re.fullmatch(r"\w+", name) else {}
        if not places and (file or not re.fullmatch(r"\w+", name)):
            places = {i: "text" for i, text in enumerate(lines, 1) if word.search(text.partition(" #")[0]) and not text.lstrip().startswith("#")}
        if name in nodes or name in actions:
            script = (csharp.read if code.in_csharp else read)(code.text)
            for leads, line in script.nodes:
                if name in leads.lstrip("%").split("/"):
                    places[line] = "node"
            places.update((line, "action") for action, line in script.actions if action == name)
        for line, kind in sorted(places.items()):
            if (path, line) in known:
                continue
            place = {"file": path, "line": line, "text": lines[line - 1].strip()[:160]}
            if inside := _function_at(code, line):
                place["in"] = inside
            if kind == "member" and makers > 1 or kind == "same" and not re.search(r"group\w*\(", lines[line - 1]):
                place["sure"] = False  # It could be the one of another script, or a text that only looks the same.
            used.append(place)
    for new, place in _in_scenes(scenes, name, files):
        (made if new else used).append(place)
    for section, what in (("autoload", "autoload"), ("input", "input action")):
        if name in settings.get(section, {}):
            made.append({"file": "res://project.godot", "what": what, "text": _autoloads(settings).get(name, "./bouldercat input <project> shows its keys") if section == "autoload" else "./bouldercat input <project> shows its keys"})
    if file and any(file in value for values in settings.values() for value in values.values()):
        used.append({"file": "res://project.godot", "text": ", ".join(f"{section}/{key}" for section, values in settings.items() for key, value in values.items() if file in value)})
    if not made and not used:
        everything = {n for code in codes.values() for n in (*code.members, code.name)} | nodes | set(settings.get("input", {})) | {posixpath.basename(f) for f in scenes.all_files()}
        lower = {n.lower(): n for n in sorted(everything - {""})}
        same = [n for n in lower if posixpath.splitext(n)[0] == posixpath.splitext(posixpath.basename(name.lower()))[0]]
        meant = same[0] if same else near(name.lower(), lower)
        result.problem("name_not_found", f"Nothing in this game is called {given}.", hint=Scenes.meant(lower.get(meant, "")) or "./bouldercat api looks in Godot itself.")
        return
    # What belongs to somebody else comes last.
    for places in (made, used):
        places.sort(key=lambda one: (_of_somebody_else(one["file"]), one.get("sure") is False))
        for one in places:
            if not one.get("about", True):
                del one["about"]
    result.data["made"] = made[:_MOST]
    result.data["used"] = used[:_MOST]
    for label, places in (("made", made), ("used", used)):
        if len(places) > _MOST:
            result.data[f"{label}_more"] = len(places) - _MOST
    if not made:
        result.next.append(f"The game only uses it. ./bouldercat api {name}")
    elif any(one["what"] in _KIND.values() and one["file"].endswith(".gd") for one in made):
        result.next.append(f"./bouldercat rename <project> <script> {name} <new name> changes it everywhere")
