"""Everything that is done with a project: new, check, run, test, shot, bench and play."""

from __future__ import annotations

import json
import os
import queue
import re
import shutil
import subprocess
import threading
import time
from pathlib import Path
from typing import Any, Iterator

from .result import REPO, Result, Stop

HARNESS = REPO / "runtime" / "harness.gd"
MARK = "@@BC "
FPS = 60  # The clock in every mode except bench: each frame is 1/60 s, however long it takes to compute.


def locate(folder: str | Path) -> Path:
    path = Path(folder).expanduser().resolve()
    if path.is_file() and path.name == "project.godot":
        path = path.parent
    if not (path / "project.godot").is_file():
        raise Stop("project_not_found", f"There is no project.godot in {path}.", "Pass the folder of the project, or make one with './bouldercat new <folder>'.", 2)
    return path


def output_folder(project: Path) -> Path:
    """Pictures and measurements go here. The .gdignore keeps the engine from importing them."""
    folder = project / ".bouldercat"
    folder.mkdir(exist_ok=True)
    (folder / ".gdignore").touch()
    return folder


# --------------------------------------------------------------------------------------------------------------------------
# Reading the log

_HEAD = re.compile(r"^(USER |SCRIPT |SHADER )?(ERROR|WARNING): ?(.*)$")
_PLACE = re.compile(r"\((?P<file>(?:res|user)://[^()]*?):(?P<line>\d+)\)")
_CODE = {"SCRIPT ERROR": "script_error", "SHADER ERROR": "shader_error", "USER ERROR": "push_error", "USER WARNING": "push_warning"}
_HINTS = [
    ("on a base object of type 'Nil'", "The object is null. Is the node path right, and is the node there already? Use @onready or get_node_or_null()."),
    ("in base 'Nil'", "The object is null. Is the node path right, and is the node there already? Use @onready or get_node_or_null()."),
    ("not declared in the current scope", "A typing error, a missing 'var', or a class or function of an older engine version."),
    ("Node not found", "The path is relative to the node that asks. Compare it with the tree in the .tscn."),
    ("Could not find type", "Is class_name set in that script? Run check again after adding it: the class list is made during the import."),
]
# Remarks of the engine that say nothing about the project.
_IGNORE = ("ObjectDB instances leaked at exit", "resources still in use at exit", "RID allocations of type", "Pages in use exist at exit", "were leaked at exit", "changing V-Sync mode is not supported")

# Godot 4.8 sometimes crashes while quitting after an import, when all work is done: the thread that reads the class
# reference still asks for the editor.
_IGNORE_FROM = ("is_cmdline_mode",)


class Log:
    """Turns the output of the engine into problems, and passes on what the harness sends."""

    def __init__(self, result: Result, project: Path):
        self.result, self.project = result, project
        self.open: dict[str, Any] | None = None
        self.seen: dict[tuple[Any, ...], dict[str, Any]] = {}
        self.current_file = ""
        self.tail: list[str] = []

    def feed(self, line: str) -> dict[str, Any] | None:
        """Returns the message if this line comes from the harness."""
        line = re.sub(r"\x1b\[[0-9;]*m", "", line.rstrip("\r\n"))
        at = line.find(MARK)
        if at >= 0:
            self.close()
            try:
                message = json.loads(line[at + len(MARK):])
            except ValueError:
                return None
            if message.get("event") == "file":
                self.current_file = message["path"]
                return None
            if message.get("event") == "problem":
                self.add(message.get("severity", "error"), message["code"], message["message"], message.get("file", ""), int(message.get("line", 0) or 0), message.get("hint", ""))
                return None
            return message
        self.tail = (self.tail + [line])[-60:]
        head = _HEAD.match(line)
        if head:
            self.close()
            kind = f"{head[1] or ''}{head[2]}".strip()
            self.open = {"severity": "error" if head[2] == "ERROR" else "warning", "code": _CODE.get(kind, "engine_error" if head[2] == "ERROR" else "engine_warning"), "message": head[3], "file": "", "line": 0}
        elif self.open is not None:
            place = _PLACE.search(line)
            if place and not self.open["file"]:
                self.open["file"], self.open["line"] = place["file"], int(place["line"])
            elif any(f"at: {name} (" in line for name in _IGNORE_FROM):
                self.open = None
            elif not line.startswith((" ", "\t")):
                self.close()
        return None

    def close(self) -> None:
        if self.open is not None:
            p, self.open = self.open, None
            if not any(text in p["message"] for text in _IGNORE):
                self.add(p["severity"], p["code"], p["message"], p["file"] or "", p["line"], "")

    def add(self, severity: str, code: str, message: str, file: str, line: int, hint: str) -> None:
        if not file:
            inside = re.search(r"res://[^\s'\",:]+", message)
            file = inside[0] if inside else (self.current_file if code != "test_failed" else "")
        hint = hint or next((h for text, h in _HINTS if text in message), "")
        key = (code, message, file, line)
        if key in self.seen:
            self.seen[key]["count"] = self.seen[key].get("count", 1) + 1
            return
        if len(self.seen) < 200:
            self.result.problem(code, message, severity=severity, file=file, line=line, hint=hint)
            self.seen[key] = self.result.problems[-1]


# --------------------------------------------------------------------------------------------------------------------------
# Starting the engine


def has_screen() -> bool:
    return os.name == "nt" or os.uname().sysname == "Darwin" or bool(os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))


class Game:
    """One run of the engine with the harness."""

    def __init__(self, engine: str, project: Path, job: dict[str, Any], result: Result, *, window: bool = False, size: str = "1280x720", fixed: bool = True, renderer: str = "", arguments: list[str] | None = None, environment: dict[str, str] | None = None):
        command = [engine, "--path", str(project), "--script", str(HARNESS)]
        if window:
            command += ["--resolution", size, "--windowed", "--disable-vsync"]
            if not has_screen():
                if not shutil.which("xvfb-run"):
                    raise Stop("no_screen", "This computer has no screen, and xvfb is not installed.", "Debian and Ubuntu: apt-get install xvfb mesa-vulkan-drivers")
                command = ["xvfb-run", "-a", "-s", f"-screen 0 {size}x24", *command]
        else:
            command += ["--headless"]
        if fixed:
            command += ["--fixed-fps", str(FPS), "--audio-driver", "Dummy"]
        if renderer:
            command += ["--rendering-method", renderer]
        command += arguments or []
        self.result, self.log = result, Log(result, project)
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env={**os.environ, **(environment or {}), "BOULDERCAT_JOB": json.dumps(job)}, start_new_session=os.name != "nt")
        self.lines: queue.Queue[str | None] = queue.Queue()
        threading.Thread(target=self._read, daemon=True).start()

    def _read(self) -> None:
        assert self.process.stdout
        for line in self.process.stdout:
            self.lines.put(line.decode("utf-8", "replace"))
        self.process.stdout.close()
        self.lines.put(None)

    def messages(self, timeout: float) -> Iterator[dict[str, Any]]:
        end = time.monotonic() + timeout
        while True:
            try:
                line = self.lines.get(timeout=max(0.01, end - time.monotonic()))
            except queue.Empty:
                self.stop()
                self.log.close()
                self.result.problem("timeout", f"Nothing came back within {timeout:.0f} seconds. The run was stopped.", hint="An endless loop, or a scene that takes longer to load: pass --timeout.")
                return
            if line is None:
                self.log.close()
                return
            message = self.log.feed(line)
            if message is not None:
                yield message

    def send(self, command: dict[str, Any]) -> None:
        assert self.process.stdin
        try:
            self.process.stdin.write(json.dumps(command).encode() + b"\n")
            self.process.stdin.flush()
        except (OSError, ValueError):
            pass  # It has stopped; messages() finds out.

    def _close_input(self) -> None:
        assert self.process.stdin
        try:
            self.process.stdin.close()
        except OSError:
            pass

    def stop(self) -> None:
        if self.process.poll() is None:
            if os.name == "nt":
                self.process.kill()
            else:
                import signal

                try:
                    os.killpg(self.process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
        self.process.wait()
        self._close_input()

    def finish(self, timeout: float) -> dict[str, Any]:
        """Waits for the result."""
        answer: dict[str, Any] = {}
        for message in self.messages(timeout):
            if message.get("event") == "result":
                answer = message
            elif message.get("event") == "fatal":
                raise Stop("harness_failed", message["message"])
        self._ended(bool(answer))
        answer.pop("event", None)
        return answer

    def _ended(self, answered: bool) -> None:
        code = self.process.wait()
        self._close_input()
        if not answered and not any(p["code"] == "timeout" for p in self.result.problems):
            self.result.problem("engine_stopped", f"The engine stopped early (exit code {code}).", hint="The last lines of the log are in data.log_tail.")
            self.result.data["log_tail"] = self.log.tail[-20:]


def import_project(engine: str, project: Path, result: Result, timeout: float) -> None:
    """Imports pictures, sounds and models, and makes the list of class names. Quick when nothing changed."""
    log = Log(result, project)
    command = [engine, "--headless", "--path", str(project), "--import"]
    try:
        done = subprocess.run(command, capture_output=True, timeout=timeout)
        if done.returncode != 0:  # See _IGNORE_FROM. The second time only does what wasn't finished.
            done = subprocess.run(command, capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        raise Stop("timeout", f"The import took longer than {timeout:.0f} seconds.", "Pass --timeout.", 1) from None
    for line in (done.stdout + done.stderr).decode("utf-8", "replace").splitlines():
        log.feed(line)
    log.close()


def ensure_imported(engine: str, project: Path, timeout: float) -> None:
    """For commands where problems with the import would show up again anyway."""
    if not (project / ".godot" / "global_script_class_cache.cfg").is_file():
        import_project(engine, project, Result("import"), timeout)


# --------------------------------------------------------------------------------------------------------------------------
# The commands


def new(result: Result, folder: str, template: str) -> None:
    source = REPO / "templates" / template
    names = sorted(p.name for p in (REPO / "templates").iterdir() if p.is_dir())
    if template not in names:
        raise Stop("template_unknown", f"There is no template '{template}'.", f"There are: {', '.join(names)}.", 2)
    target = Path(folder).expanduser().resolve()
    if target.exists() and any(target.iterdir()):
        raise Stop("folder_not_empty", f"{target} is not empty.", "Choose another folder.", 2)
    shutil.copytree(source, target, dirs_exist_ok=True, ignore=shutil.ignore_patterns(".godot", ".bouldercat"))
    shutil.copytree(REPO / "addons", target / "addons", dirs_exist_ok=True)
    config = target / "project.godot"
    name = re.sub(r'["\\\n]', "", target.name)
    config.write_text(re.sub(r'config/name=".*"', lambda _: f'config/name="{name}"', config.read_text(encoding="utf-8")), encoding="utf-8")
    result.data["project"] = str(target)
    result.data["files"] = sorted(p.relative_to(target).as_posix() for p in target.rglob("*") if p.is_file() and "addons" not in p.parts)
    result.next += [f"./bouldercat check {folder}", f"./bouldercat test {folder}", f"./bouldercat play {folder} --steps '[{{\"frames\":30,\"actions\":[\"move_right\"]}}]'"]


def check(result: Result, engine: str, project: Path, timeout: float) -> None:
    import_project(engine, project, result, timeout)
    before = {(p["code"], p["message"], p.get("file"), p.get("line")) for p in result.problems}
    second = Result("check")
    answer = Game(engine, project, {"mode": "check"}, second).finish(timeout)
    result.problems += [p for p in second.problems if (p["code"], p["message"], p.get("file"), p.get("line")) not in before]
    result.data.update(second.data)
    result.data.update(answer)


def run(result: Result, engine: str, project: Path, *, seconds: float, scene: str, seed: int, window: bool, timeout: float) -> None:
    ensure_imported(engine, project, timeout)
    result.data.update(Game(engine, project, {"mode": "run", "frames": max(1, int(seconds * FPS)), "scene": scene, "seed": seed}, result, window=window).finish(timeout))


def test(result: Result, engine: str, project: Path, *, filter: str, seed: int, timeout: float) -> None:
    ensure_imported(engine, project, timeout)
    result.data.update(Game(engine, project, {"mode": "test", "filter": filter, "seed": seed}, result).finish(timeout))
    if result.ok and not result.data.get("tests"):
        result.problem("no_tests", "There are no tests.", hint="Make res://tests/test_something.gd with functions that begin with test_ and take one argument. See docs/testing.md.")


def shot(result: Result, engine: str, project: Path, *, moments: list[float], output: str, size: str, scene: str, seed: int, renderer: str, timeout: float) -> None:
    ensure_imported(engine, project, timeout)
    path = Path(output).expanduser().resolve() if output else output_folder(project) / "shot_%d.png"
    result.data.update(Game(engine, project, {"mode": "shot", "moments": moments, "output": str(path), "scene": scene, "seed": seed}, result, window=True, size=size, renderer=renderer).finish(timeout))


def summarize(frame_ms: list[float]) -> dict[str, Any]:
    ordered = sorted(frame_ms)
    count = len(ordered)
    total = sum(ordered)
    slowest = ordered[-max(1, count // 100):]
    return {
        "frames": count,
        "fps": round(1000.0 * count / total, 2),
        "fps_1_percent_low": round(1000.0 * len(slowest) / sum(slowest), 2),
        "frame_ms_median": round(ordered[count // 2], 3),
        "frame_ms_p95": round(ordered[min(count - 1, int(count * 0.95))], 3),
        "frame_ms_p99": round(ordered[min(count - 1, int(count * 0.99))], 3),
        "frame_ms_max": round(ordered[-1], 3),
        "frames_over_20_ms": sum(f > 20 for f in ordered),
        "frames_over_33_ms": sum(f > 33 for f in ordered),
        "frames_over_50_ms": sum(f > 50 for f in ordered),
    }


def _measure(result: Result, engine: str, project: Path, *, seconds: float, warmup: float, scene: str, size: str, renderer: str, window: bool, seed: int, environment: dict[str, str], timeout: float) -> dict[str, Any]:
    job = {"mode": "bench", "seconds": seconds, "warmup": warmup, "scene": scene, "seed": seed}
    answer = Game(engine, project, job, result, window=window, size=size, renderer=renderer, fixed=False, environment=environment).finish(timeout + seconds + warmup)
    times = answer.pop("frame_ms", [])
    if not times:
        raise Stop("no_measurement", "No frames were measured.", "Try './bouldercat run' first; its problems tell why.", 1)
    answer["measured"] = summarize(times)
    return answer


def bench(result: Result, engine: str, project: Path, *, rounds: int, compare: str, output: str, baseline: str, tolerance: float, **options: Any) -> None:
    """Measures frame times. With --compare, one switch of the engine is measured on and off in turns."""
    ensure_imported(engine, project, options["timeout"])
    if options["window"] is False:
        result.problem("not_drawn", "Measured without drawing: this only says something about scripts and physics.", severity="warning", hint="Leave out --headless on a computer with a graphics card.")
    if compare:
        from .engine import kind_of

        if kind_of(Path(engine)) != "bouldercat":
            raise Stop("needs_bouldercat", "Switches only exist in Bouldercat Engine, not in the official Godot.", "./bouldercat build")
        sides: dict[str, list[dict[str, Any]]] = {"on": [], "off": []}
        for number in range(rounds):
            for side in ("on", "off") if number % 2 == 0 else ("off", "on"):
                environment = {f"BOULDERCAT_{compare.upper()}": "1" if side == "on" else "0"}
                sides[side].append(_measure(result, engine, project, environment=environment, **options))
        middle = {s: sorted(r["measured"]["frame_ms_median"] for r in runs)[len(runs) // 2] for s, runs in sides.items()}
        ranges = {s: [min(r["measured"]["frame_ms_median"] for r in runs), max(r["measured"]["frame_ms_median"] for r in runs)] for s, runs in sides.items()}
        apart = ranges["on"][1] < ranges["off"][0] or ranges["off"][1] < ranges["on"][0]
        result.data.update({"switch": compare, "frame_ms_median": middle, "range": ranges, "difference_ms": round(middle["off"] - middle["on"], 3), "clear": apart and rounds > 1, "runs": {s: [r["measured"] for r in runs] for s, runs in sides.items()}})
        if not result.data["clear"]:
            result.next.append("The runs overlap, so this shows no difference. More --rounds or more --seconds may.")
        return
    runs = [_measure(result, engine, project, environment={}, **options) for _ in range(rounds)]
    best = sorted(runs, key=lambda r: r["measured"]["frame_ms_median"])[len(runs) // 2]
    result.data.update(best)
    if rounds > 1:
        result.data["runs"] = [r["measured"] for r in runs]
    path = Path(output).expanduser().resolve() if output else output_folder(project) / "bench.json"
    if baseline:
        compare_with(result, json.loads(Path(baseline).read_text(encoding="utf-8")), tolerance)
    path.write_text(json.dumps(result.data, indent=1), encoding="utf-8")
    result.data["saved"] = str(path)


def compare_with(result: Result, before: dict[str, Any], tolerance: float) -> None:
    """Adds a problem for everything that got worse by more than the tolerance (in percent)."""
    now = result.data
    for name in ("renderer", "driver", "gpu", "size"):
        if before.get(name) != now.get(name):
            result.problem("not_comparable", f"The baseline was measured with another {name}: {before.get(name)}, now {now.get(name)}.", severity="warning")
    changes = {}
    for name, old, new in [(n, before["measured"][n], now["measured"][n]) for n in ("frame_ms_median", "frame_ms_p99")] + [(n, before["peaks"][n], now["peaks"][n]) for n in ("draw_calls", "primitives", "video_memory_mb", "memory_mb")]:
        change = 100.0 * (new - old) / old if old else (100.0 if new else 0.0)
        changes[name] = {"before": old, "now": new, "percent": round(change, 1)}
        if change > tolerance:
            result.problem("slower" if name.startswith("frame") else "heavier", f"{name} went from {old} to {new} (+{change:.1f}%).", hint=f"Allowed is {tolerance}%.")
    now["changes"] = changes


class Session:
    """A game that stands still until it gets the next command."""

    def __init__(self, engine: str, project: Path, *, window: bool = False, size: str = "640x360", scene: str = "", seed: int = 1, renderer: str = "", image_width: int = 0, timeout: float = 60.0, environment: dict[str, str] | None = None):
        ensure_imported(engine, project, timeout)
        self.result, self.timeout = Result("play"), timeout
        job = {"mode": "play", "scene": scene, "seed": seed, "output": str(output_folder(project) / "play_%d.png"), "image_width": image_width}
        self.game = Game(engine, project, job, self.result, window=window, size=size, renderer=renderer, environment=environment)
        self.first = self._answer()

    def _answer(self) -> dict[str, Any]:
        for message in self.game.messages(self.timeout):
            if message.get("event") in ("observation", "error"):
                break
            if message.get("event") == "result":
                message = {"event": "ended", **message}
                break
        else:
            self.game._ended(False)
            message = {"event": "ended"}
        problems, self.result.problems = self.result.problems, []
        self.game.log.seen.clear()
        if problems:
            message["problems"] = problems
        return message

    def ask(self, command: dict[str, Any]) -> dict[str, Any]:
        self.game.send(command)
        return self._answer()

    def close(self) -> None:
        self.game.send({"cmd": "quit"})
        try:
            self.game.process.wait(5)
        except subprocess.TimeoutExpired:
            pass
        self.game.stop()


def play(result: Result, engine: str, project: Path, steps: list[dict[str, Any]], **options: Any) -> None:
    session = Session(engine, project, window=options.pop("window") or any(s.get("image") for s in steps), **options)
    try:
        observations = [session.first]
        for step in steps:
            if observations[-1]["event"] == "ended":
                break
            observations.append(session.ask(step))
    finally:
        session.close()
    for number, observation in enumerate(observations):
        for p in observation.pop("problems", []):
            result.problems.append({**p, "step": number})
        if observation["event"] == "error":
            result.problem("bad_step", observation["message"])
    result.data["observations"] = observations
