"""Gives every script the same style, that of the style guide of Godot, and changes nothing in what it does.

Only what stands between the words changes, and a few signs that have two ways of writing: && is and, 'a' is "a". What came out
is read again and compared, word for word. A file where that differs stays as it is.
"""

from __future__ import annotations

import difflib
import re
from dataclasses import dataclass
from pathlib import Path

from .result import EXIT_USAGE, Result, Stop
from .scenes import _walk, near

_TEXT = r'"""(?:[^\\]|\\.)*?"""|\'\'\'(?:[^\\]|\\.)*?\'\'\'|"(?:[^"\\\n]|\\.)*"|\'(?:[^\'\\\n]|\\.)*\''
_TOKEN = re.compile(rf"""
    (?P<comment>\#[^\n]*)
  | (?P<text>[&^r]?(?:{_TEXT.replace('#', chr(92) + '#')}))
  | (?P<node>\$(?:{_TEXT}|%?\w+(?:/%?\w+)*))
  | (?P<note>@\w+)
  | (?P<number>0[xX][\da-fA-F_]+|0[bB][01_]+|(?:\d[\d_]*)?\.\d[\d_]*(?:[eE][+-]?\d+)?|\d[\d_]*\.(?![\w.])|\d[\d_]*(?:[eE][+-]?\d+)?)
  | (?P<word>[^\W\d]\w*)
  | (?P<on>\\[ \t\r]*(?=\n))
  | (?P<line>\n)
  | (?P<space>[ \t\r\f\ufeff]+)
  | (?P<sign>\*\*=|<<=|>>=|\*\*|<<|>>|->|:=|==|!=|<=|>=|\+=|-=|\*=|/=|%=|&=|\|=|\^=|&&|\|\||\.\.\.|\.\.|.)
""", re.S | re.X)
_KEYWORDS = set("and as assert await break class class_name const continue elif else enum extends for func if in is match not or pass return signal static var void when while".split())
_CALLED = {"func", "assert"}  # Words with a bracket right after them.
_ALONE = set("+-!~")  # Signs that can also stand before one thing: -3.
_NONE = ("", "")


@dataclass
class _Line:
    tabs: int  # -1: inside a long text, so nothing of it changes.
    tokens: list[tuple[str, str]]  # Kind, text.
    begins: bool  # A statement begins here. Otherwise it goes on from the line above.
    raw: str = ""  # What stands before the comment at the end.


class _Unsure(Exception):
    pass


def _is_thing(token: tuple[str, str], before: tuple[str, str]) -> bool:
    """Whether a value ends here, so that a - after it takes something off."""
    kind, value = token
    return kind in ("text", "node", "number") or kind in ("sign", "wide") and value in (")", "]", "}") or kind == "word" and (value not in _KEYWORDS or before[1] == ".")


def _read(text: str) -> list[_Line]:
    """The lines of a script, each with its words and signs."""
    lines: list[_Line] = []
    depth, on = 0, False
    line, space, first = _Line(0, [], True), "", True
    before = _NONE, _NONE  # The last two tokens.
    open_ones: list[tuple[_Line, int]] = []
    wide: dict[tuple[int, int], bool] = {}
    found = list(_TOKEN.finditer(text if text.endswith("\n") else text + "\n"))
    i = 0
    while i < len(found):
        kind, value = str(found[i].lastgroup), found[i][0]
        i += 1
        if kind == "space":
            space = value
            continue
        if kind == "line":
            lines.append(line)
            on = bool(line.tokens) and line.tokens[-1][0] == "on"
            line, space, first = _Line(0, [], depth == 0 and not on), "", True
            continue
        if first and line.begins and kind != "comment":
            before = _NONE, _NONE
        if kind == "sign" and value == "%" and not _is_thing(before[1], before[0]) and i < len(found) and found[i].lastgroup in ("word", "text", "number"):  # %Name, a node with a name of its own.
            kind = "node"
            while i < len(found) and (found[i].lastgroup in ("word", "text", "number") or found[i][0] in ("/", "%")):
                value += found[i][0]
                i += 1
        if first:
            line.tabs = -2 if "\t" in space and " " in space.strip("\t") and kind != "comment" else space.count("\t") if "\t" in space else -3 - len(space.replace("\ufeff", "")) if space.replace("\ufeff", "") else 0
            first = False
        if kind == "comment":
            line.raw, value = space, value.rstrip()
        elif kind == "text":
            quoted = value.lstrip("&^")
            if quoted[0] == "'" != quoted[1:2] and '"' not in quoted or quoted == "''":
                value = value[:len(value) - len(quoted)] + '"' + quoted[1:-1].replace("\\'", "'") + '"'
        elif kind == "number":
            value = value.lower() if value[:2] in ("0x", "0X", "0b", "0B") else ("0" if value[0] == "." else "") + value + ("0" if value[-1] == "." else "")
        elif value in ("&&", "||", "!"):
            kind, value = "word", {"&&": "and", "||": "or", "!": "not"}[value]
        elif kind == "sign" and value in "([{":
            depth += 1
            open_ones.append((line, len(line.tokens)))
            wide[id(line), len(line.tokens)] = i < len(found) and found[i].lastgroup == "space"
        elif kind == "sign" and value in ")]}":
            depth -= 1
            if depth < 0:
                raise _Unsure("a bracket closes that never opened")
            opened, at = open_ones.pop()
            if value == "}" and opened is line and at < len(line.tokens) - 1 and wide.get((id(opened), at)):  # { a = 1 } stays as wide, but on both sides.
                line.tokens[at], kind = ("wide", "{"), "wide"
        elif kind == "sign" and value in "\"'":
            raise _Unsure("a text has no end")
        line.tokens.append((kind, value))
        if kind != "comment":
            before = before[1], (kind, value)
        space = ""
    if depth:
        raise _Unsure("a bracket has no end")
    return lines


def _spaces(lines: list[_Line]) -> None:
    """Counts what a line begins with in tabs."""
    widths = {-3 - line.tabs for line in lines if line.tabs < -2 and line.begins and line.tokens and line.tokens[0][0] != "comment"}
    unit = next((n for n in (4, 3, 2) if widths and all(w % n == 0 for w in widths)), 4 if not widths else 0)
    for line in lines:
        if line.tabs == -2:
            raise _Unsure("a line begins with tabs and spaces")
        if line.tabs < -2:
            if not unit:
                raise _Unsure("the lines don't begin with the same number of spaces each time")
            line.tabs = round((-3 - line.tabs) / unit)


def _apart(a: tuple[str, str], b: tuple[str, str], before: tuple[str, str], alone: bool) -> bool:
    """Whether a space goes between two tokens. alone: a is a sign before one thing, such as the - of -3."""
    (kind, x), (other, y) = a, b
    if "wide" in (kind, other) and (x == "{" or y == "}"):
        return True
    if kind in ("sign", "wide") and not (x in ")]}" and y in "(["):
        return not (x in "([{.~" or x == "..." or alone or other == "sign" and y in ")]},;.:")
    if other in ("sign", "wide"):
        if y in ")]},;:." or y == "...":
            return False
        if y == "(":
            return kind == "word" and x in _KEYWORDS - _CALLED and before[1] != "."
        if y == "[":
            return not _is_thing(a, before)
        return True
    return True


def _written(line: _Line, inside: list[str]) -> str:
    """One line as it should be."""
    tokens = line.tokens
    # if (ready): is if ready:
    if line.begins and len(tokens) > 4 and tokens[0][1] in ("if", "elif", "while", "match") and tokens[1][1] == "(":
        depth, end = 0, 0
        for n, (kind, value) in enumerate(tokens):
            depth += (kind in ("sign", "wide") and value in "([{") - (kind in ("sign", "wide") and value in ")]}")
            if n and depth == 0:
                end = n
                break
        if end and end + 1 < len(tokens) and tokens[end + 1][1] == ":" and not any(t == ("sign", ",") for t in tokens[2:end]) and end > 2:
            tokens = line.tokens = [tokens[0], *tokens[2:end], *tokens[end + 1:]]
    while len(tokens) > 1 and (tokens[-1] == ("sign", ";") or tokens[-1][0] == "comment" and tokens[-2] == ("sign", ";")) and not inside:
        del tokens[-1 if tokens[-1][1] == ";" else -2]
    said = "\t" * line.tabs
    before, last, alone = _NONE, _NONE, False
    for token in tokens:
        kind, value = token
        if last == _NONE:
            pass
        elif kind == "comment":
            said += line.raw or "  "
        elif kind == "on":
            said += " "
        elif _apart(last, token, before, alone):
            said += " "
        alone = kind == "sign" and value in _ALONE and not _is_thing(last, before)
        said += value
        if kind in ("sign", "wide"):
            if value in "([{":
                inside.append(value)
            elif value in ")]}" and inside:
                inside.pop()
        before, last = last, token
    return said.rstrip() if tokens and tokens[-1][0] != "text" else said


def _is_function(line: str) -> bool:
    return re.match(r"(?:@\w+(?:\([^)]*\))?\s+)*(?:static\s+)?func\b|class\s", line) is not None


def _with_room(lines: list[tuple[str, bool]]) -> list[str]:
    """Two empty lines around a function, at most one within it. The second value says that a statement or comment begins there."""
    kept: list[tuple[str, bool, int]] = []  # With the number of empty lines before it.
    empty = 0
    for line, begins in lines:
        if not line and begins:
            empty += 1
            continue
        kept.append((line, begins, empty))
        empty = 0
    top = [n for n, (line, begins, _) in enumerate(kept) if begins and line[:1] not in ("\t", "", ")", "]", "}")]
    heads: dict[int, int] = {}
    body = [end - start > 1 for start, end in zip(top, [*top[1:], len(kept)])]  # Whether something hangs below it.
    for number, n in enumerate(top):
        first = number
        while first and kept[top[first]][2] == 0 and re.match(r"#|@\w+(?:\([^)]*\))?\s*(?:#.*)?$", kept[top[first - 1]][0]) and not body[first - 1]:
            first -= 1
        previous = next((k for k in range(first - 1, -1, -1) if not kept[top[k]][0].startswith("#")), -1)
        after = previous >= 0 and _is_function(kept[top[previous]][0]) and (previous == first - 1)
        if _is_function(kept[n][0]) or after and not kept[n][0].startswith("#"):
            if first and not (not body[number] and not body[first - 1] and _is_function(kept[n][0])) and not kept[top[first - 1]][0].startswith("#"):
                heads[top[first]] = 2
    said: list[str] = []
    in_class = False
    for n, (line, begins, before) in enumerate(kept):
        if n in top:
            in_class = line.startswith("class ")
        inner = line[:1] == "\t"
        room = heads.get(n, min(before, 1 if inner and not in_class or not begins else 2))
        if n and inner and not in_class and re.search(r":\s*(#.*)?$", kept[n - 1][0]) and not kept[n - 1][0].lstrip().startswith("#"):
            room = 0
        said += [""] * (room if n else 0) + [line]
    return said


def styled(text: str) -> str:
    """The script in the usual style."""
    lines = _read(text.replace("\r\n", "\n"))
    _spaces(lines)
    inside: list[str] = []
    said: list[tuple[str, bool]] = []
    for line in lines:
        begins = line.begins
        written = _written(line, inside)
        said += [(part, begins and n == 0 or False) if part or n else (part, begins) for n, part in enumerate(written.split("\n"))]
    result = "\n".join(_with_room(said)).strip("\n") + "\n"
    if _words(text) != _words(result):
        raise _Unsure("it would not be the same script")
    return result if result.strip() else ""


def _words(text: str) -> list[tuple[int, str]]:
    """What a script says: every word and sign, and how far each statement is moved in."""
    lines = _read(text.replace("\r\n", "\n"))
    _spaces(lines)
    found: list[tuple[int, str]] = []
    inside: list[str] = []
    for line in lines:
        _written(line, inside)  # It takes out the brackets and signs that say nothing.
        tokens = [t for t in line.tokens if t[0] != "on"]
        if tokens and line.begins and tokens[0][0] != "comment":
            found.append((line.tabs, ""))
        found += [(0, value) for _, value in tokens]
    return found


def format(result: Result, project: Path, chosen: list[str], *, dry_run: bool) -> None:
    scripts = [path for path in _walk(project) if path.suffix == ".gd"]
    names = {path.relative_to(project).as_posix(): path for path in scripts}
    if chosen:
        for name in (c.removeprefix("res://").removeprefix("./") for c in chosen):
            if name not in names and not any(n.startswith(name.rstrip("/") + "/") for n in names):
                meant = near(name, names)
                raise Stop("file_not_found", f"There is no script {name} in this project.", f'Did you mean "{meant}"?' if meant else "Give a script or a folder, such as actors/player.gd.", EXIT_USAGE)
        names = {n: path for n, path in names.items() if any(n == c or n.startswith(c.rstrip("/") + "/") for c in (c.removeprefix("res://").removeprefix("./") for c in chosen))}
    else:
        names = {n: path for n, path in names.items() if not n.startswith("addons/")}
    changed = []
    for name, path in names.items():
        try:
            raw = path.read_bytes().decode("utf-8")
            after = styled(raw)
        except UnicodeDecodeError:
            result.problem("format_skipped", "This file isn't UTF-8.", severity="warning", file=f"res://{name}", hint="Save it as UTF-8. Godot reads nothing else.")
            continue
        except _Unsure as e:
            result.problem("format_skipped", f"Left as it is: {e}.", severity="warning", file=f"res://{name}", hint="./bouldercat check tells what is wrong with it.")
            continue
        if after == raw:
            continue
        old, new = raw.replace("\r\n", "\n").split("\n"), after.split("\n")
        blocks = [o for o in difflib.SequenceMatcher(None, old, new, autojunk=False).get_opcodes() if o[0] != "equal"]
        entry: dict[str, object] = {"file": f"res://{name}", "lines": sum(max(b - a, d - c) for _, a, b, c, d in blocks)}
        seen = next(((a, old[a], new[c]) for kind, a, b, c, d in blocks if kind == "replace" and old[a].strip()), None)
        if seen:
            entry["such_as"] = {"line": seen[0] + 1, "was": seen[1].strip(), "now": seen[2].strip()}
        changed.append(entry)
        if not dry_run:
            path.write_bytes(after.encode("utf-8"))
    result.data.update({"changed": changed, "already_fine": len(names) - len(changed), **({"dry_run": True} if dry_run else {})})
    if changed and not dry_run:
        result.next.append(f'./bouldercat check "{project}"')
