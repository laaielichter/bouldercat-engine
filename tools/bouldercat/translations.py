"""Finds the texts of a game that one of its languages lacks. Only for a project that has translations: .csv or .po files.

A missing translation gives no error. The player just sees the other language, or the name of the text.
"""

from __future__ import annotations

import csv
import io
import re
from collections import Counter
from collections.abc import Iterator
from dataclasses import dataclass, field
from typing import TYPE_CHECKING, Any

from .format import _TOKEN

if TYPE_CHECKING:
    from .scenes import Scenes, Section

MOST = 12  # Texts in one message.
_LANGUAGE = re.compile(r"[a-z]{2,3}(?:[_-][A-Za-z]+)*(?:@\w+)?")
_TEXT = re.compile(r'"((?:[^"\\]|\\.)*)"')
_FILLED_IN = re.compile(r"%[-+0]*[\d*]*(?:\.[\d*]+)?[sdifcxXov](?![A-Za-z])|\{\w+\}")  # %d, %05.2f and {name}.
# What a node shows, and translates by itself. The texts of a list are popup/item_0/text or item_0/text.
_SHOWN = re.compile(r"(?:.*/)?text|tooltip_text|placeholder_text|title|(?:.*/)?title|dialog_text|ok_button_text|cancel_button_text")
_TYPED = {"LineEdit", "TextEdit", "CodeEdit"}  # What the player writes.
_ESCAPES = {"n": "\n", "t": "\t", "r": "\r"}


@dataclass
class _Table:
    """The texts of one language in one file."""

    file: str
    language: str
    listed: str  # How project.godot names it.
    texts: dict[str, str] = field(default_factory=dict)
    lines: dict[str, int] = field(default_factory=dict)


def _plain(text: str) -> str:
    return re.sub(r"\\(.)", lambda m: _ESCAPES.get(m[1], m[1]), text, flags=re.S)


def _of_po(file: str, text: str) -> _Table:
    table = _Table(file, file.rpartition("/")[2].removesuffix(".po"), file)
    parts: dict[str, str] = {}
    now, begin, unsure = "", 0, False

    def done() -> None:
        nonlocal unsure
        if parts.get("msgid"):
            table.lines[parts["msgid"]] = begin
            table.texts[parts["msgid"]] = "" if unsure else parts.get("msgstr") or parts.get("msgstr[0]", "")
        elif "msgid" in parts and (found := re.search(r"^Language:[ \t]*(\S+)", parts.get("msgstr", ""), re.M)):
            table.language = found[1]
        parts.clear()
        unsure = False

    for number, line in enumerate([*text.splitlines(), ""], 1):
        line = line.strip()
        if line.startswith("#") or not line:
            if "msgstr" in now:
                done()
                now = ""
            unsure = unsure or line.startswith("#,") and "fuzzy" in line  # The engine leaves these out.
            continue
        found = re.match(r"(msgctxt|msgid_plural|msgid|msgstr(?:\[\d+\])?)\s*(?=\")", line)
        if found:
            if found[1] in ("msgctxt", "msgid") and "msgstr" in now:
                done()
            now = found[1]
            begin = number if now == "msgid" else begin
            parts[now] = ""
        if now and (value := _TEXT.search(line)):
            parts[now] += _plain(value[1])
    done()
    return table


def _of_csv(file: str, text: str, settings: str, listed: list[str]) -> list[_Table]:
    """Any table of numbers can be a .csv file, so the names of its columns have to be languages."""
    between = {"1": ";", "2": "\t"}.get((re.search(r"^delimiter=(\d)", settings, re.M) or ["", ""])[1], ",")
    rows = csv.reader(io.StringIO(text), delimiter=between)
    head = next(rows, [])
    columns = {i: name.strip() for i, name in enumerate(head) if i and name.strip() and name.strip()[0] not in "_?"}
    base = file.removesuffix(".csv")
    if not columns or not all(_LANGUAGE.fullmatch(name) for name in columns.values()):
        return []
    if head[0].strip().lower() not in ("", "key", "keys", "id", "ids") and not any(f"{base}.{name}.translation" in listed for name in columns.values()):
        return []
    tables = {i: _Table(file, name, f"{base}.{name}.translation") for i, name in columns.items()}
    line = rows.line_num + 1
    for row in rows:
        if row and row[0] and not row[0].startswith("#"):
            for i, table in tables.items():
                table.lines[row[0]] = line
                table.texts[row[0]] = row[i] if i < len(row) else ""
        line = rows.line_num + 1
    return list(tables.values())


def _is_text(text: str) -> bool:
    """Whether there is something in it to translate: not only numbers, signs, one letter, an address or a file."""
    bare = _FILLED_IN.sub("", re.sub(r"\[/?\w[^\]]*\]", "", text))
    return bool(re.search(r"[^\W\d_]{2}", bare)) and not re.fullmatch(r"\s*(?:https?://\S+|res://\S+|v?\d[\w.]*)\s*", text)


def _in_scene(scenes: Scenes, file: str, sections: list[Section], given: set[str]) -> Iterator[tuple[str, int]]:
    translates: dict[str, bool] = {}
    # A script fills these in: it has the node in a property, or is on the node itself.
    given = given | {path.rpartition("/")[2].lstrip("%") for s in sections if s.value("script") for _, value, _ in s.properties for path in re.findall(r'NodePath\("([^":]+)', value)}
    given |= {s.get("name") for s in sections if (own := (scenes.texts or {}).get(scenes.script_of(file, s))) and "text" in own.sets}
    for s in sections:
        if s.kind != "node":
            continue
        path = scenes.path_of(s)
        mode = s.value("auto_translate_mode") or ("2" if s.value("auto_translate") == "false" else "0")
        translates[path] = translates.get(path.rpartition("/")[0] or ".", True) if mode == "0" else mode == "1"
        if not translates[path] or s.get("name") in given:
            continue
        for name, value, line in s.properties:
            if _SHOWN.fullmatch(name) and value.startswith('"') and not (name == "text" and s.get("type") in _TYPED):
                yield _plain(value[1:-1]), line


def _in_script(text: str) -> Iterator[tuple[str, int, str]]:
    """The texts that are looked up or shown, and for one that is changed before it is looked up, how: % or +."""
    line, found = 1, [("", "", 0)] * 2
    for m in _TOKEN.finditer(text):
        if m.lastgroup not in ("space", "comment", "on"):
            found.append((str(m.lastgroup), m[0], line))
        line += m[0].count("\n")
    found += [("line", "\n", line)] * 3
    for i in range(2, len(found) - 3):
        kind, value, line = found[i]
        if kind != "text" or value[0] not in "\"'" or value.startswith(('"""', "'''")):
            continue
        before, after = found[i - 1][1], found[i + 1][1]
        if before == "(" and found[i - 2][1] in ("tr", "atr", "tr_n", "atr_n"):
            yield _plain(value[1:-1]), line, ""
        elif before == "=" and found[i - 2][1] in ("text", "tooltip_text", "placeholder_text") and i > 3 and found[i - 3][1] == ".":
            if found[i + 1][0] == "line" or after == ";":
                yield _plain(value[1:-1]), line, ""
            elif after in ("%", "+"):
                yield _plain(value[1:-1]), line, after


def _named(texts: list[str]) -> str:
    return ", ".join(f'"{t if len(t) <= 60 else t[:57] + "..."}"'.replace("\n", "\\n") for t in texts[:MOST]) + (f" and {len(texts) - MOST} more" if len(texts) > MOST else "")


def _count(texts: list[str]) -> str:
    return "1 text has" if len(texts) == 1 else f"{len(texts)} texts have"


def compare(scenes: Scenes, spoken: dict[str, list[str]]) -> Iterator[dict[str, Any]]:
    """spoken: the texts of each file of BcTalk and BcQuests."""

    def problem(code: str, message: str, file: str, line: int, hint: str) -> dict[str, Any]:
        return {"code": code, "message": message, "severity": "warning", "file": file, "line": line, "hint": hint}

    def read(file: str) -> str:
        try:
            return (scenes.project / file[6:]).read_text(encoding="utf-8-sig", errors="replace")
        except OSError:
            return ""

    files = [f for f in scenes.all_files() if not f.startswith("res://addons/")]
    project = read("res://project.godot")
    found = re.search(r"^locale/translations=PackedStringArray\((.*?)\)", project, re.M | re.S)
    listed = _TEXT.findall(found[1]) if found else []
    tables: list[_Table] = []
    for file in files:
        if file.endswith(".po"):
            tables.append(_of_po(file, read(file)))
        elif file.endswith(".csv"):
            tables += _of_csv(file, read(file), read(f"{file}.import"), listed)
    if not tables:
        return
    code = {f: read(f) for f in files if f.endswith(".gd")}
    if not any(re.search(r"add_translation|\.translation\b|\.po\b", text) for text in code.values()):  # A script that loads them itself.
        for file in dict.fromkeys(t.file for t in tables if t.listed not in listed):
            unused = [t.language for t in tables if t.file == file and t.listed not in listed]
            whole = ", ".join(f'"{name}"' for name in [*listed, *(t.listed for t in tables if t.listed not in listed)])
            yield problem("translation_not_used", f"The game never uses {file} for {', '.join(unused)}: it isn't in the list of project.godot.", file, 1, f"Under [internationalization]: locale/translations=PackedStringArray({whole})")
        tables = [t for t in tables if t.listed in listed]
        if not tables:
            return
    known: dict[str, set[str]] = {}
    groups: dict[str, list[_Table]] = {}  # What belongs together: a .csv file, or the .po files of a folder.
    for table in tables:
        known.setdefault(table.language, set()).update(key for key, text in table.texts.items() if text)
        groups.setdefault(table.file if table.file.endswith(".csv") else table.file.rpartition("/")[0], []).append(table)
    every = {key for t in tables for key in t.texts}

    # Where each text of the game stands: in a scene, a script or a conversation.
    given = {path.rpartition("/")[2].lstrip("%") for script in (scenes.texts or {}).values() if "text" in script.sets for path, _ in script.nodes}
    places: dict[str, tuple[str, int]] = {}
    name = re.search(r'^config/name="((?:[^"\\]|\\.)*)"', project, re.M)
    skip = {_plain(name[1])} if name else set()
    for file, sections in scenes.files.items():
        if file.endswith(".tscn") and not file.startswith(("res://addons/", "res://tests/")):
            for text, line in _in_scene(scenes, file, sections, given):
                places.setdefault(text, (file, line))
    for file, text in code.items():
        if file.startswith("res://tests/"):
            continue
        for used, line, changed in _in_script(text):
            if not changed:
                places.setdefault(used, (file, line))
            elif _is_text(used):
                yield problem("translation_never_found", f"\"{used}\" is {'filled in' if changed == '%' else 'put together'} before it is translated, so no language has it.", file, line, f'First translate, then {"fill in" if changed == "%" else "add"}: tr("{used}") {changed} ...'.replace("\n", "\\n"))
    for file, texts in spoken.items():
        for text in texts:
            places.setdefault(text, (file, 0))

    nowhere = {text: place for text, place in places.items() if text not in every and text not in skip and _is_text(text)}
    for file in dict.fromkeys(place[0] for place in nowhere.values()):
        texts = [t for t, place in nowhere.items() if place[0] == file]
        yield problem("text_not_translated", f"{_count(texts)} no translation in any language: {_named(texts)}.", file, nowhere[texts[0]][1], _how(tables[0], texts[0]) + " A text that stays the same everywhere: auto_translate_mode = 2 on its node.")
    for group in groups.values():
        lines = {key: line for t in reversed(group) for key, line in t.lines.items()}
        for table in {t.language: t for t in reversed(group)}.values():
            missing = [key for key in lines if key not in known[table.language]]
            if missing:
                yield problem("translation_missing", f"{_count(missing)} no translation in {table.language}: {_named(missing)}.", table.file, next((table.lines[key] for key in missing if key in table.lines), 1), _how(table, missing[0]))
    yield from _wrongly_filled(tables, problem)


def _how(table: _Table, text: str) -> str:
    if table.file.endswith(".po"):
        return f"In {table.file}: msgid \"{text}\" and below it msgstr \"...\".".replace("\n", "\\n")
    return f"In {table.file} a line that begins with \"{text}\" and has every language.".replace("\n", "\\n")


def _wrongly_filled(tables: list[_Table], problem: Any) -> Iterator[dict[str, Any]]:
    """%d in one language and not in the other goes wrong as soon as the game fills it in."""
    first = {t.file: t for t in reversed(tables)}
    for table in tables:
        for key, text in table.texts.items():
            source = key if table.file.endswith(".po") else first[table.file].texts.get(key, "")
            wanted, there = Counter(_FILLED_IN.findall(source)), Counter(_FILLED_IN.findall(text))
            if text and source and wanted != there and (wanted or table.file.endswith(".csv")):
                yield problem("translation_filled_in_wrongly", f"In {table.language} \"{key}\" has {_list(there)}, and elsewhere {_list(wanted)}.", table.file, table.lines[key], "Both need the same ones: the game fills them in after translating.")


def _list(found: Counter[str]) -> str:
    return " and ".join(sorted(found.elements())) or "nothing to fill in"
