"""Makes a finished game that runs without this repository, for Windows, Linux, macOS or a web page."""

from __future__ import annotations

import hashlib
import io
import json
import os
import re
import shutil
import subprocess
import urllib.request
import zipfile
from pathlib import Path

from . import browser, engine, project
from .result import Result, Stop, TemporaryFolder

PIN = json.loads((engine.ENGINE / "templates.json").read_text(encoding="utf-8"))
PLATFORMS = {"windows": ("Windows Desktop", ".exe"), "linux": ("Linux", ".x86_64"), "macos": ("macOS", ".zip"), "web": ("Web", ".html")}
LEAVE = shutil.ignore_patterns(".git", ".bouldercat")
# Files that are not resources of the engine are only taken along when they are named.
DATA = "*.talk,*.json,*.txt,*.csv,*.cfg"


class Remote(io.RawIOBase):
    """A file on a server of which only parts are read. The archive is 1.3 GB, one engine in it about 30 MB."""

    def __init__(self, url: str):
        with urllib.request.urlopen(urllib.request.Request(url, method="HEAD"), timeout=60) as answer:
            self.url, self.size, self.at = answer.url, int(answer.headers["Content-Length"]), 0

    def readable(self) -> bool:
        return True

    def seekable(self) -> bool:
        return True

    def tell(self) -> int:
        return self.at

    def seek(self, offset: int, whence: int = 0) -> int:
        self.at = offset + (0, self.at, self.size)[whence]
        return self.at

    def readinto(self, buffer: memoryview) -> int:  # type: ignore[override]
        if self.at >= self.size or not len(buffer):
            return 0
        last = min(self.at + len(buffer), self.size) - 1
        with urllib.request.urlopen(urllib.request.Request(self.url, headers={"Range": f"bytes={self.at}-{last}"}), timeout=60) as answer:
            if answer.status != 206:
                raise OSError("the server doesn't send parts of a file")
            data = answer.read()
        buffer[:len(data)] = data
        self.at += len(data)
        return len(data)


def template(platform: str) -> Path:
    """The engine that goes into the game. Downloaded once, checked by checksum."""
    pin = PIN["files"][platform]
    target = engine.STATE / "templates" / PIN["tag"] / pin["name"]
    if target.is_file():
        return target
    engine.log(f"Downloading {pin['name']} from {PIN['url']}")
    try:
        with zipfile.ZipFile(io.BufferedReader(Remote(PIN["url"]), 1 << 23)) as archive:
            data = archive.read(f"templates/{pin['name']}")
    except (OSError, zipfile.BadZipFile, KeyError) as e:
        raise Stop("download_failed", f"The engine for {platform} could not be downloaded: {e}") from None
    if hashlib.sha512(data).hexdigest() != pin["sha512"]:
        raise Stop("checksum_wrong", "The download doesn't match the checksum in engine/templates.json. It was thrown away.")
    target.parent.mkdir(parents=True, exist_ok=True)
    half = target.with_name(f"{target.name}.{os.getpid()}")
    half.write_bytes(data)
    half.chmod(0o755)
    os.replace(half, target)
    return target


def _preset(platform: str, custom: Path, include: str, title: str) -> str:
    kind, _ = PLATFORMS[platform]
    own = {
        "web": "variant/thread_support=false\nvariant/extensions_support=false\nvram_texture_compression/for_desktop=true\nhtml/canvas_resize_policy=2\nhtml/focus_canvas_on_start=true\n",
        # An Apple processor starts nothing without a signature. This one says only that the files belong together, not who made them.
        "macos": f'binary_format/architecture="universal"\napplication/bundle_identifier="org.bouldercat.{re.sub("[^A-Za-z0-9-]", "-", title)}"\ncodesign/codesign=1\nnotarization/notarization=0\n',
    }.get(platform, 'binary_format/embed_pck=true\nbinary_format/architecture="x86_64"\ntexture_format/s3tc_bptc=true\n')
    return (
        f'[preset.0]\n\nname="bouldercat"\nplatform="{kind}"\nrunnable=true\ndedicated_server=false\ncustom_features=""\nexport_filter="all_resources"\n'
        f'include_filter={json.dumps(include)}\nexclude_filter="tests/*,TASK.md,export_presets.cfg"\nexport_path=""\n\n'
        f'[preset.0.options]\n\ncustom_template/debug=""\ncustom_template/release={json.dumps(custom.as_posix())}\n{own}'
    )


def export(result: Result, path: str, folder: Path, *, platform: str, output: str, include: str, timeout: float) -> None:
    name = re.search(r'^config/name="(.*)"', (folder / "project.godot").read_text(encoding="utf-8", errors="replace"), re.M)
    title = re.sub(r"[^\w-]+", "_", name[1] if name else folder.name).strip("_") or "game"
    target = Path(output).expanduser().resolve() if output else project.output_folder(folder) / "export" / platform
    if target.exists() and (not target.is_dir() or output and any(target.iterdir())):
        raise Stop("folder_not_empty", f"{target} is not empty.", "Choose another folder with --output.", 2)
    if target != folder and folder in target.parents and (folder / ".bouldercat") not in target.parents:
        raise Stop("usage", "The finished game can't be inside the project, because the next export would take it along.", "Leave out --output, or choose a folder outside the project.", 2)

    checked = Result("check")
    project.check(checked, path, folder, timeout)
    result.problems += checked.problems
    if not result.ok:
        result.next.append(f'./bouldercat check "{folder}"')
        return
    custom = template(platform)
    file = target / ("index.html" if platform == "web" else title + PLATFORMS[platform][1])
    with TemporaryFolder() as place:
        # In a copy, so that nothing in the project changes, such as an export_presets.cfg of its own.
        copy, made = Path(place) / "project", Path(place) / "made"
        shutil.copytree(folder, copy, ignore=LEAVE)
        made.mkdir()
        (copy / "export_presets.cfg").write_text(_preset(platform, custom, ",".join(x for x in (DATA, include) if x), title), encoding="utf-8")
        log = project.Log(result, copy)
        try:
            done = engine.work([path, "--headless", "--path", str(copy), "--export-release", "bouldercat", str(made / file.name)], timeout)
        except subprocess.TimeoutExpired:
            raise Stop("timeout", f"The export took longer than {timeout:.0f} seconds.", "Pass --timeout.", 1) from None
        for line in (done.stdout + done.stderr).decode("utf-8", "replace").splitlines():
            log.feed(line)
        log.close()
        if not (made / file.name).is_file():
            if result.ok:
                result.problem("export_failed", f"The engine made no game (exit code {done.returncode}).")
                result.data["log_tail"] = log.tail[-20:]
            return
        if not output and target.exists():
            shutil.rmtree(target)  # Of the export before this one, in .bouldercat.
        shutil.copytree(made, target, dirs_exist_ok=True)
    files = sorted(p for p in target.rglob("*") if p.is_file())
    result.data.update({"platform": platform, "game": str(file), "files": [p.relative_to(target).as_posix() for p in files], "megabytes": round(sum(p.stat().st_size for p in files) / 1e6, 1)})
    if platform == engine.host() and (platform != "linux" or engine.machine() == "x86_64"):
        with TemporaryFolder() as place:
            if platform == "macos":
                engine.unpack(file, Path(place))
                _try(result, next(Path(place).glob("*.app/Contents/MacOS/*")), folder)
            else:
                file.chmod(0o755)
                _try(result, file, folder)
    else:
        result.data["tried"] = platform == "web" and browser.look(result, target, project.output_folder(folder) / "web.png", project.Log(result, folder))
    if platform == "web":
        result.next.append(f'python3 -m http.server --directory "{target}"')


def _try(result: Result, file: Path, folder: Path) -> None:
    """Starts the finished game for two seconds, without a window."""
    saves, log = project.Saves(folder, False), project.Log(result, folder)
    try:
        done = subprocess.run([str(file), "--headless", "--fixed-fps", "60", "--quit-after", "120", "--audio-driver", "Dummy"], cwd=file.parent, stdin=subprocess.DEVNULL, capture_output=True, timeout=60, env={**os.environ, project.Saves.VARIABLE: saves.folder.name})
        for line in (done.stdout + done.stderr).decode("utf-8", "replace").splitlines():
            log.feed(line)
        log.close()
        if done.returncode != 0:
            result.problem("export_doesnt_run", f"The finished game stopped with exit code {done.returncode}.", hint="A finished game doesn't check scripts while they run. An error that 'run' only reports, such as a call on null, can end it.")
    except subprocess.TimeoutExpired:
        result.problem("export_doesnt_run", "The finished game didn't quit within 60 seconds.")
    finally:
        saves.close()
    result.data["tried"] = True
