"""Finding, downloading, building and changing the engine."""

from __future__ import annotations

import hashlib
import http.client
import json
import os
import platform
import shutil
import stat
import subprocess
import sys
import urllib.request
import zipfile
from pathlib import Path
from typing import Any

from . import progress
from .result import REPO, Result, Stop, TemporaryFolder

STATE = Path(os.environ.get("BOULDERCAT_HOME") or REPO / ".bouldercat").absolute()  # Everything that is downloaded or built. Not in git.
SOURCE = STATE / "source"
ENGINE = REPO / "engine"
UPSTREAM = json.loads((ENGINE / "upstream.json").read_text(encoding="utf-8"))
OURS = json.loads((ENGINE / "downloads.json").read_text(encoding="utf-8"))
BAD_START = 0xC06D007F  # On Windows Godot ends before it has begun, now and then on a busy computer: github.com/godotengine/godot/issues/125418


def log(text: str) -> None:
    print(text, file=sys.stderr, flush=True)


def host() -> str:
    return {"Windows": "windows", "Linux": "linux", "Darwin": "macos"}.get(platform.system(), platform.system().lower())


def machine() -> str:
    return platform.machine().lower().replace("amd64", "x86_64").replace("aarch64", "arm64")


def run(command: list[str], **options: Any) -> subprocess.CompletedProcess[str]:
    return subprocess.run(command, text=True, encoding="utf-8", errors="replace", **options)


USER_FOLDER = {"win32": "APPDATA", "darwin": "HOME"}.get(sys.platform, "XDG_DATA_HOME")


def work(command: list[str], timeout: float, cwd: str | Path | None = None, settings: str = "", more: dict[str, str] | None = None) -> subprocess.CompletedProcess[bytes]:
    """Runs the editor for a job without a game, such as an import. With a user folder of its own, because the sandbox of an
    agent can close the real one. `settings` is what the settings file of the editor says."""
    with TemporaryFolder() as own:
        environment = {**os.environ, **(more or {}), USER_FOLDER: own}
        if settings:
            place = {"win32": "Godot", "darwin": "Library/Application Support/Godot"}.get(sys.platform, "godot")
            if place == "godot":
                environment["XDG_CONFIG_HOME"] = own
            file = Path(own) / place / f"editor_settings-{'.'.join(UPSTREAM['godot']['tag'].split('-')[0].split('.')[:2])}.tres"
            file.parent.mkdir(parents=True)
            file.write_text(settings, encoding="utf-8")
        return progress.run(command, cwd=cwd, timeout=timeout, env=environment)


def git(*arguments: str, cwd: Path = SOURCE) -> str:
    done = run(["git", *arguments], cwd=cwd, capture_output=True)
    if done.returncode != 0:
        raise Stop("git_failed", f"git {' '.join(arguments[:2])} failed: {done.stderr.strip()[-400:]}")
    return done.stdout


def remember(kind: str, path: Path) -> None:
    STATE.mkdir(parents=True, exist_ok=True)
    (STATE / "engine.json").write_text(json.dumps({"kind": kind, "path": str(path)}, indent=1), encoding="utf-8")


def find(explicit: str | None = None) -> dict[str, str]:
    """Where the engine is: --engine, the variable BOULDERCAT_ENGINE, or what 'setup' or 'build' left behind."""
    given = explicit or os.environ.get("BOULDERCAT_ENGINE")
    if given:
        path = Path(given).expanduser()
        if not path.is_file():
            raise Stop("engine_not_found", f"There is no engine at {path}.", "Check --engine or the environment variable BOULDERCAT_ENGINE.")
        return {"path": str(path.resolve()), "kind": kind_of(path)}
    try:
        known = json.loads((STATE / "engine.json").read_text(encoding="utf-8"))
        if Path(known["path"]).is_file():
            return known
    except (OSError, ValueError, KeyError):
        pass
    raise Stop("engine_not_found", "No engine yet.", "Run './bouldercat setup' (a minute).")


def kind_of(path: Path) -> str:
    return "bouldercat" if ".bouldercat." in version(path) else "godot"


def unpack(archive: Path, folder: Path) -> None:
    """With the files that can be started, which zipfile forgets about."""
    with zipfile.ZipFile(archive) as z:
        for entry in z.infolist():
            made = Path(z.extract(entry, folder))
            if entry.external_attr >> 16 & stat.S_IXUSR and made.is_file():
                made.chmod(made.stat().st_mode | 0o111)


def fetch(pin: dict[str, str], folder: Path, listed: str) -> Path:
    """Downloads an archive with an engine once, checks it against the checksum in the file 'listed', and unpacks it."""
    target = folder / pin["executable"]
    if target.is_file():
        return target
    folder.mkdir(parents=True, exist_ok=True)
    archive = folder / f"download_{os.getpid()}.zip"
    log(f"Downloading {pin['url']}")
    try:
        with urllib.request.urlopen(pin["url"], timeout=60) as source, archive.open("wb") as file:
            shutil.copyfileobj(source, file)
    except (OSError, http.client.HTTPException) as e:
        archive.unlink(missing_ok=True)
        raise Stop("download_failed", f"The download of the engine failed: {e}", "Is there a network, and may it reach github.com? Or install Godot 4.8 yourself and set BOULDERCAT_ENGINE to its path.") from None
    if hashlib.sha512(archive.read_bytes()).hexdigest() != pin["sha512"]:
        archive.unlink()
        raise Stop("checksum_wrong", f"The download doesn't match the checksum in {listed}. It was thrown away.")
    # On a Mac the engine is a folder. Its name there has no version, so it goes into one that has.
    inside = pin["executable"].rpartition("/Godot.app/")[0]
    half = folder / f"unpacked_{os.getpid()}"
    unpack(archive, half)
    archive.unlink()
    if inside:
        shutil.rmtree(folder / inside, ignore_errors=True)
        half.rename(folder / inside)
    else:
        for part in half.iterdir():  # The licenses too, when they are in it.
            if (folder / part.name).is_dir():
                shutil.rmtree(folder / part.name)  # Of a download that was stopped halfway.
            os.replace(part, folder / part.name)
        half.rmdir()
    target.chmod(target.stat().st_mode | stat.S_IXUSR)
    return target


def ours(part: str, system: str) -> Path | None:
    """Bouldercat Engine from our own release: the "editor", or the "template" that goes into a game. None if there is none."""
    pin = OURS[part].get(system)
    return fetch(pin, STATE / "bouldercat" / OURS["tag"] / f"{part}-{system}", "engine/downloads.json") if pin else None


def setup(result: Result, official: bool = False) -> None:
    """Downloads Bouldercat Engine, or the official Godot where there is no Bouldercat Engine for this computer."""
    system = f"{host()}-{machine()}"
    kind, target = "bouldercat", None if official else ours("editor", system)
    if target is None:
        pin = UPSTREAM["godot"]["downloads"].get(system)
        if pin is None:
            raise Stop("no_download", f"There is no pinned download for {system}.", "Install Godot 4.8 yourself and set BOULDERCAT_ENGINE to its path.")
        kind, target = "godot", fetch(pin, STATE / "godot", "engine/upstream.json")
    result.data["engine"] = {"path": str(target), "kind": kind, "version": version(target)}
    remember(kind, target)
    result.next.append("./bouldercat new my_game")


def version(path: str | Path) -> str:
    try:
        for _ in range(3):
            done = run([str(path), "--headless", "--version"], capture_output=True, timeout=60)
            if done.returncode != BAD_START:
                break
        lines, why = done.stdout.strip().splitlines(), done.stderr.strip()[-300:] or f"exit code {done.returncode}"
    except (OSError, subprocess.TimeoutExpired) as e:
        lines, why = [], str(e)
    if not lines:
        raise Stop("engine_not_working", f"{path} doesn't start as an engine: {why}", "Is it the right file for this computer? On Linux a library may be missing. './bouldercat setup --official' takes the official Godot.")
    return lines[-1]


# --------------------------------------------------------------------------------------------------------------------------
# Building


def _checkout(name: str, folder: Path) -> None:
    pin = UPSTREAM[name]
    if not (folder / ".git").exists():
        folder.mkdir(parents=True, exist_ok=True)
        git("init", "-q", cwd=folder)
        git("config", "core.autocrlf", "false", cwd=folder)
    have = run(["git", "rev-parse", "-q", "--verify", f"{pin['commit']}^{{commit}}"], cwd=folder, capture_output=True)
    if have.returncode != 0:
        log(f"Fetching {name} {pin['tag']}")
        git("fetch", "-q", "--depth", "1", pin["repository"], f"refs/tags/{pin['tag']}", cwd=folder)
    git("cat-file", "-e", f"{pin['commit']}^{{commit}}", cwd=folder)  # Fails when the tag was moved.
    git("checkout", "-q", "-f", pin["commit"], cwd=folder)


def source_state() -> str:
    """A checksum of everything in engine/ that ends up in the source."""
    h = hashlib.sha256(json.dumps(UPSTREAM, sort_keys=True).encode())
    for path in sorted(p for part in ("src", "branding") for p in (ENGINE / part).rglob("*") if p.is_file()) + [ENGINE / "upstream.patch"]:
        h.update(path.relative_to(ENGINE).as_posix().encode() + b"\0" + path.read_bytes())
    return h.hexdigest()


def prepare(result: Result, *, reset: bool = False, streamline: bool = True) -> None:
    """Puts Godot with our changes in .bouldercat/source."""
    marker = STATE / "source-state"
    wanted = source_state()
    if marker.is_file() and marker.read_text() == wanted and not reset:
        result.data["source"] = str(SOURCE)
        return
    if marker.is_file() and not reset and git("status", "--porcelain").strip():
        raise Stop("source_changed", "Files in .bouldercat/source were changed, and engine/ was changed too.", "Save your changes with './bouldercat engine-save', or throw them away with './bouldercat build --reset'.")
    marker.unlink(missing_ok=True)
    _checkout("godot", SOURCE)
    git("clean", "-q", "-fd", "-e", "bin/", "-e", ".scons*")
    git("apply", "--whitespace=nowarn", str(ENGINE / "upstream.patch"))
    shutil.copytree(ENGINE / "src", SOURCE, dirs_exist_ok=True)
    for name, target in UPSTREAM["branding"].items():
        shutil.copyfile(ENGINE / "branding" / name, SOURCE / target)
    for name in ["mimalloc"] + (["streamline"] if streamline else []):
        folder = STATE / name
        _checkout(name, folder)
        for part, target in UPSTREAM[name]["files"].items():
            if (folder / part).is_dir():
                shutil.copytree(folder / part, SOURCE / target, dirs_exist_ok=True)
            else:
                (SOURCE / target).parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(folder / part, SOURCE / target)
    # One commit of its own, so that 'engine-save' can see what somebody changed afterwards.
    git("add", "-A")
    git("-c", "user.name=bouldercat", "-c", "user.email=bouldercat@localhost", "-c", "commit.gpgsign=false", "commit", "-q", "-m", "Bouldercat Engine")
    marker.write_text(wanted)
    result.data["source"] = str(SOURCE)


def build(result: Result, *, target: str, system: str = "", jobs: int, reset: bool, optimize_for: str, extra: list[str]) -> None:
    prepare(result, reset=reset)
    scons = shutil.which("scons")
    command = [scons] if scons else [sys.executable, "-m", "SCons"]
    if run([*command, "--version"], capture_output=True).returncode != 0:
        raise Stop("scons_missing", "SCons is not installed.", "python -m pip install scons")
    system = system or host()
    name = {"windows": "windows", "linux": "linuxbsd", "macos": "macos"}[system]
    command += [f"platform={name}", f"target={target}", f"-j{jobs}", "debug_symbols=no", "bc_mimalloc=yes" if system == "windows" else "bc_mimalloc=no"]
    if optimize_for:
        command.append(f"cxxflags=-march={optimize_for}")
        command.append(f"cflags=-march={optimize_for}")
    if system == "windows":
        command.append("d3d12=no")
    if target != "editor":
        command.append("disable_path_overrides=no")  # The commands here start a game with --path and --script.
    if shutil.which("ccache"):
        command += ["c_compiler_launcher=ccache", "cpp_compiler_launcher=ccache"]
    command += extra
    log_file = STATE / "build.log"
    log(f"Building, the log is in {log_file}")
    with log_file.open("w", encoding="utf-8") as output:
        done = run(command, cwd=SOURCE, stdout=output, stderr=subprocess.STDOUT, env={**os.environ, "BUILD_NAME": "bouldercat"})
    result.data["log"] = str(log_file)
    if done.returncode != 0:
        if "Python `zstandard` module is needed" in log_file.read_text(encoding="utf-8", errors="replace"):
            raise Stop("zstandard_missing", "The Python package zstandard is not installed.", "python -m pip install zstandard")
        for number, line in enumerate(log_file.read_text(encoding="utf-8", errors="replace").splitlines()):
            if ": error" in line or line.startswith("ERROR:") or "fatal error" in line or line.startswith("scons: ***"):
                parts = line.split(":")
                where = parts[0] if len(parts) > 2 and parts[1].isdigit() else ""
                result.problem("build_error", line.strip()[:400], file=where, line=int(parts[1]) if where else 0)
            if len(result.problems) >= 20:
                break
        if not result.problems:
            result.problem("build_error", "The build failed.", hint=f"See the end of {log_file}.")
        return
    built = sorted((SOURCE / "bin").glob(f"godot.{name}.{target}.*"), key=lambda p: p.stat().st_mtime)
    built = [p for p in built if p.is_file() and p.suffix in ("", ".exe", ".x86_64", ".arm64") and ".console" not in p.name]
    if not built:
        raise Stop("build_result_missing", "The build finished but there is no executable.", f"See {log_file}.")
    result.data["engine"] = {"path": str(built[-1]), "kind": "bouldercat"}
    if system != host():
        return
    result.data["engine"]["version"] = version(built[-1])
    if target == "editor":
        remember("bouldercat", built[-1])


def save(result: Result, tree: Path | None = None) -> None:
    """Writes changes made in the source tree back to engine/: new files as files, changes to files of Godot as a patch."""
    if REPO.parent.name == "node_modules":
        raise Stop("needs_clone", "This is the npm package. An update of it would throw your changes away.", "git clone https://github.com/laaielichter/bouldercat-engine, and work there.")
    tree = tree or SOURCE
    base = UPSTREAM["godot"]["commit"]
    skip = [f":(exclude){t}" for part in ("mimalloc", "streamline") for t in UPSTREAM[part]["files"].values()]
    skip += [f":(exclude){t}" for t in UPSTREAM["branding"].values()]
    git("add", "-A", "-N", cwd=tree)
    added = git("diff", "--name-only", "--diff-filter=A", base, "--", ".", *skip, cwd=tree).split()
    changed = git("diff", "--name-only", "--diff-filter=MDT", base, "--", ".", *skip, cwd=tree).split()
    shutil.rmtree(ENGINE / "src", ignore_errors=True)
    for name in added:
        target = ENGINE / "src" / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(tree / name, target)
    patch = git("diff", "--no-color", "--no-ext-diff", "--full-index", base, "--", *changed, cwd=tree) if changed else ""
    (ENGINE / "upstream.patch").write_text(patch, encoding="utf-8", newline="\n")
    if tree == SOURCE:
        (STATE / "source-state").write_text(source_state())
    result.data.update({"new_files": len(added), "changed_files": len(changed), "patch_lines": patch.count("\n")})
    result.next.append("git diff engine/")
