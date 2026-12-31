"""Stops a game at a line and tells what every variable is there, and what each next line changes.

Uses the debugger that Godot has on standard input and output (--debug), so no editor is needed and no port is opened.
"""

from __future__ import annotations

import json
import queue
import re
import time
from pathlib import Path
from typing import Any

from .project import FPS, HARNESS, Game, ensure_imported, wrong_step
from .result import EXIT_USAGE, Result, Stop

MOST_CHARACTERS = 200  # Of one value.
MOST_NAMES = 40  # Of one object or function.
MOST_CALLS = 8  # Of the stack.
MOST_EXPRESSION = 900  # Bytes, so that it fits in there with what is put around it.
_END = "@@"  # No command of the debugger. What it answers to that ends the answer before it.
_WRONG = 'Error: Invalid command, enter "help" for assistance.'
_VALUE = "@@V|"
_CALL = re.compile(r"^[* ]Frame (\d+) - (.*):(-?\d+) in function '(.*)'$")
_FUNCTION = re.compile(r"^(\s*)(?:static\s+)?func\s+(\w+)\s*\(")
_NO_STATEMENT = re.compile(r"^\s*(?:#.*|@\w+.*|else\s*:.*|)$")
_PART = re.compile(r"""[ \t]*(?:(?P<name>[A-Za-z_]\w*)|(?P<value>\d+(?:\.\d+)?|"[^"\\\n]*"|'[^'\\\n]*')|(?P<sign>==|!=|<=|>=|&&|\|\||[-+*/%<>!.()\[\]]))""")


def only_looks(text: str) -> bool:
    """Whether an expression only reads: names, parts of them, numbers, texts and signs, and no call of a function."""
    at, before = 0, ""
    text = text.strip()
    while at < len(text):
        part = _PART.match(text, at)
        if part is None or part["sign"] == "(" and (before in (")", "]") or re.fullmatch(r"[A-Za-z_]\w*", before) and before not in ("and", "or", "not", "in")):
            return False
        before, at = part[0].strip(), part.end()
    return bool(text)


class Place:
    """A line to stop at: player.gd:42, or player.gd:jump for the first line of a function."""

    def __init__(self, project: Path, text: str):
        file, _, where = text.strip().removeprefix("res://").rpartition(":")
        path = project / file
        if not file or not where:
            raise Stop("usage", f"'{text}' is not a place.", "Write it as player.gd:42, or player.gd:jump for the beginning of a function.", EXIT_USAGE)
        if path.suffix == ".cs" and path.is_file():
            raise Stop("usage", "Godot can only stand still in GDScript, and this is C#.", "--changes Player:Name follows a value, also of a script in C#. Or print it with GD.Print().", EXIT_USAGE)
        if path.suffix != ".gd" or not path.is_file() or project not in path.resolve().parents:
            near = [p.relative_to(project).as_posix() for p in project.rglob(Path(file).name) if ".godot" not in p.parts]
            raise Stop("place_unknown", f"There is no script {file} in the project.", f"Did you mean {near[0]}:{where}?" if near else "The path begins at the folder with project.godot.", EXIT_USAGE)
        self.file, self.lines = f"res://{file}", path.read_text(encoding="utf-8-sig", errors="replace").splitlines()
        self.reached = self.called = 0
        self.function, self.begin = "", 0
        if where.isdigit():
            self.line = self._statement(int(where))
            self._find_function()
        else:
            found = [n for n, line in enumerate(self.lines, 1) if (m := _FUNCTION.match(line)) and m[2] == where]
            if not found:
                names = [m[2] for line in self.lines if (m := _FUNCTION.match(line))]
                raise Stop("place_unknown", f"There is no function {where} in {file}.", f"It has: {', '.join(names[:30])}." if names else "It has no functions.", EXIT_USAGE)
            self.function, self.begin = where, self._first(found[0])
            self.line = self.begin

    def _statement(self, line: int) -> int:
        """That line, or the next one that does something."""
        number = line
        while number <= len(self.lines) and _NO_STATEMENT.match(self.lines[number - 1]):
            number += 1
        if not 1 <= line <= len(self.lines) or number > len(self.lines):
            raise Stop("place_unknown", f"{self.file} has {len(self.lines)} lines, and nothing happens at or after line {line}.", exit_code=EXIT_USAGE)
        if _FUNCTION.match(self.lines[number - 1]):
            return self._first(number)
        if not self.lines[number - 1][:1].isspace():
            raise Stop("place_unknown", f"{self.file}:{number} is outside of a function: {self.lines[number - 1].strip()[:80]}", "Choose a line inside a function, or name the function: player.gd:_ready.", EXIT_USAGE)
        return number

    def _first(self, line: int) -> int:
        """The first statement of the function that begins at this line."""
        depth, number = 0, line
        while number <= len(self.lines):  # Its arguments can take several lines.
            text = re.sub(r"\"[^\"]*\"|'[^']*'|#.*", "", self.lines[number - 1])
            depth += sum(text.count(c) for c in "([{") - sum(text.count(c) for c in ")]}")
            if depth <= 0:
                if not text.rstrip().endswith(":"):
                    return number  # All of it is on one line.
                break
            number += 1
        number += 1
        while number <= len(self.lines) and _NO_STATEMENT.match(self.lines[number - 1]):
            number += 1
        return min(number, len(self.lines))

    def _find_function(self) -> None:
        indent = len(self.lines[self.line - 1]) - len(self.lines[self.line - 1].lstrip())
        for number in range(self.line, 0, -1):
            found = _FUNCTION.match(self.lines[number - 1])
            if found and (len(found[1]) < indent or number == self.line):
                self.function, self.begin = found[2], self._first(number)
                return

    def __str__(self) -> str:
        return f"{self.file}:{self.line}"


class Debugger:
    """One run of the game that can be stopped."""

    def __init__(self, engine: str, project: Path, job: dict[str, Any], result: Result, places: list[Place], *, size: str, timeout: float, arguments: list[str] | None = None):
        self.project, self.result, self.timeout = project, result, timeout
        self.until = time.monotonic() + timeout
        if arguments is None:
            lines = sorted({f"{p.file}:{line}" for p in places for line in (p.line, p.begin) if line})
            arguments = ["--debug", *(["--breakpoints", ",".join(lines).replace(" ", "%20")] if lines else [])]
        self.game = Game(engine, project, job, result, size=size, arguments=arguments)
        self.texts: dict[str, list[str]] = {}
        self.prefix_is_set = False

    def _line(self) -> str | None:
        """The next line, or None when the game has ended."""
        left = self.until - time.monotonic()
        try:
            if left <= 0:
                raise queue.Empty
            line = self.game.lines.get(timeout=left)
        except queue.Empty:
            raise TimeoutError from None
        return None if line is None else re.sub(r"^(?:debug> )+", "", line.rstrip("\r\n"))

    def wait(self) -> tuple[str, Any]:
        """Lets the game go on until something happens: ("stop", why), ("message", what the harness says) or ("ended", None)."""
        while True:
            line = self._line()
            if line is None:
                self.game.log.close()
                return "ended", None
            if not line.startswith("Debugger Break, Reason: '"):
                message = self.game.log.feed(line)
                if message is not None:
                    return "message", message
                continue
            self.game.log.close()
            why = [line.removeprefix("Debugger Break, Reason: '")]
            while (line := self._line()) is not None and not line.startswith("Enter \"help\""):
                if not _CALL.match(line):
                    why.append(line)
            if not self.prefix_is_set:  # So that a value of several lines can be told from the next name.
                self.write(f"set variable_prefix={_VALUE}")
                self.prefix_is_set = True
            return "stop", "\n".join(why).removesuffix("'")

    def write(self, *commands: str) -> None:
        self.game.tell(*commands)

    def ask(self, *commands: str) -> list[list[str]]:
        """What the debugger says to each command, while the game stands still."""
        self.write(*(x for c in commands for x in (c, _END)))
        answers = []
        for _ in commands:
            answer: list[str] = []
            while (line := self._line()) != _WRONG:
                if line is None:
                    raise EOFError
                answer.append(line)
            answers.append(answer)
        return answers

    def look_up(self, *expressions: str, frame: int = 0) -> list[tuple[bool, str]]:
        """The value of each as text, and whether it could be read."""
        answers = self.ask(f"fr {frame}", *(f"p str({e}).json_escape()" for e in expressions))[1:]
        found = []
        for answer in answers:
            try:
                found.append((True, short(json.loads('"' + json.loads(answer[-1]) + '"', strict=False))))
            except (IndexError, ValueError, TypeError):  # null instead of a text: it went wrong.
                found.append((False, answer[0].removeprefix("ERROR: ") if answer and answer[0].startswith("ERROR: ") else ""))
        return found

    def holds(self, condition: str) -> tuple[bool, str]:
        read, value = self.look_up(f"({condition})")[0]
        return read and value not in ("false", "0", "0.0", "", "<null>"), "" if read else value or "it can't be read here"

    def text(self, file: str, line: int) -> str:
        if file not in self.texts:
            try:
                self.texts[file] = (self.project / file.removeprefix("res://")).read_text(encoding="utf-8-sig", errors="replace").splitlines()
            except OSError:
                self.texts[file] = []  # Such as a script inside a scene.
        lines = self.texts[file]
        return lines[line - 1].strip() if 0 < line <= len(lines) else ""

    def calls(self) -> list[dict[str, Any]]:
        """The functions that are being called, the innermost first. Without ours."""
        own = HARNESS.as_posix()
        found = []
        for line in self.ask("bt")[0]:
            m = _CALL.match(line)
            if m and m[2].replace("\\", "/") != own:
                found.append({"function": m[4], "file": m[2], "line": int(m[3]), "text": self.text(m[2], int(m[3])), "number": int(m[1])})
        return found

    def variables(self, calls: list[dict[str, Any]]) -> None:
        """Adds the values of the variables to these calls. Those of an object are told once."""
        questions: list[str] = []
        for call in calls:
            questions += [f"fr {call['number']}", "lv", "mv", "p str(self).json_escape()"]
        answers = self.ask(*questions) if questions else []
        told = set()
        for call, i in zip(calls, range(0, len(answers), 4)):
            call["variables"] = _values(answers[i + 1])
            try:
                me = json.loads(answers[i + 3][-1])
            except (IndexError, ValueError):
                me = None
            if isinstance(me, str):
                call["self"] = me
                if me not in told:
                    call["members"] = _values(answers[i + 2])
                told.add(me)


def short(text: str) -> str:
    text = "null" if text == "<null>" else text
    return text if len(text) <= MOST_CHARACTERS else f"{text[:MOST_CHARACTERS]}... ({len(text)} characters)"


def _values(lines: list[str]) -> dict[str, str]:
    found: dict[str, list[str]] = {}
    name = ""
    for line in lines:
        if line.startswith(_VALUE) and name:
            found[name].append(line[len(_VALUE):])
        elif line.endswith(":"):
            name = line[:-1]
            found[name] = []
    names = [n for n in found if not n.startswith("@")]
    values = {n: short("\n".join(found[n])) for n in names[:MOST_NAMES]}
    if len(names) > MOST_NAMES:
        values["..."] = f"and {len(names) - MOST_NAMES} more; name the ones you need in --watch"
    return values


def _without_empty(call: dict[str, Any]) -> dict[str, Any]:
    return {k: v for k, v in call.items() if k != "number" and v not in ("", {})}


class Run:
    """What is looked for, and what was found."""

    def __init__(self, debugger: Debugger, places: list[Place], *, when: str, watch: list[str], hits: int, trace: int, into: bool):
        self.debugger, self.places, self.when, self.watch = debugger, places, when, watch
        self.hits, self.trace, self.into = hits, trace, into
        self.stops: list[dict[str, Any]] = []
        self.condition_wrong = ""
        self.ended = False

    @property
    def enough(self) -> bool:
        return len(self.stops) >= self.hits

    def go(self) -> dict[str, Any] | None:
        """Goes on until the harness says something. Nothing when the game has ended, or when enough was seen."""
        while True:
            kind, what = self.debugger.wait()
            while kind == "stop":  # Following the lines after a stop can end in the next one.
                followed = self._stopped(what)
                if self.enough:
                    return None
                if followed is None:
                    self.debugger.write("c")
                    break
                kind, what = followed
            if kind == "message" and what.get("event") not in ("test", "tested"):
                return what
            if kind == "ended":
                self.ended = True
                return None

    def _stopped(self, why: str) -> tuple[str, Any] | None:
        d = self.debugger
        calls = d.calls()
        if not calls:
            return None
        if why.startswith("Breakpoint"):
            here = [p for p in self.places if p.file == calls[0]["file"]]
            for p in here:
                p.called += p.begin == calls[0]["line"]
            here = [p for p in here if p.line == calls[0]["line"]]
            for p in here:
                p.reached += 1
            if not here and why == "Breakpoint":
                return None  # Only to count the calls of a function.
            if self.when:
                good, wrong = d.holds(self.when)
                self.condition_wrong = wrong
                if not good:
                    return None
        d.variables(calls[:MOST_CALLS])
        stop: dict[str, Any] = {"why": "line" if why.startswith("Breakpoint") else "error"}
        if stop["why"] == "error":
            stop["message"] = why
        read, frame = d.look_up("get_tree().frame")[0]
        if read and frame.isdigit():
            stop["frame"] = int(frame)
        if self.watch:
            stop["watch"] = self._watched()
        stop["calls"] = [_without_empty(c) for c in calls[:MOST_CALLS]]
        if len(calls) > MOST_CALLS:
            stop["more_calls"] = len(calls) - MOST_CALLS
        self.stops.append(stop)
        if self.trace and stop["why"] == "line":
            return self._follow(stop, calls)
        return None

    def _watched(self) -> dict[str, str]:
        return {name: value if read else f"can't be read here: {value}".removesuffix(": ") for name, (read, value) in zip(self.watch, self.debugger.look_up(*self.watch))}

    def _follow(self, stop: dict[str, Any], calls: list[dict[str, Any]]) -> tuple[str, Any] | None:
        """Runs line by line. What a line changed is known at the next one."""
        d = self.debugger
        stop["then"] = []
        begin = [(c["file"], c["function"]) for c in reversed(calls)]
        whole = calls[-1]
        if "self" not in whole:
            d.variables([whole])
        # The variables of each function that is running, and the members of each object that was seen.
        known: dict[Any, dict[str, str]] = {}
        for i, call in enumerate(calls):
            known[len(calls) - i, call["function"]] = call.get("variables", {})
            if "members" in call:
                known[call["self"]] = call["members"]
        watched = stop.get("watch", {})
        for _ in range(self.trace):
            now = calls[0]
            stop["then"].append(step := {"line": now["line"], "text": now["text"]})
            if now["file"] != stop["calls"][0]["file"]:
                step["file"] = now["file"]
            d.write("s" if self.into else "n")
            kind, what = d.wait()
            if kind != "stop":
                stop["then_ended"] = "the function was done"
                return kind, what
            if not what.startswith("Breakpoint"):
                stop["then_ended"] = "an error"
                return kind, what
            depth = len(calls)
            calls = d.calls()
            chain = [(c["file"], c["function"]) for c in reversed(calls)]
            if calls:
                d.variables([calls[0], *([calls[-1]] if len(calls) > 1 else [])])
            if not calls or any(a != b for a, b in zip(chain, begin)) or calls[-1].get("self") != whole.get("self"):
                stop["then_ended"] = "the function was done"
                return None
            for p in self.places:  # A stop on the way is not told again, but it counts.
                p.reached += (p.file, p.line) == (calls[0]["file"], calls[0]["line"])
            key, me = (len(calls), calls[0]["function"]), calls[0].get("self", "")
            variables, members = calls[0].get("variables", {}), calls[0].get("members", {})
            if len(calls) > depth:
                step["calls"] = calls[0]["function"]
                known[key] = dict.fromkeys(variables, "null")  # So that its arguments are told.
            changed = {k: v for now, before in ((members, known.get(me)), (variables, known.get(key))) for k, v in now.items() if before is not None and before.get(k) != v}
            if self.watch:
                new = self._watched()
                changed.update({k: v for k, v in new.items() if watched.get(k) != v})
                watched = new
            if changed:
                step["changed"] = changed
            known[key], known[me] = variables, members
        stop["next_line"] = {"line": calls[0]["line"], "text": calls[0]["text"]}
        return None


def debug(result: Result, engine: str, project: Path, *, at: list[str], when: str, watch: list[str], hits: int, trace: int, into: bool, changes: str = "", every: int = 1, everything: bool = False, steps: list[dict[str, Any]], test: str, seconds: float, scene: str, seed: int, size: str, timeout: float) -> None:
    places = [Place(project, text) for text in at]
    if steps and test:
        raise Stop("usage", "--steps and --test don't go together.", "A test plays the game itself.", EXIT_USAGE)
    if changes and (places or watch):
        raise Stop("usage", "--changes doesn't go together with --at or --watch.", "It finds the place by itself.", EXIT_USAGE)
    if (when or trace) and not places:
        raise Stop("usage", "--when and --trace need a place to stop: --at.", "For example --at player.gd:_physics_process", EXIT_USAGE)
    for text in [*([when] if when else []), *(watch if places else [])]:
        if not only_looks(text):
            raise Stop("usage", f"'{text}' can't be used here: it may only look, and not call a function.", 'Names, parts of them, numbers, texts and signs, such as velocity.x < 0 and state == "run".', EXIT_USAGE)
        if len(text.encode()) > MOST_EXPRESSION:
            raise Stop("usage", f"'{text[:40]}...' is longer than {MOST_EXPRESSION} bytes.", "Look at its parts with several names in --watch.", EXIT_USAGE)
    for number, step in enumerate(steps):
        wrong = wrong_step(step) or ("save doesn't go together with debug." if step.get("cmd") == "save" else "")
        if wrong:
            raise Stop("usage", f"Step {number}: {wrong}", "See docs/playing.md.", EXIT_USAGE)
    ensure_imported(engine, project, timeout)
    mode = "test" if test else "play" if steps else "run"
    job = {"mode": mode, "scene": scene, "seed": seed, "filter": test, "frames": max(1, int(seconds * FPS)), "output": ""}
    looks = [{k: v for k, v in s.items() if k not in ("image", "strip", "describe", "layout")} for s in steps]
    if changes or watch and not places:
        from . import follow

        if changes:
            return follow.changes(result, engine, project, changes, hits=hits, job=job, steps=looks, size=size, timeout=timeout)
        return follow.table(result, engine, project, watch, every=every, everything=everything, job=job, steps=looks, size=size, timeout=timeout)
    debugger = Debugger(engine, project, job, result, places, size=size, timeout=timeout)
    run = Run(debugger, places, when=when, watch=watch, hits=hits, trace=trace, into=into)
    last: dict[str, Any] = {}
    try:
        waiting = looks
        while (message := run.go()) is not None:
            last = message
            if message["event"] == "fatal":
                raise Stop("harness_failed", message["message"])
            if message["event"] == "quit":
                result.problem("game_quit", f"The game quit by itself after {message['frames']} frames.", severity="warning", hint="Something in it calls get_tree().quit().")
            if mode == "play" and message["event"] in ("observation", "error"):
                debugger.game.send({"nodes": False, **waiting.pop(0)} if waiting else {"cmd": "quit"})
    except TimeoutError:
        result.problem("timeout", f"The game wasn't done within {timeout:.0f} seconds. The run was stopped.", hint="An endless loop: --at its first line with --trace 20 shows what it does. Or pass --timeout.")
    except EOFError:
        run.ended = True
    finally:
        if run.ended and not last:
            code = debugger.game.process.wait()
            result.problem("engine_stopped", f"The engine stopped early (exit code {code}).", hint="The last lines of the log are in data.log_tail.")
            result.data["log_tail"] = debugger.game.log.tail[-20:]
        debugger.game.stop()
    # A remark of the compiler about a script, which says nothing about what is looked for.
    result.problems = [p for p in result.problems if p["severity"] == "error" or p["code"] not in ("engine_warning", "gdscript_warning")]
    result.data["stops"] = run.stops
    if places:
        result.data["reached"] = {str(p): p.reached for p in places}
        _tell_missing(result, run, test)
    elif not run.stops:
        result.next.append(f'No script error. Stop at a line of your own: ./bouldercat debug "{project}" --at <script>:<line or function>')
    if run.stops and not trace and places:
        result.next.append("The same command with --trace 10 shows what the next lines change. The same seed gives the same game.")


def _tell_missing(result: Result, run: Run, test: str) -> None:
    if any(s["why"] == "line" for s in run.stops):
        return
    if test and not any(p.called or p.reached for p in run.places):
        result.next.append(f"Is there a test with '{test}' in its name? ./bouldercat test tells.")
    for p in run.places:
        if p.reached:
            why = f"The condition can't be read there: {run.condition_wrong}" if run.condition_wrong else "Put the names of the condition in --watch and leave out --when, to see what they are."
            result.problem("condition_never_held", f"{p} was reached {p.reached} time{'s' * (p.reached != 1)}, but never with {run.when}.", file=p.file, line=p.line, hint=why)
        elif p.called and p.line != p.begin:
            often = "" if run.debugger.text(p.file, p.begin).startswith("while") else f" {p.called} time{'s' * (p.called != 1)}"
            result.problem("line_not_reached", f"{p} was never reached: {p.function}() was called{often}, and went another way.", file=p.file, line=p.line, hint=f"--at {p.file.removeprefix('res://')}:{p.function} --trace 20 shows which way it goes.")
        else:
            what = f"{p.function}() was never called" if p.function else "the game never came there"
            result.problem("line_not_reached", f"{p} was never reached: {what}.", file=p.file, line=p.line, hint="Is the script on a node of this scene? Does it need input? Give --steps as for play, --test, or more --seconds.")
