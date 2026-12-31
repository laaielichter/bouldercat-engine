"""Makes a finished game that runs without this repository, for Windows, Linux, macOS, Android or a web page."""

from __future__ import annotations

import hashlib
import html
import io
import json
import os
import re
import shutil
import subprocess
import urllib.request
import zipfile
from collections import Counter
from pathlib import Path
from typing import Any

from . import android, browser, csharp, engine, progress, project, sizes
from .result import Result, Stop, TemporaryFolder

PIN = json.loads((engine.ENGINE / "templates.json").read_text(encoding="utf-8"))
PLATFORMS = {"windows": ("Windows Desktop", ".exe"), "linux": ("Linux", ".x86_64"), "macos": ("macOS", ".zip"), "android": ("Android", ".apk"), "web": ("Web", ".html")}
LEAVE = shutil.ignore_patterns(".git", ".bouldercat")
# Files that are not resources of the engine are only taken along when they are named.
DATA = "*.talk,*.quests,*.json,*.txt,*.csv,*.cfg"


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


def template(platform: str, kind: str = "godot") -> Path:
    """The engine that goes into the game: of the kind the game was made with, if there is one for that platform. Downloaded
    once, checked by checksum."""
    if kind == "bouldercat" and (own := engine.ours("template", f"{platform}-x86_64")):
        return own
    where = PIN["dotnet"] if kind == "dotnet" else PIN
    pin = where["files"][platform]
    target = engine.STATE.joinpath("templates", PIN["tag"], *(["dotnet"] if kind == "dotnet" else []), pin["name"])
    if target.is_file():
        return target
    engine.log(f"Downloading {pin['name']} from {where['url']}")
    try:
        with zipfile.ZipFile(io.BufferedReader(Remote(where["url"]), 1 << 23)) as archive:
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


def _about(folder: Path) -> dict[str, str]:
    """What project.godot tells about the game."""
    text = (folder / "project.godot").read_text(encoding="utf-8", errors="replace")
    found = {name: re.search(rf'^config/{name}="((?:[^"\\]|\\.)*)"', text, re.M | re.S) for name in ("name", "description", "version", "icon", "id")}
    about = {name: re.sub(r"\\(.)", r"\1", m[1], flags=re.S) if m else "" for name, m in found.items()}
    about["name"] = about["name"] or folder.name
    about["title"] = re.sub(r"[^\w-]+", "_", about["name"]).strip("_") or "game"
    if not about["id"]:  # The name under which a phone or a Mac knows the game. Two games with the same one replace each other.
        short = re.sub(r"[^a-z0-9]", "", about["name"].lower()) + ("" if about["name"].isascii() else hashlib.sha256(about["name"].encode()).hexdigest()[:8])
        about["id"] = "org.bouldercat." + ("" if short[:1].isalpha() else "game") + short
    return about


def _preset(platform: str, custom: Path, include: str, about: dict[str, str], more: dict[str, Any]) -> str:
    computer = {"binary_format/embed_pck": True, "binary_format/architecture": "x86_64", "texture_format/s3tc_bptc": True}
    line = " ".join(about["description"].split())
    own = {
        # Windows shows the description in its list of running programs, so there it is the name.
        "windows": {**computer, "application/product_name": about["name"], "application/file_description": about["name"]},
        "linux": computer,
        # An Apple processor starts nothing without a signature. This one says only that the files belong together, not who made them.
        "macos": {"binary_format/architecture": "universal", "application/bundle_identifier": about["id"], "codesign/codesign": 1, "notarization/notarization": 0},
        "android": more,
        "web": {"variant/thread_support": False, "variant/extensions_support": False, "vram_texture_compression/for_desktop": True, "html/canvas_resize_policy": 2, "html/focus_canvas_on_start": True,
                "html/head_include": f'<meta name="description" content="{html.escape(line)}">' if line else ""},
    }[platform]
    options = {"custom_template/debug": "", "custom_template/release": custom.as_posix(), **own}
    return (
        f'[preset.0]\n\nname="bouldercat"\nplatform="{PLATFORMS[platform][0]}"\nrunnable={json.dumps(platform != "android")}\ndedicated_server=false\ncustom_features=""\nexport_filter="all_resources"\n'
        f'include_filter={json.dumps(include, ensure_ascii=False)}\nexclude_filter="tests/*,TASK.md,export_presets.cfg"\nexport_path=""\n\n[preset.0.options]\n\n' + "".join(f"{name}={json.dumps(value, ensure_ascii=False)}\n" for name, value in options.items())
    )


def export(result: Result, path: str, folder: Path, *, platform: str, output: str, include: str, timeout: float, key: str = "", install: bool = False) -> None:
    about = _about(folder)
    target = Path(output).expanduser().resolve() if output else project.output_folder(folder) / "export" / platform
    if target.exists() and (not target.is_dir() or output and any(target.iterdir())):
        raise Stop("folder_not_empty", f"{target} is not empty.", "Choose another folder with --output.", 2)
    if target != folder and folder in target.parents and (folder / ".bouldercat") not in target.parents:
        raise Stop("usage", "The finished game can't be inside the project, because the next export would take it along.", "Leave out --output, or choose a folder outside the project.", 2)

    if platform != "android" and (key or install):
        raise Stop("usage", "--key and --install are only for Android.", "Add --platform android.", 2)
    pem = Path(key).expanduser().resolve() if key else engine.STATE / "android.pem"
    if folder in pem.parents:
        raise Stop("usage", "The key can't be inside the project: whoever has it can make an update of your game.", "Keep it in a folder of its own.", 2)
    in_csharp = csharp.used(folder)
    if in_csharp and platform not in PIN["dotnet"]["files"]:
        raise Stop("no_dotnet_export", "Godot has no engine for the web that runs C#." if platform == "web" else "A game in C# can't be exported for Android with this command yet.", f"These work: {', '.join(PIN['dotnet']['files'])}.", 1)
    adb = android.phone() if install else ""

    checked = Result("check")
    project.check(checked, path, folder, timeout)
    result.problems += checked.problems
    if not result.ok:
        result.next.append(f'./bouldercat check "{folder}"')
        return
    progress.tell(1, 4, "checked")
    custom = template(platform, "dotnet" if in_csharp else engine.kind_of(Path(path)))
    progress.tell(2, 4, "making the game")
    file = target / ("index.html" if platform == "web" else about["title"] + PLATFORMS[platform][1])
    with TemporaryFolder() as place:
        # In a copy, so that nothing in the project changes, such as an export_presets.cfg of its own.
        copy, made = Path(place) / "project", Path(place) / "made"
        shutil.copytree(folder, copy, ignore=LEAVE)
        made.mkdir()
        settings, more = "", {}
        if in_csharp:
            csharp.write_solution(copy)
        if platform == "android":
            width, height = map(int, project.own_size(folder).split("x"))
            settings, more = android.pretend_tools(Path(place) / "tools"), android.options(result, copy, Path(place), about, (width, height), path)
        (copy / "export_presets.cfg").write_text(_preset(platform, custom, ",".join(x for x in (DATA, include) if x), about, more), encoding="utf-8")
        log = project.Log(result, copy)
        try:
            done = engine.work([path, "--headless", "--path", str(copy), "--export-release", "bouldercat", str(made / file.name)], timeout, settings=settings, more=csharp.environment(path) if in_csharp else None)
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
        if platform == "android":
            is_new = not pem.is_file()
            if is_new:
                android.write_key(android.new_key("Bouldercat"), pem)
            android.sign(made / file.name, android.read_key(pem))
            result.data.update({"id": about["id"], "key": str(pem)})
            if is_new:
                result.next.append(f"Keep {pem} and show it to nobody: a phone takes an update of this game only when it is signed with the same key.")
        if not output and target.exists():
            shutil.rmtree(target)  # Of the export before this one, in .bouldercat.
        shutil.copytree(made, target, dirs_exist_ok=True)
    files = sorted(p for p in target.rglob("*") if p.is_file())
    result.data.update({"platform": platform, "engine": "godot" if PIN["tag"] in custom.parts else "bouldercat", "game": str(file), "files": _listed(target, files), "megabytes": round(sum(p.stat().st_size for p in files) / 1e6, 1)})
    sizes.tell(result, folder, file, sum(p.stat().st_size for p in files))
    if platform == engine.host() and (platform != "linux" or engine.machine() == "x86_64"):
        progress.tell(3, 4, "trying the finished game")
        with TemporaryFolder() as place:
            if platform == "macos":
                engine.unpack(file, Path(place))
                _try(result, next(Path(place).glob("*.app/Contents/MacOS/*")), folder)
            else:
                file.chmod(0o755)
                _try(result, file, folder)
    elif platform == "android":
        result.data["tried"] = install and android.look(result, adb, file, about["id"], project.output_folder(folder) / "phone.png", project.Log(result, folder))
        if not install:
            result.next.append(f'./bouldercat export "{folder}" --platform android --install')
    else:
        result.data["tried"] = platform == "web" and browser.look(result, target, project.output_folder(folder) / "web.png", project.Log(result, folder))
    if platform == "web":
        result.next.append(f'python3 -m http.server --directory "{target}"')


def _listed(target: Path, files: list[Path]) -> list[str]:
    """Of a folder with very much in it, such as .NET next to a game in C#, only how much."""
    names = [p.relative_to(target).as_posix() for p in files]
    folders = Counter(name.partition("/")[0] for name in names if "/" in name)
    return [name for name in names if folders[name.partition("/")[0]] <= 20] + [f"{folder}/ ({count} files)" for folder, count in folders.items() if count > 20]


def _try(result: Result, file: Path, folder: Path) -> None:
    """Starts the finished game for two seconds, without a window."""
    saves, log = project.Saves(folder, False), project.Log(result, folder)
    try:
        done = progress.run([str(file), "--headless", "--fixed-fps", "60", "--quit-after", "120", "--audio-driver", "Dummy"], cwd=file.parent, timeout=60, env={**os.environ, project.Saves.VARIABLE: saves.folder.name})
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
