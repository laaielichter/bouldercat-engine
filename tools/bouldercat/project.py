"""Everything that is done with a project: new, check, run, test, shot, bench and play."""

from __future__ import annotations

import hashlib
import itertools
import json
import math
import os
import platform
import queue
import re
import shutil
import subprocess
import threading
import time
import zlib
from pathlib import Path
from typing import Any, Iterator

from . import hints
from .engine import BAD_START, USER_FOLDER, work
from .result import REPO, Result, Stop, TemporaryFolder, together
from .scenes import Scenes

HARNESS = REPO / "runtime" / "harness.gd"
MARK = "@@BC "
SPLASH = "res://addons/bouldercat/splash.png"
FPS = 60  # The clock in every mode except bench: each frame is 1/60 s, however long it takes to compute.
COUNTS_FPS = 10  # Enough to see everything, and it takes little time without a graphics card.


def locate(folder: str | Path) -> Path:
    path = Path(folder).expanduser().resolve()
    if path.is_file() and path.name == "project.godot":
        path = path.parent
    if not (path / "project.godot").is_file():
        raise Stop("project_not_found", f"There is no project.godot in {path}.", "Pass the folder of the project, or make one with './bouldercat new <folder>'.", 2)
    return path


def own_size(project: Path) -> str:
    """The size the game was made for, from project.godot. The other numbers are what the engine takes when it says nothing."""
    text = (project / "project.godot").read_text(encoding="utf-8", errors="replace")
    found = [re.search(rf"^window/size/viewport_{side}=(\d+)", text, re.M) for side in ("width", "height")]
    return "x".join(m[1] if m else default for m, default in zip(found, ("1152", "648")))


def output_folder(project: Path) -> Path:
    """Pictures and measurements go here. The .gdignore keeps the engine from importing them."""
    folder = project / ".bouldercat"
    folder.mkdir(exist_ok=True)
    (folder / ".gdignore").touch()
    return folder


# --------------------------------------------------------------------------------------------------------------------------
# Reading the log

_HEAD = re.compile(r"^(USER |SCRIPT |SHADER )?(ERROR|WARNING): ?(.*)$")
_PLACE = re.compile(r"\((?P<file>(?:res|user)://[^()]*?)?:(?P<line>\d+)\)")
_PLACE_IN_TEXT = re.compile(r"^(?P<file>res://.+?):(?P<line>\d+) - (?P<message>.+)$")
_CODE = {"SCRIPT ERROR": "script_error", "SHADER ERROR": "shader_error", "USER ERROR": "push_error", "USER WARNING": "push_warning"}
# Remarks of the engine that say nothing about the project.
_IGNORE = ("ObjectDB instances leaked at exit", "resources still in use at exit", "RID allocations of type", "Pages in use exist at exit", "were leaked at exit", "was leaked at exit", "Stack underflow! (Engine Bug)", "changing V-Sync mode is not supported", "Failed to read the root certificate store", "Plugin is not attached to debugger", "The ENetConnection instance isn't currently active", "Host already destroyed.", "Couldn't get the CPU model.")

# Godot 4.8 sometimes crashes while quitting after an import, when all work is done: the thread that reads the class
# reference still asks for the editor.
_IGNORE_FROM = ("at: is_cmdline_mode (", "drivers/alsa/", "drivers/pulseaudio/", "drivers/wasapi/", "audio_driver.cpp")  # And a computer without sound.


class Log:
    """Turns the output of the engine into problems, and passes on what the harness sends."""

    def __init__(self, result: Result, project: Path):
        self.result, self.project = result, project
        self.open: dict[str, Any] | None = None
        self.seen: dict[tuple[Any, ...], dict[str, Any]] = {}
        self.current_file = self.current_test = ""
        self.tail: list[str] = []
        self.script_errors = 0

    def feed(self, line: str) -> dict[str, Any] | None:
        """Returns the message if this line comes from the harness."""
        line = re.sub(r"\x1b\[[0-9;]*m", "", line.rstrip("\r\n"))
        at = line.find(MARK)
        if at >= 0:
            self.close()
            try:
                message = json.loads(line[at + len(MARK):], strict=False)  # Godot writes a bell and the like as they are.
            except ValueError:
                return None
            if not isinstance(message, dict):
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
            if place and not self.open["line"]:
                self.open["file"], self.open["line"] = place["file"] or "", int(place["line"])
            elif any(text in line for text in _IGNORE_FROM):
                self.open = None
            elif not line.startswith((" ", "\t")):
                self.close()
        return None

    def close(self) -> None:
        if self.open is not None:
            p, self.open = self.open, None
            if re.search("seem not to support.*switching to|switching to ANGLE", p["message"]):  # The second also in a virtual Mac.
                self._other_driver(p["message"])
            elif p["message"] == "Shader compilation failed." and any(key[0] == "shader_error" for key in self.seen):
                pass  # The error itself has been reported.
            elif not any(text in p["message"] for text in _IGNORE):
                self.add(p["severity"], p["code"], p["message"], p["file"] or "", p["line"], "")

    def _other_driver(self, message: str) -> None:
        """The engine found no Vulkan and goes on in another way. The errors before it are not of the project."""
        for key in [k for k in self.seen if k[0] == "engine_error" and not k[2]]:
            self.result.problems.remove(self.seen.pop(key))
        if "switching to OpenGL 3" in message:
            self.add("warning", "no_graphics_card", message, "", 0, "It worked, but with a simpler renderer than the one of the project, so 3D can look different. See 'Without a graphics card' in docs/playing.md.")
        elif "switching to ANGLE" not in message:  # That draws the same, through Direct3D or Metal.
            self.add("warning", "engine_warning", message, "", 0, "")

    def add(self, severity: str, code: str, message: str, file: str, line: int, hint: str) -> None:
        self.script_errors += code in ("script_error", "rule_broken")
        inside = _PLACE_IN_TEXT.match(message)
        if inside:
            file, line, message = inside["file"], int(inside["line"]), inside["message"]
        if not file and code != "no_graphics_card":
            inside = re.search(r"res://[^\s'\",:]+", message)
            file = inside[0].rstrip(".") if inside else (self.current_file if code != "test_failed" else "")
        if code == "shader_error" and not file:
            hint = hint or "'./bouldercat check' tells which file it is."
        hint = hint or hints.hint(message)
        if "Cannot infer the type of" in message and any(seen[2:] == (file, line) for seen in self.seen):
            return  # Only because of the mistake that was reported already.
        key = (code, message, file, line)
        if key in self.seen:
            self.seen[key]["count"] = self.seen[key].get("count", 1) + 1
            return
        if len(self.seen) < 200:
            self.result.problem(code, message, severity=severity, file=file, line=line, hint=hint, test=self.current_test)
            self.seen[key] = self.result.problems[-1]


# --------------------------------------------------------------------------------------------------------------------------
# Starting the engine


def has_screen() -> bool:
    return os.name == "nt" or os.uname().sysname == "Darwin" or bool(os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY"))


class Saves:
    """A user:// folder for one run, so that tests and training never touch the saved games of the player, and every run
    begins the same. Only the shaders the engine has built are kept, in .bouldercat/shaders."""

    VARIABLE = USER_FOLDER

    def __init__(self, project: Path, drawing: bool):
        self.folder = TemporaryFolder()
        self.shaders = output_folder(project) / "shaders" if drawing else None
        if self.shaders and self.shaders.is_dir():
            shutil.copytree(self.shaders, self.folder.name, dirs_exist_ok=True)

    def close(self) -> None:
        top = Path(self.folder.name)
        if self.shaders and top.is_dir():
            for path in top.rglob("*"):
                place = path.relative_to(top)
                if not path.is_file() or not {"shader_cache", "vulkan", "bouldercat_shaders.bin"} & set(place.parts):
                    continue
                target = self.shaders / place
                if target.is_file() and target.stat().st_size == path.stat().st_size and "shader_cache" in place.parts:
                    continue
                target.parent.mkdir(parents=True, exist_ok=True)
                # In two steps: another run may be reading.
                half = target.with_name(f"{target.name}.{os.getpid()}.{id(self)}")
                try:
                    shutil.copyfile(path, half)
                    os.replace(half, target)
                except OSError:
                    half.unlink(missing_ok=True)
        self.folder.cleanup()


class Game:
    """One run of the engine with the harness."""

    def __init__(self, engine: str, project: Path, job: dict[str, Any], result: Result, *, window: bool = False, size: str = "", fixed: int = FPS, renderer: str = "", arguments: list[str] | None = None, environment: dict[str, str] | None = None):
        size = size or own_size(project)
        if not re.fullmatch(r"[1-9]\d{0,4}x[1-9]\d{0,4}", size):
            raise Stop("usage", f"Expected a size such as 1280x720, found '{size}'.", exit_code=2)
        job["size"] = [int(n) for n in size.split("x")]
        command = [engine, "--path", str(project), "--script", str(HARNESS)]
        if window:
            command += ["--resolution", size, "--windowed", "--disable-vsync"]
            if not has_screen():
                if not shutil.which("xvfb-run"):
                    raise Stop("no_screen", "This computer has no screen, and xvfb is not installed.", "Debian and Ubuntu: apt-get install xvfb mesa-vulkan-drivers")
                job["virtual_screen"] = True
                command = ["xvfb-run", "-a", "-s", f"-screen 0 {size}x24", *command]
        else:
            command += ["--headless"]
        if fixed:
            command += ["--fixed-fps", str(fixed), "--audio-driver", "Dummy"]
        if renderer:
            command += ["--rendering-method", renderer]
        command += arguments or []
        self.result, self.log = result, Log(result, project)
        self.saves = Saves(project, window)
        self.process = subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env={**os.environ, **(environment or {}), Saves.VARIABLE: self.saves.folder.name, "BOULDERCAT_JOB": json.dumps(job)}, start_new_session=os.name != "nt")
        # With a limit, so that a game that never stops printing waits for us instead of filling the memory.
        self.lines: queue.Queue[str | None] = queue.Queue(maxsize=10000)
        self.reader = threading.Thread(target=self._read, daemon=True)
        self.reader.start()

    def _read(self) -> None:
        assert self.process.stdout
        for line in self.process.stdout:
            self.lines.put(line.decode("utf-8", "replace"))
        self.process.stdout.close()
        self.lines.put(None)

    def messages(self, timeout: float) -> Iterator[dict[str, Any]]:
        end = time.monotonic() + timeout
        while True:
            left = end - time.monotonic()
            try:
                if left <= 0:  # Also when lines keep coming.
                    raise queue.Empty
                line = self.lines.get(timeout=left)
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
        until = time.monotonic() + 2
        while self.reader.is_alive() and time.monotonic() < until:  # It may be waiting for room.
            try:
                self.lines.get(timeout=0.05)
            except queue.Empty:
                pass
        self.process.wait()
        self._close_input()
        self.saves.close()

    def finish(self, timeout: float) -> dict[str, Any]:
        """Waits for the result. The game never outlives this, whatever ends it: an error, Ctrl+C or a signal."""
        try:
            return self._finish(timeout)
        except BaseException:
            self.stop()
            raise

    def _finish(self, timeout: float) -> dict[str, Any]:
        answer: dict[str, Any] = {}
        tests: list[dict[str, Any]] = []
        running: dict[str, Any] = {}
        errors = 0

        for message in self.messages(timeout):
            if message.get("event") == "result":
                answer = message
            elif message.get("event") == "test":
                running, errors = message, self.log.script_errors
                self.log.current_test = f"{message['file']}:{message['name']}"
            elif message.get("event") == "tested":
                # A script error ends a test halfway, so the checks after it were never made.
                tests.append({**message["test"], "ok": message["test"]["ok"] and self.log.script_errors == errors})
                running, self.log.current_test = {}, ""
            elif message.get("event") == "quit":
                if message["mode"] == "run":  # Nothing wrong with that, but the rest was not seen.
                    answer = {"frames": message["frames"], "quit": True}
                self.result.problem("game_quit", f"The game quit by itself after {message['frames']} frames.", severity="warning" if answer else "error", hint="Something in it calls get_tree().quit().")
            elif message.get("event") == "fatal":
                raise Stop("harness_failed", message["message"])
        self._ended(bool(answer))
        if running and not answer:  # The one that never ended.
            self.result.problems[-1].update({"message": f"{running['name']}: {self.result.problems[-1]['message']}", "file": running["file"], "test": self.log.current_test})
        if tests:
            answer = {"tests": tests, "passed": sum(t["ok"] for t in tests), "failed": sum(not t["ok"] for t in tests)}
        answer.pop("event", None)
        return answer

    def _ended(self, answered: bool) -> None:
        code = self.process.wait()
        self._close_input()
        self.saves.close()
        if answered and code not in (0, 1):  # The two that the harness gives.
            self.result.problem("crash_when_quitting", f"All work was done, but then the engine crashed while quitting (exit code {code}).", severity="warning", hint="Often a script that still runs on a thread. End it in _exit_tree(), with wait_to_finish().")
        if not answered and not any(p["code"] in ("timeout", "game_quit") for p in self.result.problems):
            self.result.problem("engine_stopped", f"The engine stopped early (exit code {code}).", hint="A fault of Godot on Windows, now and then while it starts. Try again." if code == BAD_START else "The last lines of the log are in data.log_tail.")
            self.result.data["log_tail"] = self.log.tail[-20:]


def import_project(engine: str, project: Path, result: Result, timeout: float) -> None:
    """Imports pictures, sounds and models, and makes the list of class names. Quick when nothing changed."""
    log = Log(result, project)
    command = [engine, "--headless", "--path", str(project), "--import"]
    try:
        done = work(command, timeout)
        if done.returncode != 0:  # See _IGNORE_FROM. The second time only does what wasn't finished.
            done = work(command, timeout)
    except subprocess.TimeoutExpired:
        raise Stop("timeout", f"The import took longer than {timeout:.0f} seconds.", "Pass --timeout.", 1) from None
    for line in (done.stdout + done.stderr).decode("utf-8", "replace").splitlines():
        log.feed(line)
    log.close()
    (output_folder(project) / "imported").write_text(import_state(project), encoding="utf-8")


_NOT_IMPORTED = {".tscn", ".tres", ".gdshader", ".gdshaderinc", ".godot", ".uid", ".cfg", ".json", ".md", ".txt"}


def import_state(project: Path) -> str:
    """A checksum that changes when something has to be imported: a picture, sound or model, or the name of a class."""
    state = hashlib.sha256()
    for folder, folders, names in os.walk(project):
        folders[:] = sorted(f for f in folders if not f.startswith(".") and not Path(folder, f, ".gdignore").exists())
        for name in sorted(names):
            path = Path(folder, name)
            if name.startswith(".") or path.suffix in _NOT_IMPORTED:
                continue
            try:
                if path.suffix == ".gd":
                    what = "\n".join(re.findall(r"^(?:class_name|extends|@tool|@icon|@abstract)\b.*", path.read_text(encoding="utf-8", errors="replace"), re.M))
                else:
                    what = f"{path.stat().st_size} {path.stat().st_mtime_ns}"
            except OSError:
                continue  # Removed in the meantime, or a link to nothing.
            state.update(f"{path.relative_to(project).as_posix()}\0{what}\0".encode())
    return state.hexdigest()


def ensure_imported(engine: str, project: Path, timeout: float) -> None:
    """For commands where problems with the import would show up again anyway."""
    known = project / ".bouldercat" / "imported"
    if not (project / ".godot" / "global_script_class_cache.cfg").is_file() or not known.is_file() or known.read_text(encoding="utf-8") != import_state(project):
        import_project(engine, project, Result("import"), timeout)


# --------------------------------------------------------------------------------------------------------------------------
# The commands


def new(result: Result, folder: str, template: str) -> None:
    source = REPO / "templates" / template
    names = sorted(p.name for p in (REPO / "templates").iterdir() if p.is_dir())
    if template not in names:
        raise Stop("template_unknown", f"There is no template '{template}'.", f"There are: {', '.join(names)}.", 2)
    target = Path(folder).expanduser().resolve()
    if target.exists() and not target.is_dir():
        raise Stop("folder_not_empty", f"{target} is a file.", "Choose another folder.", 2)
    if target.exists() and any(target.iterdir()):
        raise Stop("folder_not_empty", f"{target} is not empty.", "Choose another folder.", 2)
    shutil.copytree(source, target, dirs_exist_ok=True, ignore=shutil.ignore_patterns(".godot", ".bouldercat"))
    shutil.copytree(REPO / "addons", target / "addons", dirs_exist_ok=True)
    config = target / "project.godot"
    name = re.sub(r'["\\\n]', "", target.name)
    # The official Godot shows its own logo at the start, unless the project names a picture.
    head = f'config/name="{name}"\nboot_splash/image="{SPLASH}"'
    config.write_text(re.sub(r'config/name=".*"', lambda _: head, config.read_text(encoding="utf-8")), encoding="utf-8")
    ignore = target / ".gitignore"
    if not ignore.exists():
        ignore.write_text(".godot/\n.bouldercat/\n", encoding="utf-8")
    from .connect import write_page

    write_page(target)
    result.data["project"] = str(target)
    result.data["files"] = sorted(p.relative_to(target).as_posix() for p in target.rglob("*") if p.is_file() and "addons" not in p.parts)
    result.next += [f"./bouldercat check {folder}", f"./bouldercat test {folder}", f"./bouldercat play {folder} --steps '[{{\"frames\":30,\"actions\":[\"move_right\"]}}]'"]


def check(result: Result, engine: str, project: Path, timeout: float) -> None:
    import_project(engine, project, result, timeout)
    before = {(p["code"], p["message"], p.get("file"), p.get("line")) for p in result.problems}
    second = Result("check")
    scenes = Scenes(project)
    with TemporaryFolder() as folder:  # Too long for a variable in the environment.
        types = Path(folder) / "types.json"
        types.write_text(json.dumps(scenes.types()), encoding="utf-8")
        answer = Game(engine, project, {"mode": "check", "types": str(types)}, second).finish(timeout)
    facts = answer.pop("facts", None)
    # The import doesn't tell which file a shader is in; loading it does.
    placed = {(p["code"], p["message"]) for p in second.problems if p.get("file")}
    result.problems = [p for p in result.problems if p.get("file") or (p["code"], p["message"]) not in placed]
    result.problems += [p for p in second.problems if (p["code"], p["message"], p.get("file"), p.get("line")) not in before]
    # For a missing file, the place that asks for it is the one to repair.
    missing = {p["message"].rpartition(" at: ")[2].rstrip(".") for p in result.problems if "referenced non-existent resource at: " in p["message"]}
    result.problems = [p for p in result.problems if p.get("file") not in missing]
    # A scene that uses a wrong shader gives the same error again.
    shaders = {(p["message"], p.get("line")) for p in result.problems if p["code"] == "shader_error" and ".gdshader" in p.get("file", "")}
    result.problems = [p for p in result.problems if p["code"] != "shader_error" or ".gdshader" in p.get("file", "") or (p["message"], p.get("line")) not in shaders]
    if facts:
        for p in scenes.compare(facts):
            result.problem(**p)
    result.data.update(second.data)
    result.data.update(answer)
    if any(re.search(r"not found in base|Cannot find member|not declared in|Could not find type|call\. Expected", p["message"]) for p in result.problems):
        result.next.append("./bouldercat api <class or function>")
    if result.ok:
        result.next.append(f'./bouldercat test "{project}"')


def run(result: Result, engine: str, project: Path, *, seconds: float, scene: str, seed: int, window: bool, timeout: float) -> None:
    ensure_imported(engine, project, timeout)
    result.data.update(Game(engine, project, {"mode": "run", "frames": max(1, int(seconds * FPS)), "scene": scene, "seed": seed}, result, window=window).finish(timeout))


def shot(result: Result, engine: str, project: Path, *, size: str, **options: Any) -> None:
    sizes = [s.strip() for s in size.split(",")]
    if len(sizes) == 1:
        return _shot(result, engine, project, size=size or "1280x720", size_was_asked=bool(size), **options)
    if options.get("baseline"):
        raise Stop("usage", "--baseline goes together with one --size.", exit_code=2)
    answers = []
    for one in dict.fromkeys(sizes):
        answer = Result("shot")
        _shot(answer, engine, project, size=one, name=one, **options)
        for picture in answer.data.get("pictures", []):
            result.data.setdefault("pictures", []).append({"size": one, **picture})
        result.data.update({k: v for k, v in answer.data.items() if k != "pictures"})
        answers.append((one, answer.problems))
    result.problems += together(answers, "size")


def _shot(result: Result, engine: str, project: Path, *, moments: list[float], strip: bool = False, describe: bool = False, baseline: str = "", tolerance: float = 0.1, output: str, size: str, size_was_asked: bool = True, name: str = "", shapes: bool = False, touch: bool = False, scene: str, seed: int, renderer: str, timeout: float) -> None:
    if strip and (describe or baseline):
        raise Stop("usage", "--strip doesn't go together with --describe or --baseline.", exit_code=2)
    if baseline:
        baseline = str(Path(baseline).expanduser().resolve())
        if len(moments) > 1 and "%d" not in Path(baseline).name:
            baseline = str(Path(baseline).with_name(f"{Path(baseline).stem}_%d{Path(baseline).suffix}"))
    ensure_imported(engine, project, timeout)
    path = Path(output).expanduser().resolve() if output else output_folder(project) / "shot_%d.png"
    if len(moments) > 1 and not strip and "%d" not in path.name:  # Otherwise each picture would replace the one before.
        path = path.with_name(f"{path.stem}_%d{path.suffix}")
    if name:
        path = path.with_name(f"{path.stem}_{name}{path.suffix}")
    job = {"mode": "shot", "moments": moments, "strip": strip, "describe": describe or bool(baseline), "baseline": baseline, "output": str(path), "scene": scene, "seed": seed, "size_was_asked": size_was_asked, "touch": touch}
    before = [Path(baseline.replace("%d", str(n))) for n in range(len(moments))] if baseline else []
    notes = [read_note(b) if b.is_file() else {} for b in before]  # Now: the new picture may take its place.
    answer = Game(engine, project, job, result, window=True, size=size, renderer=renderer, arguments=_SHAPES if shapes else None).finish(timeout)
    made_with = {k: answer.pop(k, "") for k in ("renderer", "gpu")}
    result.data.update(answer)
    for number, picture in enumerate(answer.get("pictures", [])):
        if "compared" in picture:
            compare_pictures(result, picture, before[number].name, notes[number], made_with, tolerance)
        write_note(Path(picture["path"]), {**made_with, "seen": picture.get("seen", [])})


_SHAPES = ["--debug-collisions"]  # Makes the engine draw what bodies and areas are for physics.
_NOTE = b"bouldercat\0"  # The name of our piece of text inside a PNG file.


def _pieces(png: bytes) -> Iterator[tuple[int, bytes, bytes]]:
    """Place, kind and content of each part of a PNG file."""
    at = 8
    while at + 12 <= len(png):
        length = int.from_bytes(png[at:at + 4], "big")
        yield at, png[at + 4:at + 8], png[at + 8:at + 8 + length]
        at += 12 + length


def write_note(path: Path, note: dict[str, Any]) -> None:
    """Keeps in the picture itself how it was made, so that a later comparison can say what is gone."""
    png = path.read_bytes()
    end = next(at for at, kind, _ in _pieces(png) if kind == b"IEND")
    text = b"tEXt" + _NOTE + json.dumps(note).encode("ascii")
    path.write_bytes(png[:end] + (len(text) - 4).to_bytes(4, "big") + text + zlib.crc32(text).to_bytes(4, "big") + png[end:])


def read_note(path: Path) -> dict[str, Any]:
    for _, kind, content in _pieces(path.read_bytes()):
        if kind == b"tEXt" and content.startswith(_NOTE):
            try:
                note = json.loads(content[len(_NOTE):])
                return note if isinstance(note, dict) else {}
            except ValueError:
                break
    return {}


def compare_pictures(result: Result, picture: dict[str, Any], before: str, note: dict[str, Any], made_with: dict[str, str], tolerance: float) -> None:
    compared = picture["compared"]
    other = [f"{note[k]} instead of {v}" for k, v in made_with.items() if note.get(k) and note[k] != v]
    if other:
        result.problem("other_renderer", f"{before} was drawn with {' and '.join(other)}, so small differences say nothing.", severity="warning", hint="Make it again on this computer, with the same --renderer.")
    was, now = ({s["path"]: s for s in seen if isinstance(s, dict) and "path" in s} for seen in (note.get("seen", []), picture.get("seen", [])))
    if was:
        compared["gone"] = [path for path in was if path not in now]
        compared["new"] = [path for path in now if path not in was]
        compared["moved"] = [{"path": path, "from": [was[path]["x"], was[path]["y"]], "to": [s["x"], s["y"]]} for path, s in now.items() if path in was and max(abs(s[k] - was[path][k]) for k in "xy") > 3]
    if 100 * compared["different"] > tolerance:
        first = compared["places"][0]
        names = [*(f"{p} is gone" for p in compared.get("gone", [])), *(f"{p} is new" for p in compared.get("new", [])), *(f"{m['path']} moved from {m['from']} to {m['to']}" for m in compared.get("moved", []))]
        result.problem("picture_changed", f"{100 * compared['different']:.2f}% of the picture changed, most of it at x {first['x']}, y {first['y']}, where {first['now_there'][0]} is now. {'. '.join(names[:3])}{'.' if names else ''}".rstrip(), hint=f"Look at {compared['marked']}. If this is on purpose, make the baseline again.")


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


def _measure(result: Result, engine: str, project: Path, *, seconds: float, warmup: float, scene: str, size: str, renderer: str, window: bool, seed: int, adapt: bool, counts: bool, environment: dict[str, str], timeout: float) -> dict[str, Any]:
    job = {"mode": "bench", "seconds": seconds, "warmup": warmup, "scene": scene, "seed": seed, "counts": counts, "step": 1 / COUNTS_FPS}
    answer = Game(engine, project, job, result, window=window, size=size, renderer=renderer, fixed=COUNTS_FPS if counts else 0, environment={**environment, "BOULDERCAT_ADAPT": "1" if adapt else "0"}).finish(timeout + seconds + warmup)
    times = answer.pop("frame_ms", [])
    if not times:
        raise Stop("no_measurement", "No frames were measured.", "Try './bouldercat run' first; its problems tell why.", 1)
    answer["measured"] = summarize(times)
    answer["counts_only"] = counts
    _find_stutters(result, answer, times, answer.pop("came"))
    _find_limit(answer, window)
    if not adapt:
        del answer["adapt"]
    elif not answer["adapt"].get("active"):
        raise Stop("no_adapt", "Nothing in this game adapts to the computer.", "Make res://addons/bouldercat/adapt.gd an autoload, see docs/every-computer.md. It does nothing with --headless.", 2)
    return answer


def _find_stutters(result: Result, answer: dict[str, Any], times: list[float], came: dict[str, list[int]]) -> None:
    """The slowest frames with what happened in them, and the shaders that were built while playing."""
    middle = answer["measured"]["frame_ms_median"]
    ends = list(itertools.accumulate(times))
    slow = sorted((i for i, ms in enumerate(times) if ms > max(3 * middle, middle + 8)), key=lambda i: -times[i])[:5]
    answer["stutters"] = [{"second": round(ends[i] / 1000, 2), "ms": round(times[i], 1), **{f"new_{name}": counts[i] for name, counts in came.items() if counts[i] > 0}} for i in sorted(slow)]
    if answer["renderer"] not in ("forward_plus", "mobile"):
        return  # Compatibility builds shaders too, but doesn't count them.
    built = [i for i, new in enumerate(came["shaders"]) if new > 0]
    count = answer["measured"]["shaders_built"] = sum(came["shaders"][i] for i in built)
    if built:
        moments = ", ".join(f"{ends[i] / 1000:.1f}" for i in built[:5])
        result.problem("shaders_in_game", f"{count} shader{' was' if count == 1 else 's were'} built while playing, after {moments}{' ...' if len(built) > 5 else ''} seconds. The first time, a player sees the game hang there.", severity="warning", hint="Have what appears later (effects, enemies, another weather) in the scene from the start, in view and very small, or show it once behind a loading screen. When it was only the game that starts, use a longer --warmup.")


def _processor() -> str:
    """Its name, on a computer where Godot doesn't find it: Linux with an ARM processor."""
    try:
        said = subprocess.run(["lscpu"], capture_output=True, text=True, timeout=10, env={**os.environ, "LC_ALL": "C"}).stdout
    except (OSError, subprocess.SubprocessError):
        said = ""
    names = [name for name in re.findall(r"^Model name:[ \t]*(.+)$", said, re.MULTILINE) if name != "-"]
    return names[0].strip() if names else platform.machine()


def _find_limit(answer: dict[str, Any], window: bool) -> None:
    """Which of the two takes longest for a frame: the processor or the graphics card."""
    cpu, gpu = (sorted(answer.pop(name, [])) for name in ("cpu_ms", "gpu_ms"))
    kind = answer.pop("gpu_type", 0)
    answer["processor"] = answer.get("processor") or _processor()
    if window:
        # 4 is a processor that imitates a graphics card. With OpenGL only its name tells.
        answer["graphics_card"] = kind != 4 and not re.search("llvmpipe|softpipe|swiftshader|basic render", answer["gpu"], re.IGNORECASE)
    if not window or not cpu:
        return
    middle = {"cpu": round(cpu[len(cpu) // 2], 3), "gpu": round(gpu[len(gpu) // 2], 3)}
    answer["measured"].update({"cpu_ms_median": middle["cpu"], "gpu_ms_median": middle["gpu"] or None})
    # Without a graphics card both are the same thing, and there is nothing to say.
    # And when both are done long before the next frame, something else holds it back, such as a limit in the driver.
    waiting = max(middle.values()) < 0.5 * answer["measured"]["frame_ms_median"]
    answer["limited_by"] = None if not middle["gpu"] or not answer["graphics_card"] or waiting else max(middle, key=lambda name: middle[name])


def bench(result: Result, engine: str, project: Path, *, rounds: int, compare: str, output: str, baseline: str, tolerance: float, most: str, **options: Any) -> None:
    """Measures frame times. With --compare, one switch of the engine is measured on and off in turns."""
    if compare and baseline:
        raise Stop("usage", "--compare and --baseline don't go together.", exit_code=2)
    if options["counts"] and (compare or options["adapt"] or not options["window"]):
        raise Stop("usage", "--counts looks at the same moments on every computer, so it doesn't go together with --compare, --adapt or --headless.", exit_code=2)
    before = read_baseline(baseline) if baseline else None
    limits = read_limits(most)
    if compare:
        switches = [f["name"] for f in json.loads((REPO / "engine" / "features.json").read_text(encoding="utf-8"))["features"]]
        if compare not in switches:
            raise Stop("feature_unknown", f"There is no switch '{compare}'.", "./bouldercat features", 2)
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
    path = Path(output).expanduser().resolve() if output else output_folder(project) / ("bench.json" if options["window"] else "bench_headless.json")
    if before:
        compare_with(result, before, tolerance)
    found = {**result.data["measured"], **result.data["peaks"]}
    if unknown := [name for name in limits if not isinstance(found.get(name), (int, float))]:
        raise Stop("usage", f"--most: '{unknown[0]}' was not measured.", f"There are: {', '.join(n for n, v in found.items() if isinstance(v, (int, float)))}.", 2)
    for name, limit in limits.items():
        if found[name] > limit:
            result.problem("over_limit", f"{name} is {found[name]:g}, and may be at most {limit:g}.")
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(result.data, indent=1), encoding="utf-8")
    result.data["saved"] = str(path)


def read_limits(text: str) -> dict[str, float]:
    """draw_calls=500,frame_ms_p99=16.7"""
    limits = {}
    for part in filter(None, text.split(",")):
        name, _, number = part.partition("=")
        try:
            limits[name.strip()] = float(number)
        except ValueError:
            raise Stop("usage", f"--most: '{part}' is not a name and a number.", "For example --most draw_calls=500,frame_ms_p99=16.7", 2) from None
    return limits


_TIMES = ("frame_ms_median", "frame_ms_p99")
_PEAKS = ("draw_calls", "primitives", "video_memory_mb", "memory_mb")
_SPARE_MB = 8.0  # The Compatibility renderer takes a buffer of 2 MB more each time the card is behind. That is the computer, not the game.


def read_baseline(name: str) -> dict[str, Any]:
    """Before measuring, so that a wrong name doesn't cost the whole measurement."""
    try:
        before = json.loads(Path(name).expanduser().read_text(encoding="utf-8"))
        for part, keys in (("measured", _TIMES), ("peaks", _PEAKS)):
            for key in keys:
                float(before[part][key])
    except (OSError, ValueError, KeyError, TypeError) as e:
        raise Stop("baseline_unreadable", f"{name} is not an earlier measurement: {type(e).__name__}: {e}", "Use the file that bench names in data.saved.", 2) from None
    return before


def compare_with(result: Result, before: dict[str, Any], tolerance: float) -> None:
    """Adds a problem for everything that got worse by more than the tolerance (in percent)."""
    now = result.data
    for name in ("renderer", "driver", "gpu", "size", "counts_only"):
        if name in before and before[name] != now.get(name):
            result.problem("not_comparable", f"The baseline was measured with another {name}: {before.get(name)}, now {now.get(name)}.", severity="warning")
    changes = {}
    for name, old, new in [(n, before["measured"][n], now["measured"][n]) for n in _TIMES] + [(n, before["peaks"][n], now["peaks"][n]) for n in _PEAKS]:
        change = 100.0 * (new - old) / old if old else (100.0 if new else 0.0)
        changes[name] = {"before": old, "now": new, "percent": round(change, 1)}
        if name in _TIMES and (now["counts_only"] or now.get("graphics_card") is False):
            continue  # A processor that imitates a card: every computer and every minute is different.
        if name == "video_memory_mb" and now.get("renderer") == "gl_compatibility" and new - old < _SPARE_MB:
            continue
        if change > tolerance:
            result.problem("slower" if name.startswith("frame") else "heavier", f"{name} went from {old} to {new} (+{change:.1f}%).", hint=f"Allowed is {tolerance}%.")
    now["changes"] = changes


_LOOK = ("image", "describe", "layout", "nodes", "limit", "changes")
_FIELDS = {"step": ("frames", "until", "expect", "actions", "keys", "mouse", "touch", "gamepad", "type", "strip", *_LOOK), "state": _LOOK, "reset": ("seed", "reload", *_LOOK), "save": ("name", "replace"), "quit": ()}
_SIGNS = ("=", "!=", ">", ">=", "<", "<=", "has")


def _wrong_condition(name: str, value: Any) -> str:
    if not isinstance(value, dict) or not value:
        return f'{name} is an object such as {{"score": 3, "player:x": {{">": 100}}}}.'
    for key, wanted in value.items():
        if not isinstance(wanted, dict):
            continue
        if not wanted or set(wanted) - set(_SIGNS):
            return f"{name}, {key}: known signs are {', '.join(_SIGNS)}."
        for sign, number in wanted.items():
            if sign[0] in "<>" and (isinstance(number, bool) or not isinstance(number, (int, float))):
                return f"{name}, {key}: {sign} needs a number."
    return ""


MOST_FRAMES = 36000  # Ten minutes of game time.


def _number(value: Any, kind: Any = (int, float)) -> bool:
    return isinstance(value, kind) and not isinstance(value, bool) and math.isfinite(value)


def wrong_step(command: dict[str, Any]) -> str:
    """What is wrong with a step, or nothing. A field that is misspelled must not go by in silence."""
    known = _FIELDS.get(str(command.get("cmd", "step")))
    if known is None:
        return f"Unknown cmd {command['cmd']!r}. Known: {', '.join(_FIELDS)}."
    unknown = [k for k in command if k != "cmd" and k not in known]
    if set(unknown) & {"players", "same", "join", "leave", "net"}:
        return f"{', '.join(unknown)}: for a game that was started with several players, such as with --players 2. See docs/multiplayer.md."
    if unknown:
        return f"Unknown: {', '.join(unknown)}. Known for {command.get('cmd', 'step')}: {', '.join(known) or 'nothing'}."
    actions, keys = command.get("actions", []), command.get("keys", [])
    if not isinstance(actions, (list, dict)) or not isinstance(keys, list) or not all(isinstance(name, str) for name in [*actions, *keys]) or isinstance(actions, dict) and not all(isinstance(s, bool) or _number(s) for s in actions.values()):
        return 'actions and keys are lists, such as ["jump"]; actions can also be an object with strengths, such as {"jump": 0.5}.'
    if not _number(command.get("frames", 1), int) or not 1 <= command.get("frames", 1) <= MOST_FRAMES:
        return f"frames is a whole number from 1 to {MOST_FRAMES}."
    if not _number(command.get("limit", 0), int) or command.get("limit", 0) < 0 or not _number(command.get("seed", 0), int):
        return "limit is a whole number from 0, and seed is a whole number."
    if not all(isinstance(command.get(name, True), bool) for name in ("image", "describe", "layout", "nodes", "changes", "reload")):
        return "image, describe, layout, nodes, changes and reload are true or false."
    if "strip" in command and (type(command["strip"]) is not int or not 2 <= command["strip"] <= 16):
        return "strip is how many pictures go into one, from 2 to 16."
    for name in ("until", "expect"):
        if name in command and (wrong := _wrong_condition(name, command[name])):
            return wrong
    mouse = command.get("mouse", {})
    if not isinstance(mouse, dict) or set(mouse) - {"x", "y", "click", "double", "hold", "wheel"} or not all(_number(mouse.get(name, 0)) for name in ("x", "y")) or not all(mouse.get(name, "left") in ("left", "right", "middle") for name in ("click", "double", "hold")):
        return 'mouse is an object such as {"x": 100, "y": 40, "click": "left"}; click, double and hold are left, right or middle.'
    if not _number(mouse.get("wheel", 0), int) or not -100 <= mouse.get("wheel", 0) <= 100:
        return "wheel is a whole number of notches from -100 to 100: 3 is down, -3 is up."
    touch = command.get("touch", [])
    if not isinstance(touch, list) or len(touch) > 10 or not all(f is None or isinstance(f, dict) and not set(f) - {"x", "y", "to"} and _number(f.get("x", 0)) and _number(f.get("y", 0)) and isinstance(f.get("to", [0, 0]), list) and len(f.get("to", [0, 0])) == 2 and all(_number(n) for n in f.get("to", [0, 0])) for f in touch):
        return 'touch is a list of at most 10 fingers, such as [{"x": 100, "y": 200}, {"x": 300, "y": 200, "to": [400, 200]}]; null is a finger that isn\'t down.'
    pad = command.get("gamepad", {})
    sticks = [pad.get(name, [0, 0]) for name in ("left", "right")] if isinstance(pad, dict) else []
    if not isinstance(pad, dict) or set(pad) - {"buttons", "left", "right", "left_trigger", "right_trigger"} or not isinstance(pad.get("buttons", []), list) or not all(isinstance(b, str) for b in pad.get("buttons", [])) or not all(isinstance(s, list) and len(s) == 2 and all(_number(n) for n in s) for s in sticks) or not all(_number(pad.get(name, 0)) for name in ("left_trigger", "right_trigger")):
        return 'gamepad is an object such as {"buttons": ["a"], "left": [0.5, -1], "right_trigger": 1}; left and right are the sticks, with x to the right and y down.'
    if not isinstance(command.get("type", ""), str) or len(command.get("type", "")) > 1000:
        return "type is a text of at most 1000 characters."
    return ""


def only_changes(old: dict[str, Any], new: dict[str, Any]) -> dict[str, Any]:
    """Of a new observation only what is different from what was told before, and what is gone. See docs/playing.md."""
    short: dict[str, Any] = {**new, "changes": True}
    gone: dict[str, list[str]] = {}
    short["state"] = {k: v for k, v in new["state"].items() if k not in old["state"] or old["state"][k] != v}
    gone["state"] = [k for k in old["state"] if k not in new["state"]]
    for part in ("nodes", "texts"):
        if part not in new:
            continue
        before = {item["path"]: item for item in old.get(part, [])}
        short[part] = []
        for item in new[part]:
            known = before.pop(item["path"], None)
            if known is None or set(known) != set(item) or known.get("type") != item.get("type"):
                short[part].append(item)
            elif known != item:
                short[part].append({k: v for k, v in item.items() if k == "path" or known[k] != v})
        gone[part] = list(before)
        if not short[part]:
            del short[part]
    if not short["state"]:
        del short["state"]
    if any(gone.values()):
        short["gone"] = {k: v for k, v in gone.items() if v}
    return short


class Session:
    """A game that stands still until it gets the next command."""

    def __init__(self, engine: str, project: Path, *, window: bool = False, size: str = "", scene: str = "", seed: int = 1, renderer: str = "", image_width: int = 0, shapes: bool = False, touch: bool = False, timeout: float = 60.0, environment: dict[str, str] | None = None):
        ensure_imported(engine, project, timeout)
        self.result, self.timeout = Result("play"), timeout
        self.engine, self.project = engine, project
        self.start = {"scene": scene, "seed": seed, "size": size, "touch": touch}
        self.seed = seed
        self.steps: list[dict[str, Any]] = []  # What was played since the start or the last reset, for save.
        self.went_wrong = ""
        self.told: dict[str, Any] = {}  # The last observation, for "changes".
        job = {"mode": "play", "scene": scene, "seed": seed, "output": str(output_folder(project) / "play_%d.png"), "image_width": image_width, "touch": touch}
        self.game = Game(engine, project, job, self.result, window=window, size=size, renderer=renderer, arguments=_SHAPES if shapes else None, environment=environment)
        try:
            self.first = self.told = self._answer()
            self.frame = int(self.first.get("frame", 0))
        except BaseException:
            self.game.stop()
            raise

    def _answer(self) -> dict[str, Any]:
        for message in self.game.messages(self.timeout):
            if message.get("event") in ("observation", "error"):
                break
            if message.get("event") in ("result", "quit"):
                message = {"reason": "the game quit by itself", **message, "event": "ended"}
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
        wrong = wrong_step(command)
        if wrong:
            return {"event": "error", "message": wrong}
        kind = command.get("cmd", "step")
        if kind == "save":
            from .recording import save

            return save(self, str(command.get("name", "")), bool(command.get("replace")))
        if kind == "reset":
            self.seed = int(command.get("seed", self.seed))
            self.steps, self.went_wrong = [], ""
            command = {**command, "seed": self.seed}
        self.game.send(command)
        answer = self._answer()
        if answer["event"] == "observation":
            full = {**{k: self.told[k] for k in ("nodes", "texts") if k in self.told}, **answer}
            if command.get("changes") and kind != "reset" and self.told.get("event") == "observation":
                answer = only_changes(self.told, answer)
            self.told = full
        if kind in ("step", "reset"):
            step = {k: v for k, v in command.items() if k not in (*_LOOK, "strip")}
            frame = int(answer.get("frame", self.frame))
            if "until" in step and "frames" not in step:
                # A test must notice when something takes far longer than it did, but not fail over a small change.
                step["frames"] = max(2 * (frame - self.frame), frame - self.frame + 30)
            self.frame = frame
            self.steps.append(step)
            errors = [p["message"] for p in answer.get("problems", []) if p["severity"] == "error"]
            if errors and not self.went_wrong:
                self.went_wrong = errors[0]
        return answer

    def close(self) -> None:
        self.game.send({"cmd": "quit"})
        try:
            self.game.process.wait(5)
        except subprocess.TimeoutExpired:
            pass
        self.game.stop()


def play(result: Result, engine: str, project: Path, steps: list[dict[str, Any]], **options: Any) -> None:
    from .network import begin

    looks = [part for s in steps for part in (s, *(p for p in (s.get("players") or {}).values() if isinstance(p, dict)))]
    session = begin(engine, project, window=options.pop("window") or any(s.get("image") or s.get("describe") or "strip" in s for s in looks), **options)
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
            result.problem("bad_step", observation["message"], hint="Nothing was done for this step. See docs/playing.md.")
            result.problems[-1]["step"] = number
    result.data["observations"] = observations
