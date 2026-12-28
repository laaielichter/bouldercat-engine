"""Looking up the classes and functions of Godot, without the internet.

The engine writes this down itself, so it always belongs to the version that is used. That takes a few seconds the first time
and is kept in .bouldercat/. The list with values and defaults (--doctool) has no explanations, and the one with
explanations (--dump-extension-api-with-docs) has no defaults and no annotations. So both are read.
"""

from __future__ import annotations

import difflib
import hashlib
import json
import os
import re
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

from .engine import STATE
from .result import Result, Stop, TemporaryFolder

FORMAT = 2  # Higher when what is kept changes.
LISTS = {"constructors": "constructor", "properties": "member", "methods": "method", "signals": "signal", "constants": "constant", "annotations": "annotation", "theme_items": "theme_item"}
GLOBAL = ("@GlobalScope", "@GDScript")  # What can be used without the name of a class.
LARGE = 14000  # Characters. Above this a class shows names only,
MOST = 120  # and no more than this many of each kind.
# Names of Godot 3 that models still write, and what they are now.
OLD = {
    "KinematicBody2D": "CharacterBody2D", "KinematicBody": "CharacterBody3D", "Spatial": "Node3D", "Sprite": "Sprite2D", "AnimatedSprite": "AnimatedSprite2D", "RigidBody": "RigidBody3D",
    "Area": "Area3D", "Camera": "Camera3D", "MeshInstance": "MeshInstance3D", "CollisionShape": "CollisionShape3D", "StaticBody": "StaticBody3D", "RayCast": "RayCast3D",
    "Position2D": "Marker2D", "Particles2D": "GPUParticles2D", "SpatialMaterial": "StandardMaterial3D", "PoolStringArray": "PackedStringArray", "Reference": "RefCounted",
    "File": "FileAccess", "Directory": "DirAccess", "instance": "PackedScene.instantiate", "rand_range": "randf_range", "deg2rad": "deg_to_rad", "rad2deg": "rad_to_deg", "stepify": "snapped",
    "change_scene": "SceneTree.change_scene_to_file", "rect_size": "Control.size", "rect_position": "Control.position", "parse_json": "JSON.parse_string",
}


def plain(text: str) -> str:
    """Without the markup of Godot, and with only the examples in GDScript."""
    text = re.sub(r"\[csharp[^\]]*\].*?\[/csharp\]", "", text, flags=re.S)
    text = re.sub(r"\[(?:method|member|signal|constant|enum|param|annotation|theme_item|constructor|operator) ([^\]]+)\]", r"`\1`", text)
    text = re.sub(r"\[url=([^\]]+)\](.*?)\[/url\]", r"\2 (\1)", text, flags=re.S)
    text = re.sub(r"\[/?(?:codeblocks?|gdscript)[^\]]*\]", "\n", text)
    text = re.sub(r"\[/?(?:code|kbd)(?: [^\]]*)?\]", "`", text)
    text = re.sub(r"\[/?(?:b|i|u|br|center)\]", "", text)
    text = re.sub(r"\[(@?[A-Z]\w+|bool|int|float)\]", r"\1", text).replace("$DOCS_URL", "https://docs.godotengine.org/en/4.8")
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def _signature(owner: str, kind: str, e: ET.Element) -> str:
    name, type = e.get("name", ""), e.get("enum") or e.get("type", "")
    default = f" = {e.get('default')}" if e.get("default") else ""
    if kind == "constants":
        return f"{name} = {e.get('value')}" + (f" ({e.get('enum')})" if e.get("enum") else "")
    if kind in ("properties", "theme_items"):
        return f"{name}: {type}{default}"
    parameters = [f"{p.get('name')}: {p.get('enum') or p.get('type')}" + (f" = {p.get('default')}" if p.get("default") is not None else "") for p in e.findall("param")]
    extra = e.get("qualifiers", "").split()
    if "vararg" in extra:
        parameters.append("...")
    given = e.find("return")
    back = f" -> {given.get('enum') or given.get('type')}" if given is not None and kind in ("methods", "constructors") else ""
    before = "".join(f"{word} " for word in extra if word in ("static", "virtual"))
    return f"{before}{name}({', '.join(parameters)}){back}"


def _explanations(described: dict[str, Any]) -> dict[tuple[str, str, str], str]:
    """By class, list and name. The name "" is the class itself."""
    found: dict[tuple[str, str, str], str] = {}

    def keep(owner: str, kind: str, items: list[dict[str, Any]]) -> None:
        for item in items:
            found.setdefault((owner, kind, item["name"]), item.get("description", ""))

    for c in described["builtin_classes"] + described["classes"]:
        name = c["name"]
        found[name, "brief", ""], found[name, "text", ""] = c.get("brief_description", ""), c.get("description", "")
        for kind, source in (("properties", "properties"), ("properties", "members"), ("methods", "methods"), ("signals", "signals"), ("constants", "constants")):
            keep(name, kind, c.get(source, []))
        for enum in c.get("enums", []):
            keep(name, "constants", enum["values"])
    keep("@GlobalScope", "methods", described["utility_functions"])
    keep("@GlobalScope", "constants", described["global_constants"])
    for enum in described["global_enums"]:
        keep("@GlobalScope", "constants", enum["values"])
    keep("@GlobalScope", "properties", described["singletons"])
    return found


def _make(engine: str) -> dict[str, Any]:
    with TemporaryFolder() as folder:
        for option in (["--doctool", folder], ["--dump-extension-api-with-docs"]):
            try:
                subprocess.run([engine, "--headless", *option], cwd=folder, stdin=subprocess.DEVNULL, capture_output=True, timeout=120)
            except subprocess.TimeoutExpired:
                raise Stop("timeout", "The engine took too long to write down its classes.") from None
        pages, described = sorted(Path(folder).rglob("*.xml")), Path(folder) / "extension_api.json"
        if not pages or not described.is_file():
            raise Stop("no_reference", "The engine didn't write down its classes.", "It has to be an editor build of Godot, such as the one of './bouldercat setup'.")
        texts = _explanations(json.loads(described.read_text(encoding="utf-8")))
        classes: dict[str, Any] = {}
        for page in pages:
            top = ET.parse(page).getroot()
            name = top.get("name", "")
            one: dict[str, Any] = {"inherits": top.get("inherits", ""), "brief": plain(texts.get((name, "brief", ""), "")), "text": plain(texts.get((name, "text", ""), "")), "items": []}
            for kind, tag in LISTS.items():
                for e in top.iter(tag):
                    item = {"kind": kind, "name": e.get("name", ""), "signature": _signature(name, kind, e), "text": plain(texts.get((name, kind, e.get("name", "")), ""))}
                    if e.get("setter") or e.get("getter"):
                        item["also"] = [x for x in (e.get("setter"), e.get("getter")) if x]
                    one["items"].append(item)
            classes[name] = one
        return classes


def place(engine: str) -> Path:
    """Where the classes of this engine are kept."""
    about = Path(engine).stat()
    mark = hashlib.sha256(f"{FORMAT} {engine} {about.st_size} {about.st_mtime_ns}".encode()).hexdigest()[:12]
    return STATE / f"api-{mark}.json"


def load(engine: str) -> dict[str, Any]:
    kept = place(engine)
    try:
        return json.loads(kept.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        pass
    classes = _make(engine)
    half = kept.with_name(f"{kept.name}.{os.getpid()}")  # In two steps: another command may be reading.
    try:
        STATE.mkdir(exist_ok=True)
        half.write_text(json.dumps(classes, ensure_ascii=False), encoding="utf-8")
        os.replace(half, kept)
    except OSError:
        pass  # In a sandbox this folder may be closed. The next time then takes as long as this one.
    return classes


# --------------------------------------------------------------------------------------------------------------------------


def _parents(classes: dict[str, Any], name: str) -> list[str]:
    found = []
    while name in classes:
        found.append(name)
        name = classes[name]["inherits"]
    return found


def _entry(owner: str, item: dict[str, Any], *, short: bool = False) -> dict[str, str]:
    text = item["text"]
    if short and len(text) > 200:
        text = text[:200].rsplit(" ", 1)[0] + " ..."
    return {"name": item["name"] if owner in GLOBAL else f"{owner}.{item['name']}", "kind": LISTS[item["kind"]].replace("member", "property"), "signature": item["signature"], **({"text": text[:4000]} if text else {})}


def _overview(classes: dict[str, Any], name: str) -> dict[str, Any]:
    one = classes[name]
    shown: dict[str, Any] = {"name": name, "inherits": _parents(classes, name)[1:], "text": (one["brief"] + "\n\n" + one["text"]).strip()[:3000]}
    large = sum(len(i["signature"]) for i in one["items"]) > LARGE
    for kind in LISTS:
        items = [i["name" if large else "signature"] for i in one["items"] if i["kind"] == kind]
        if items:
            items = list(dict.fromkeys(items))
            shown[kind] = [*items[:MOST], f"... and {len(items) - MOST} more"] if large and len(items) > MOST else items
    return shown


def _words(name: str) -> set[str]:
    return {w.lower() for w in re.findall(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])|\d+[A-Z]?", name)}


def _search(classes: dict[str, Any], wanted: list[str], limit: int) -> list[dict[str, str]]:
    scored = []
    for owner, one in classes.items():
        of_class = _words(owner)
        candidates = [(None, owner, one["brief"])] + [(i, i["name"], i["text"]) for i in one["items"]]
        for item, name, text in candidates:
            of_name, low, score, hits = _words(name), text.lower(), 0, 0
            for w in wanted:
                points = 6 if w in of_name else 3 if w in name.lower() else 2 if w in of_class else 1 if w in low else 0
                score, hits = score + points, hits + (points > 0)
            if hits == len(wanted) or hits > 1:
                scored.append((-hits, -score, len(name), owner, name, item))
    scored.sort(key=lambda s: s[:5])
    return [_entry(owner, item, short=True) if item else {"name": owner, "kind": "class", "signature": f"class {owner}", "text": classes[owner]["brief"]} for _, _, _, owner, _, item in scored[:limit]]


def api(result: Result, engine: str, asked: str, limit: int) -> None:
    classes = load(engine)
    asked = re.sub(r"\(.*", "", asked.strip()).strip()
    by_case = {name.lower(): name for name in classes}
    if not asked:
        raise Stop("usage", "Name a class, a function, or some words.", "./bouldercat api CharacterBody2D.move_and_slide", 2)
    if asked.lower() in by_case:
        result.data["class"] = _overview(classes, by_case[asked.lower()])
        result.next.append(f"./bouldercat api {by_case[asked.lower()]}.<name>")
        return

    old = next((n for n in (asked, asked.rpartition(".")[2]) if n in OLD), "")
    if old and not any(i["name"] == old for one in classes.values() for i in one["items"]):
        result.problem("old_name", f"'{old}' is a name of Godot 3. Now it is {OLD[old]}.", severity="warning")
        asked = OLD[old]
        if asked in classes:
            result.data["class"] = _overview(classes, asked)
            return

    owner, _, member = asked.replace("#", ".").replace(" ", ".").partition(".")
    if owner.lower() in by_case and re.fullmatch(r"@?\w+", member):
        owner = by_case[owner.lower()]
        line = _parents(classes, owner)
        found = [_entry(c, i) for c in line for i in classes[c]["items"] if member == i["name"] or member in i.get("also", [])]
        if found:
            result.data["found"] = found[:limit]
            return
        if "." in asked:  # Asked for exactly this, so the answer is no.
            names = {n: c for c in reversed(line) for i in classes[c]["items"] for n in (i["name"], *i.get("also", []))}
            near = difflib.get_close_matches(member, names, 3, 0.6)
            hint = f"Did you mean {' or '.join(f'{names[n]}.{n}' for n in near)}?" if near else f"./bouldercat api {owner} lists what it has."
            result.problem("nothing_found", f"{owner} and the classes it inherits have no '{member}'.", severity="warning", hint=hint)
            return

    if " " not in asked:
        same = [(c not in GLOBAL, len(_parents(classes, c)), c, i) for c, one in classes.items() for i in one["items"] if asked in (i["name"], *i.get("also", []))]
        if same:
            same.sort(key=lambda s: s[:3])
            result.data["found"] = [_entry(c, i, short=len(same) > 1) for _, _, c, i in same[:limit]]
            if len(same) > limit:
                result.data["more"] = len(same) - limit
            return
    found = _search(classes, [w for w in re.findall(r"[a-z0-9]+", asked.lower()) if len(w) > 1], limit)
    if found:
        result.data["found"] = found
        return
    names = set(classes) | {i["name"] for one in classes.values() for i in one["items"]}
    near = difflib.get_close_matches(asked, names, 3, 0.7)
    result.problem("nothing_found", f"Nothing found about '{asked}'.", severity="warning", hint=f"Did you mean {' or '.join(near)}?" if near else "Try fewer words, or the name of a class.")
