"""Finds names after a dot that nothing has: foe.hrut(3), or event.scancode.

The compiler only knows what a thing has when the script says what kind of thing it is. Otherwise a typing error waits until that
line runs, which may be in the last level. But a name that no script, scene, file or class of the engine has is wrong for any thing.
"""

from __future__ import annotations

import re
from typing import Any, Iterator

from . import api, others
from .fix import certain_among
from .result import REPO
from .scenes import Scenes
from .scripts import Script

_WITH_NAMES = (".tscn", ".tres", ".godot", ".cfg", ".ini", ".json", ".csv", ".txt", ".xml", ".yaml", ".yml", ".md", ".talk", ".quests", ".cs", ".gdshader")


def unknown(scenes: Scenes, texts: dict[str, Script], engine: str) -> Iterator[dict[str, Any]]:
    files = scenes.all_files()
    if any(f.endswith(".gdextension") for f in files):  # It brings classes of its own.
        return
    has, does = api.names(engine)
    own = set().union(*(s.bare | {part for text in s.texts for part in re.findall(r"\w+", text)} for s in texts.values()))
    asked = [(file, *m) for file, s in texts.items() if not file.startswith("res://addons/") for m in s.members if m[0] not in own and m[0] not in does and (m[2] or m[0] not in has)]
    if not asked:
        return
    for file in files:
        if file.endswith(_WITH_NAMES):
            own.update(re.findall(r"\w+", (scenes.project / file[6:]).read_text(encoding="utf-8", errors="replace")))
    own.update(re.findall(r"^\tfunc (\w+)", (REPO / "runtime" / "harness.gd").read_text(encoding="utf-8"), re.M))  # What a test gets: t.eq().
    functions = set().union(*(s.functions for s in texts.values()))
    for file, name, line, called in asked:
        if name in own:
            continue
        # What comes from the system, such as a plugin of Android or the page around a web game, has functions that nobody here knows.
        if called and texts[file].bare & {"JavaScriptBridge", "JavaClassWrapper"} or "get_singleton" in {m[0] for m in texts[file].members}:
            continue
        # A dictionary has what somebody puts in it, which may come from anywhere. So there only what looks like another name.
        names = functions if called else own
        meant = certain_among(name, names) or certain_among(name, (n for n in (does if called else has | does) if n[0] != "_"))
        if meant[:1].isupper() and name[0].islower() and not meant.isupper():  # response.string is no String.
            meant = ""
        now = api.OLD.get(name, "")
        hint = f"Did you mean {meant}?" if meant and not now else f"{name} is a name of Godot 3. Now it is {now}." if now else others.told(name) if name not in others.LANGUAGE else ""
        if not hint:
            hint = "; ".join(f"with {'an' if base[0] in 'AEIO' else 'a'} {base} it is: {same[name]}" for base, same in others.MEMBERS.items() if name in same)
            hint = hint[:1].upper() + hint[1:]
        if called or hint and (now or others.told(name) or name[0].islower()):  # Tile.Kind may be an enum.
            yield {
                "code": "script_unknown_member", "severity": "warning", "file": file, "line": line,
                "message": f"Nothing in this game or the engine has {'a function' if called else 'a'} \"{name}\".",
                "hint": hint or "Then the game stops here with an error when this line runs. Make the function, or look the right one up: ./bouldercat api <class>.",
            }
