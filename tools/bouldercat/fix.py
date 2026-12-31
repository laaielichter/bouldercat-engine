"""Repairs what can only have been meant in one way, for check --fix.

Every repair is tried: when the same line is still wrong after it, the line gets back what it was, and the mistake stays in the
answer. So whatever is less than certain here costs a moment, and never a line that says something else than its writer wanted.
"""

from __future__ import annotations

import posixpath
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Callable, Iterable

from . import api, hints, others
from .api import OLD
from .result import Result
from .scenes import Scenes, _walk
from .scripts import _TOKEN

_ROUNDS = 12  # A mistake can hide others: the compiler stops at the first line that it can't read.
_LEFT_ALONE = {  # Another name isn't enough here: these take or give something else than the old ones.
    "extents", "interpolate_property", "interpolate_method", "interpolate_callback", "window_fullscreen", "window_size", "set_cellv", "set_as_toplevel", "get_datetime", "get_unix_time", "get_system_time_secs", "get_system_time_msecs", "YSort",
    "slice", "substring", "zfill", "update", "delete", "Reflect", "normalize", "Normalize", "funcref",
}
_ONE = r"[$%]?(?:\w+|[\"']\0*[\"'])(?:/%?\w+)*(?:\([^()]*\)|\[[^\[\]]*\])?(?:\.\w+(?:\([^()]*\)|\[[^\[\]]*\])?)*"  # A value such as a.b(c).d.


@dataclass
class Change:
    line: int  # From 1. 0 is the whole file.
    new: list[str]  # What comes instead of that line: mostly one, none to leave it out.
    because: str = ""  # The message that asked for it.
    name: str = ""  # The new name, when it is about a name.


def plain(text: str) -> str:
    """A script with nothing in its texts and comments, and every other character at the same place."""
    def empty(m: re.Match[str]) -> str:
        value = m[0]
        if value[0] == "#":
            return " " * len(value)
        if value[0] == "$" or m.lastgroup not in ("skip", "text"):
            return value
        ends = 3 if m.lastgroup == "skip" else 1
        begin = ends + (value[0] not in "\"'")
        return value[:begin] + re.sub(r"[^\n]", "\0", value[begin:-ends]) + value[-ends:]

    return _TOKEN.sub(empty, text)


def _turned(x: str, y: str) -> bool:
    """Whether two letters next to each other changed places, and nothing else."""
    at = [i for i in range(len(x)) if x[i] != y[i]] if len(x) == len(y) else []
    return len(at) == 2 and at[1] == at[0] + 1 and x[at[0]] == y[at[1]] and x[at[1]] == y[at[0]] and (x[at[0]] + x[at[1]]).isalpha()


def certain(wrong: str, meant: str) -> bool:
    """Whether it is the same name in another way of writing, or with one typing error. Not for lives and life2, or left and lift."""
    def flat(name: str) -> str:
        return re.sub(r"[_\-\s]", "", name).lower()

    if not wrong or not meant or wrong == meant:
        return False
    if flat(wrong) == flat(meant):
        return True
    a, b = others.snake(wrong).split("_"), others.snake(meant).split("_")
    if sorted(a) == sorted(b) or len(flat(wrong)) > 5 and _turned(flat(wrong), flat(meant)):  # apply_force_central, and MaWpindow.
        return True
    differ = [(x, y) for x, y in zip(a, b) if x != y]
    if len(a) != len(b) or len(differ) != 1:
        return False
    x, y = differ[0]
    if len(x) > 2 and _turned(x, y):
        return True
    if min(len(x), len(y)) < 4 - (len(a) > 1 and len(x) != len(y)) or max(len(x), len(y)) < 4 or x[0] != y[0] and not (len(a) > 1 and len(x) != len(y) and max(len(x), len(y)) > 4) or re.sub(r"\D", "", x) != re.sub(r"\D", "", y) or x + "s" == y or y + "s" == x:
        return False
    if len(x) == len(y):
        return sum(p != q for p, q in zip(x, y)) == 1 and len(x) > 4
    short, long = sorted((x, y), key=len)
    return len(long) == len(short) + 1 and any(long[:i] + long[i + 1:] == short for i in range(len(long)))


def certain_among(wrong: str, names: Iterable[str]) -> str:
    """The only one of many names that can have been meant."""
    size, letters = len(wrong.replace("_", "")), set(wrong.lower()) - {"_"}
    near = [n for n in names if abs(len(n.replace("_", "")) - size) < 2 and len((set(n.lower()) - {"_"}) ^ letters) < 3 and certain(wrong, n)]
    return near[0] if len(near) == 1 else ""


def certain_path(wrong: str, meant: str) -> bool:
    a, b = wrong.split("/"), meant.split("/")
    if b.count("..") > a.count(".."):  # A node that belongs to another one.
        return False
    if a[-1].lower() == b[-1].lower():  # The same name, at the only place where it is.
        return True
    differ = [(x, y) for x, y in zip(a, b) if x != y]
    return len(a) == len(b) and len(differ) == 1 and certain(*(posixpath.splitext(n)[0] for n in differ[0])) and len({posixpath.splitext(n)[1] for n in differ[0]}) == 1


# --------------------------------------------------------------------------------------------------------------------------
# Lines of another language, or of Godot 3. None of these can be read as GDScript, so a file with a line that can't be read gets
# all of them at once.

def _with_values(m: re.Match[str], line: str) -> str | None:
    """f"{name}: {score:.1f}" as "%s: %.1f" % [name, score]."""
    text, values, at = line[slice(*m.span(2))], [], 0
    said = ""
    for hole in re.finditer(r"\{\{|\}\}|\{([^{}]*)\}", text):
        said += text[at:hole.start()].replace("%", "%%")
        at = hole.end()
        if hole[1] is None:
            said += hole[0][0]
            continue
        found = re.fullmatch(r"\s*([^:!\"'=\\]+?)\s*(?::(0?\d*(?:\.\d+)?)([dfs]?))?", hole[1])
        if not found:
            return None
        values.append(found[1])
        said += f"%{found[2] or ''}{found[3] or ('f' if '.' in (found[2] or '') else 's')}"
    said += text[at:].replace("%", "%%")
    return f'"{said}" % [{", ".join(values)}]' if values else f'"{text}"'


def _signal(name: str) -> str:
    return OLD.get(name, name).rpartition(".")[2]


def _connected(m: re.Match[str], line: str) -> str:
    signal, target, function, values, flags = (line[slice(*m.span(i))] for i in range(1, 6))
    called = ("" if target == "self" else target + ".") + function + (f".bind({values})" if values.strip() else "")
    return f"{_signal(signal)}.connect({called}{', ' + flags.replace('CONNECT_ONESHOT', 'CONNECT_ONE_SHOT') if flags else ''})"


def _shown(m: re.Match[str], line: str) -> str:
    """export(int, 1, 10) var lives as @export_range(1, 10) var lives: int."""
    kind, more, name = (line[slice(*m.span(i))].strip() for i in (2, 3, 4))
    ends = f"{name}: {kind}"
    if not more:
        return f"{m[1]}@export {ends}"
    if kind in ("int", "float") and re.match(r"-?[\d.]", more):
        return f"{m[1]}@export_range({more}) {ends}"
    if kind == "Array":
        return f"{m[1]}@export {name}: Array[{more}]" if re.fullmatch(r"\w+", more) else line[slice(*m.span())]
    first, _, rest = (part.strip() for part in more.partition(","))
    if first in ("FILE", "DIR", "MULTILINE"):
        return f"{m[1]}@export_{first.lower()}{f'({rest})' if rest else ''} {ends}"
    return f"{m[1]}@export_enum({more}) {ends}" if first[0] in "\"'" else line[slice(*m.span())]


_TYPES = {"double": "float", "boolean": "bool", "string": "String"}
_LINES: list[tuple[str, str | Callable[[re.Match[str], str], str | None]]] = [(pattern, new) for pattern, new in (
    # Godot 3.
    (r"^(\s*)export\s*\(\s*(\w+)\s*(?:,([^)]*))?\)\s*(var\s+\w+)", _shown),
    (r"^(\s*)export\s+(?=var\b)", r"\1@export "),
    (r"^(\s*)((?:export\s+)?)onready\s+(?=var\b)", r"\1\2@onready "),
    (r"^tool(?=\s*$)", "@tool"),
    (r"\byield\s*\(\s*(.+?)\s*,\s*[\"'](\0+)[\"']\s*\)", lambda m, line: f"await {line[slice(*m.span(1))]}" + ("" if line[slice(*m.span(2))] == "completed" else "." + _signal(line[slice(*m.span(2))]))),
    (r"\bconnect\s*\(\s*[\"'](\0+)[\"']\s*,\s*([^,]+?)\s*,\s*[\"'](\0+)[\"']\s*(?:,\s*\[([^\]]*)\]\s*)?(?:,\s*([\w.]+)\s*)?\)", _connected),
    # Python, C#, C++ and JavaScript.
    (r"^(\s*)//+(?=[^/])", r"\1#"),
    (r";?\s*(?<![:/])//(?=\s)", "  #"),
    (r"^(\s*(?:static\s+)?)(?:def|function|fn|fun)\s+(?=\w+\s*\()", r"\1func "),
    (r"\belse\s+if\b|\belseif\b|\belsif\b", "elif"),
    (r"([!=]=)=", r"\1"),
    (r"^(\s*)(?:([\w.\[\]$]+)\s*\+\+|\+\+\s*([\w.\[\]$]+))\s*;?(?=\s*$)", r"\1\2\3 += 1"),
    (r"^(\s*)(?:([\w.\[\]$]+)\s*--|--\s*([\w.\[\]$]+))\s*;?(?=\s*$)", r"\1\2\3 -= 1"),
    (r"^(\s*)(?:let|auto)\s+(?:mut\s+)?(?=\w)", r"\1var "),
    (r"(?<![\w.])(\d+\.\d+)f\b", r"\1"),
    (r"(?<![\w.])(\d+)f\b", r"\1.0"),
    (r"\bnew\s+(\w+)\s*\(", r"\1.new("),
    (r"^(\s*)print\s+(?![(=.,)\]])(.+?)(?=\s*$)", r"\1print(\2)"),
    (r"^(\s*)for\s*\(\s*(?:int|var|let|auto)?\s*(\w+)\s*=\s*0\s*;\s*\2\s*<\s*([^;]+?)\s*;\s*(?:\2\s*\+\+|\+\+\s*\2|\2\s*\+=\s*1)\s*\)\s*:?(?=\s*$)", r"\1for \2 in \3:"),
    (r"^(\s*)for(?:each)?\s*\(\s*(?:var|let|auto|const)?\s*(\w+)\s+(?:in|of)\s+(.+?)\s*\)\s*:?(?=\s*$)", r"\1for \2 in \3:"),
    (r"^(\s*)(int|float|double|bool|boolean|string|String|Vector[23])\s+(\w+)(\s*=(?!=)\s*.+?)?\s*;?(?=\s*$)", lambda m, line: f"{m[1]}var {m[3]}: {_TYPES.get(m[2], m[2])}{line[slice(*m.span(4))] if m[4] else ''}"),
    (r"(?<![\w\"'])f([\"'])(\0*)\1", _with_values),
    (r"^(\s*(?:return|(?:var\s+)?[\w.]+\s*(?::\s*\w+\s*)?:?[-+*/]?=(?!=))\s*)([^?]+?)\s*\?\s*([^?]+?)\s*:\s*([^:?]+?)\s*;?(?=\s*$)", r"\1\3 if \2 else \4"),
    (r"^(\s*(?:if|elif|while)\b.*?)\s+then\s*:?(?=\s*$)", r"\1:"),
)]


def _swap(line: str, bare: str, pattern: str, new: str | Callable[[re.Match[str], str], str | None]) -> str:
    """The line with every place that fits written anew. It is looked for where nothing is in a text or a comment."""
    for m in reversed(list(re.finditer(pattern, bare))):
        if isinstance(new, str):
            said: str | None = re.sub(r"\\(\d)", lambda g: line[slice(*m.span(int(g[1])))] if m[int(g[1])] is not None else "", new)
        else:
            said = new(m, line)
        if said is not None:
            line = line[:m.start()] + said + line[m.end():]
    return line


def _with_colon(line: str) -> str:
    bare = plain(line)
    end = len(bare.rstrip())
    return _translated(line[:end] + ":" + line[end:], bare[:end] + ":" + bare[end:]) if not bare.rstrip().endswith((":", "\\", ",", "(")) else line


def _translated(line: str, bare: str) -> str:
    for pattern, new in _LINES:
        after = _swap(line, bare, pattern, new)
        if after != line:
            line, bare = after, plain(after)
    return line


# --------------------------------------------------------------------------------------------------------------------------
# One mistake in one line that the engine names.

def _text_and_number(line: str, bare: str) -> str:
    """"Score: " + score as "Score: " + str(score)."""
    many = rf"{_ONE}(?:\s*[*/]\s*{_ONE})*"
    for pattern, new in ((rf"(?<=[\"'])(\s*\+\s*)(?!str\()(?![\"'])({many})", r"\1str(\2)"), (rf"(\+=\s*)(?!str\()(?![\"'])({many})(?=\s*$)", r"\1str(\2)"), (rf"(?<![\w.\"')\]$%/])(?!str\()({_ONE})(?=\s*\+\s*[\"'])", r"str(\1)")):
        found = re.search(pattern, bare)
        if found:
            return line[:found.start()] + re.sub(r"\\(\d)", lambda g: line[slice(*found.span(int(g[1])))], new) + line[found.end():]
    if len(re.findall(r"(?<![+=])\+(?![=+])", bare)) == 1:
        return _swap(line, bare, rf"(\+\s*)(?!str\()(?![\"'])({many})", r"\1str(\2)")
    return line


def _split(text: str) -> list[str]:
    """Arguments, separated by commas that aren't in brackets."""
    found, depth = [""], 0
    for letter in text:
        depth += (letter in "([{") - (letter in ")]}")
        if letter == "," and depth == 0:
            found.append("")
        else:
            found[-1] += letter
    return [f.strip() for f in found] if text.strip() else []


def _like_the_class(line: str, bare: str, classes: dict[str, Any], name: str) -> str:
    """func _process(): as func _process(_delta: float) -> void:"""
    said = next((i["signature"] for c in ("Node", *classes) for i in classes[c]["items"] if i["name"] == name and i["kind"] == "methods" and "virtual" in i["signature"]), "")
    asked = re.search(r"\((.*)\)\s*(?:const\s*)?->\s*([\w\[\]]+)|\((.*)\)", said)
    given = re.match(rf"^(\s*func\s+{name}\s*)\((.*)\)\s*(?:->\s*[\w\[\].]+\s*)?(?=:)", bare)
    if not asked or not given:
        return line
    wanted, own = _split(asked[1] or asked[3] or ""), _split(line[slice(*given.span(2))])
    if len(own) > len(wanted) or any("=" in p for p in own):
        return line
    done = []
    for number, one in enumerate(wanted):
        arg, _, kind = one.partition(":")
        kind = kind.partition("=")[0].strip()
        mine = own[number].partition(":")[0].strip() if number < len(own) else f"_{arg.strip()}"
        done.append(f"{mine}: {kind}")
    return f"{line[:given.end(1)]}({', '.join(done)}) -> {asked[2] or 'void'}{line[given.end():]}"


def _with_tabs(text: str) -> str:
    """Every line that begins with spaces begins with tabs. Lines within brackets and long texts stay as they are."""
    lines, bare = text.split("\n"), plain(text).split("\n")
    depth, inside, begins = 0, False, []
    for line, clear in zip(lines, bare):
        begins.append(depth == 0 and not inside and line.strip() != "")
        depth = max(0, depth + sum(clear.count(c) for c in "([{") - sum(clear.count(c) for c in ")]}"))
        inside ^= (clear.count('"""') + clear.count("'''")) % 2 == 1
    widths = {len(line) - len(line.lstrip(" ")) for line, first in zip(lines, begins) if first} - {0}
    unit = next((n for n in (4, 3, 2) if widths and all(w % n == 0 for w in widths)), 4)
    for number, first in enumerate(begins):
        if first:
            space = re.match(r"[ \t]*", lines[number])[0]  # type: ignore[index]
            lines[number] = "\t" * (space.count("\t") + space.count(" ") // unit) + lines[number][len(space):]
    return "\n".join(lines)


class _Repairs:
    def __init__(self, engine: str, project: Path):
        self.engine, self.project = engine, project
        self.files = ["res://" + path.relative_to(project).as_posix() for path in _walk(project)]
        self._classes: dict[str, Any] | None = None

    @property
    def classes(self) -> dict[str, Any]:
        if self._classes is None:
            self._classes = api.load(self.engine)
        return self._classes

    def read(self, file: str) -> str:
        with open(self.project / file[6:], encoding="utf-8", newline="") as opened:
            return opened.read()

    def moved(self, path: str) -> str:
        """Where a file is that isn't there: the only one with that name, or with one typing error in it."""
        name = posixpath.basename(path).lower()
        same = [f for f in self.files if posixpath.basename(f).lower() == name and f != path]
        if not same:
            same = [f for f in self.files if posixpath.dirname(f) == posixpath.dirname(path) and certain_path(path, f)]
        return same[0] if len(same) == 1 else ""

    def of(self, file: str, problems: list[dict[str, Any]]) -> list[Change]:
        """What to change in one file."""
        try:
            text = self.read(file)
        except (OSError, UnicodeDecodeError):
            return []
        lines = [line.rstrip("\r") for line in text.split("\n")]
        found: list[Change] = []
        if file.endswith(".gd"):
            bare = [line.rstrip("\r") for line in plain(text).split("\n")]
            for p in problems:
                number = p.get("line", 0)
                if not 0 < number <= len(lines):
                    continue
                if re.search(r"for indentation instead of|Mixed use of tabs and spaces", p["message"]):
                    return [Change(0, _with_tabs(text).split("\n"), p["message"])]
                if any(c.line == number for c in found):
                    continue
                new, name = self._script(p, lines[number - 1], bare[number - 1], lines)
                if name.startswith("@"):  # It is about another line.
                    number, name = int(name[1:]), ""
                if new is not None and new != [lines[number - 1]]:
                    found.append(Change(number, new, p["message"], name))
            if any(p["code"] == "script_error" and re.search(r"Expected |Unexpected |was removed in Godot 4|Used |Unterminated|\"connect\(\)\"|as \"int\"", p["message"]) for p in problems):
                done = {c.line for c in found}
                for number, line in enumerate(lines, 1):
                    after = _translated(line, bare[number - 1]) if number not in done else line
                    if after != line:
                        found.append(Change(number, [after], "Parse Error: Expected"))
        else:
            for p in problems:
                self._scene(p, lines, found)
        return found

    def _script(self, p: dict[str, Any], line: str, bare: str, lines: list[str]) -> tuple[list[str] | None, str]:
        message, hint = p["message"], p.get("hint", "")
        code = p["code"]
        if code == "script_never_called":
            name = re.match(r"Nothing calls (\w+)", message)
            meant = re.fullmatch(r"Did you mean (\w+)\(\)\?", hint)
            if name and meant and certain(name[1], meant[1]):
                return [_swap(line, bare, rf"\bfunc\s+{name[1]}\b", f"func {meant[1]}")], meant[1]
        elif code == "script_unknown_member":  # A function, or something of a node. A dictionary can have any name, and what else it is asked of may be one.
            name = re.match(r"Nothing in this game or the engine has (a function )?(?:a )?\"(\w+)\"", message)
            meant = re.match(r"Did you mean (\w+)\?|\w+ is a name of Godot 3. Now it is (?:\w+\.)?(\w+)", hint)
            if name and meant and name[2] not in _LEFT_ALONE:
                place = rf"(?<=\.){name[2]}(?=\s*\()" if name[1] else rf"((?:\$(?:[\w%/]+|[\"']\0+[\"'])|(?<![\w)\]%])%\w+|\bget_(?:parent|tree|viewport|window)\(\)|\bself)\.){name[2]}\b"
                return [_swap(line, bare, place, (meant[1] or meant[2]) if name[1] else rf"\1{meant[1] or meant[2]}")], meant[1] or meant[2]
        elif code in ("script_node_missing", "script_action_missing", "script_file_missing") or "Preload file" in message:
            wrong = re.search(r"unique name %(.+)\.$|^There is no file (.+)\.$|\"(.+?)\"", message)
            meant = re.fullmatch(r"Did you mean \"(.+)\"\?", hint)
            old = next((g for g in wrong.groups() if g), "") if wrong else ""
            new = self.moved(old) if old.startswith("res://") else meant[1] if meant else ""
            if old and new and (old.startswith("res://") or (certain if code == "script_action_missing" else certain_path)(old, new)):
                after = re.sub(rf"(?<=[\"']){re.escape(old)}(?=[\"'])|(?<=[$%]){re.escape(old)}(?![\w/])", lambda _: new, line)
                if re.search(rf"\$%?{re.escape(new)}", after) and not re.fullmatch(r"%?\w+(/%?\w+)*", new):
                    after = after.replace(f"${new}", f'$"{new}"')
                return [after], new
        elif code == "script_error":
            return self._error(p, line, bare, lines)
        return None, ""

    def _error(self, p: dict[str, Any], line: str, bare: str, lines: list[str]) -> tuple[list[str] | None, str]:
        message = p["message"]
        if found := re.search(r"Cannot infer the type of \"(\w+)\"|being inferred from a Variant value", message):
            return [_swap(line, bare, rf"(\b{found[1] or 'var +' + chr(92) + 'w+'}\s*):=", r"\1=")], ""
        if re.search(r"Invalid operands \"(String\" and \"(?!String)|(?!String\")\w+\" and \"String)", message) and "\"+\"" in message:
            return [_text_and_number(line, bare)], ""
        if found := re.search(r"Function \"(\w+)\(\)\" is a coroutine", message):
            return [_swap(line, bare, rf"(?<![\w.$%/])((?:[$%]?[\w/]+(?:\([^()]*\))?\.)*{found[1]}\s*\()", r"await \1")], ""
        if found := re.search(r"signature doesn't match the parent\. Parent signature is \"(\w+)\(", message):
            return [_like_the_class(line, bare, self.classes, found[1])], ""
        if "Too many arguments for \"move_and_slide()\"" in message:
            found = re.match(r"^(\s*)(?:([\w.]+)\s*=\s*)?move_and_slide\s*\((.*)\)(?:\.[xyz])?\s*;?\s*$", bare)
            if not found:
                return None, ""
            given = _split(line[slice(*found.span(3))])[0]
            return ([f"{found[1]}velocity = {given}"] if given != "velocity" else []) + [f"{found[1]}move_and_slide()"], ""
        if "Member \"velocity\" redefined" in message and re.match(r"^var\s+velocity\s*(:\s*Vector[23])?\s*(:?=\s*Vector[23](\.ZERO|\([\s0.,]*\)))?\s*;?\s*$", bare):
            return [], ""
        if "Unexpected \"Indent\"" in message:  # The line above it lacks its colon.
            above = next((n for n in range(p["line"] - 2, -1, -1) if lines[n].strip()[:1] not in ("", "#")), -1)
            return ([_with_colon(lines[above])], f"@{above + 1}") if above >= 0 and re.match(r"\s*(static\s+)?func\b", lines[above]) else (None, "")
        if re.search(r"Expected \":\" after \"else\"\.|Expected \":\".* found \"Newline\"", message):
            return [_with_colon(line)], ""
        return self._name(p, line, bare)

    def _name(self, p: dict[str, Any], line: str, bare: str) -> tuple[list[str] | None, str]:
        found = next((m for m in (part.search(p["message"]) for part in hints._MISSING) if m), None)
        if not found:
            return None, ""
        name, base = found["name"], hints.base_of(found, line)
        if name in _LEFT_ALONE:
            return None, ""
        call = False
        same = others.MEMBERS.get(base, {}).get(name, "")
        meant = re.search(r"Did you mean (\w+)\?", p.get("hint", ""))
        if re.fullmatch(r"\w+(\(\))?", same):
            new, call = same.removesuffix("()"), same.endswith("()")
        elif name in OLD:
            of, _, new = OLD[name].rpartition(".")
            new = OLD[name] if not base or base == "self" and of in ("JSON", "Time") else new
        elif re.fullmatch(r"\w+", others.LANGUAGE.get(name, "")):
            new = others.LANGUAGE[name]
        elif meant and certain(name, meant[1]):
            new = meant[1]
        else:
            return None, ""
        dot = r"(?<=\.)" if base not in ("", "self") else r"(?<![\w.])"
        places = list(re.finditer(rf"{dot}{name}\b", bare))
        before = {re.search(r"[\w.\])]*$", bare[:m.start()])[0] for m in places}  # type: ignore[index]
        if not places or len(before) > 1 and base not in ("", "self"):
            return None, ""  # Of two things with that name, only one is wrong.
        for m in reversed(places):
            line = line[:m.start()] + new + ("()" if call and not bare[m.end():].lstrip().startswith("(") else "") + line[m.end():]
        return [line], new.rpartition(".")[2]

    def _scene(self, p: dict[str, Any], lines: list[str], found: list[Change]) -> None:
        message, number = p["message"], p.get("line", 0)
        if gone := re.search(r"referenced non-existent resource at: (.+?)\.?$|^(res://.+) is called res://", message):
            old = gone[1] or gone[2]
            new = self.moved(old)
            for at, line in enumerate(lines, 1):
                if new and line.startswith("[ext_resource") and f'path="{old}"' in line:
                    found.append(Change(at, [re.sub(r' uid="[^"]*"', "", line).replace(f'path="{old}"', f'path="{new}"')], message, new))
            return
        if unknown := re.search(r"invalid UID: (uid://\w+) - using text path instead", message):
            for at, line in enumerate(lines, 1):
                if line.startswith("[ext_resource") and f' uid="{unknown[1]}"' in line:
                    found.append(Change(at, [line.replace(f' uid="{unknown[1]}"', "")], message))
            return
        if not 0 < number <= len(lines):
            return
        line, new = lines[number - 1], ""
        meant = re.fullmatch(r"Did you mean \"(.+)\"\?", p.get("hint", ""))
        wrong = re.search(r"no (?:property|class|signal|function) \"(.+?)\"|^The parent \"(.*?)\"| is (from|to) \"(.*?)\"", message)
        if p["code"] == "scene_wrong_script":
            fits = re.match(r"\S+ extends (\w+), but this is an? (\w+)", message)
            if fits and fits[2] in api._parents(self.classes, fits[1]):
                at = next((n for n in range(number - 1, -1, -1) if lines[n].startswith("[node ")), -1)
                if at >= 0 and f'type="{fits[2]}"' in lines[at]:
                    found.append(Change(at + 1, [lines[at].replace(f'type="{fits[2]}"', f'type="{fits[1]}"')], message))
            return
        if not meant or not wrong:
            return
        old, known = wrong[1] or wrong[2] or wrong[4] or "", OLD.get(wrong[1] or "", "").rpartition(".")[2]
        if p["code"] == "scene_unknown_property":
            if known == meant[1] or certain(old, meant[1]):
                new = re.sub(rf"^{re.escape(old)}(?=\s*=)", meant[1], line)
        elif p["code"] == "scene_unknown_type":
            if known == meant[1] or certain(old, meant[1]):
                new = line.replace(f'type="{old}"', f'type="{meant[1]}"')
        elif p["code"] in ("scene_unknown_signal", "scene_unknown_method"):
            if certain(old, meant[1]):
                what = "signal" if p["code"].endswith("signal") else "method"
                new = line.replace(f'{what}="{old}"', f'{what}="{meant[1]}"')
        elif p["code"] in ("scene_parent_missing", "scene_node_missing") and certain_path(old, meant[1]):
            what = wrong[3] or "parent"
            new = line.replace(f'{what}="{old}"', f'{what}="{meant[1]}"')
        if new and new != line and not any(c.line == number for c in found):
            found.append(Change(number, [new], message, meant[1]))


# --------------------------------------------------------------------------------------------------------------------------

@dataclass
class _Tried:
    before: str  # The whole file.
    changes: list[Change]


def _applied(text: str, changes: list[Change]) -> str:
    lines = text.split("\n")
    for change in sorted(changes, key=lambda c: -c.line):
        if change.line == 0:
            return "\n".join(change.new)
        end = "\r" if lines[change.line - 1].endswith("\r") else ""
        lines[change.line - 1:change.line] = [new + end for new in change.new]
    return "\n".join(lines)


def _failed(change: Change, at: int, problems: list[dict[str, Any]]) -> bool:
    for p in problems:
        if p["code"] in ("script_error", "engine_error", "engine_warning") or p["code"].startswith(("scene_", "script_")):
            if change.line == 0 and "indent" in p["message"].lower():
                return True
            if change.line and p.get("line") == at and (p["message"] == change.because or change.name and f'"{change.name}' in p["message"] or change.because.startswith("Parse Error: Expected") and hints._SYNTAX.search(p["message"])):
                return True
    return False


def fix(engine: str, project: Path, check: Callable[[], Result]) -> Result:
    """Repairs, and gives the last answer of check. What was changed is in data.fixed."""
    refused: set[tuple[str, str, str]] = set()  # File, the line as it was, and as it didn't help.
    fixed: dict[str, list[dict[str, Any]]] = {}
    tried: dict[str, _Tried] = {}
    answer = check()
    for number in range(_ROUNDS):
        repairs = _Repairs(engine, project)
        # First what the last round did. A line that is still wrong gets back what it was.
        back = False
        for file, one in tried.items():
            good, moved = [], 0
            of_file = [p for p in answer.problems if p.get("file") == file]
            for change in sorted(one.changes, key=lambda c: c.line):
                if _failed(change, change.line + moved, of_file):
                    refused.add((file, _line(one.before, change.line), "\n".join(change.new)))
                else:
                    good.append(change)
                    moved += len(change.new) - 1 if change.line else 0
            if len(good) < len(one.changes):
                back = True
                _write(project / file[6:], _applied(one.before, good))
            _remember(fixed.setdefault(file, []), one.before, good)
        tried = {}
        if back:
            answer = check()
        if number == _ROUNDS - 1:
            break
        for file, problems in _by_file(answer.problems).items():
            changes = repairs.of(file, problems)
            if changes:
                before = repairs.read(file)
                changes = [c for c in changes if (file, _line(before, c.line), "\n".join(c.new)) not in refused]
                if changes:
                    tried[file] = _Tried(before, changes)
                    _write(project / file[6:], _applied(before, changes))
        if not tried:
            break
        answer = check()
    answer.data["fixed"] = [{"file": file, **one} for file in sorted(fixed) for one in fixed[file]]
    return answer


def certain_ones(engine: str, project: Path, problems: list[dict[str, Any]]) -> bool:
    """Whether fix() would try something."""
    repairs = _Repairs(engine, project)
    return any(repairs.of(file, of_file) for file, of_file in _by_file(problems).items())


def _by_file(problems: list[dict[str, Any]]) -> dict[str, list[dict[str, Any]]]:
    found: dict[str, list[dict[str, Any]]] = {}
    for p in problems:
        if p.get("file", "").endswith((".gd", ".tscn", ".tres")):
            found.setdefault(p["file"], []).append(p)
    return found


def _line(text: str, line: int) -> str:
    return text.split("\n")[line - 1].rstrip("\r") if line else ""


def _write(path: Path, text: str) -> None:
    with open(path, "w", encoding="utf-8", newline="") as opened:
        opened.write(text)


def _remember(known: list[dict[str, Any]], before: str, changes: list[Change]) -> None:
    """A line that was changed twice is told once, and the numbers are those of the file as it is in the end."""
    moved = 0
    for change in sorted(changes, key=lambda c: c.line):
        at = change.line + moved
        if change.line == 0:
            known.append({"line": 1, "was": "spaces and tabs at the beginning of lines", "now": "tabs"})
            continue
        was, now = _line(before, change.line).strip(), "\n".join(line.strip() for line in change.new)
        same = next((k for k in known if k["line"] == at and k["now"] == was), None)
        if same:
            same["now"] = now
        delta = len(change.new) - 1
        for k in known:
            if k["line"] > at:
                k["line"] += delta
        if not same:
            known.append({"line": at, "was": was, "now": now})
        moved += delta
    known[:] = sorted((k for k in known if k["was"] != k["now"]), key=lambda k: k["line"])
