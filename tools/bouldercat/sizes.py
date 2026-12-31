"""Tells what takes the room in a finished game: the engine, and which files of the game, as they are after their import."""

from __future__ import annotations

import io
import re
import struct
import zipfile
from collections import Counter
from collections.abc import Callable
from pathlib import Path, PurePosixPath
from typing import Any

from .result import Result
from .scenes import REFERENCE, Section, _walk, parse, plain_text

MOST = 10
_KINDS = {
    "pictures": "png jpg jpeg webp svg bmp tga exr hdr ktx dds", "sounds": "wav ogg mp3", "models": "glb gltf fbx obj blend dae", "scenes": "tscn scn", "resources": "tres res",
    "scripts": "gd gdc cs", "shaders": "gdshader gdshaderinc", "fonts": "ttf otf woff woff2 fnt",
}
_KIND = {ending: kind for kind, endings in _KINDS.items() for ending in endings.split()}
_PATH = re.compile(r'^path(?:\.\w+)?="res://([^"]+)"', re.M)
_ONE_MB = 1e6


class _Packed:
    """The files inside of a finished game: how many bytes each takes there, and a way to read the beginning of one."""

    def __init__(self) -> None:
        self.sizes: dict[str, int] = {}
        self.read: Callable[[str, int], bytes] = lambda name, count: b""


def _pack(data: io.BufferedIOBase, start: int) -> _Packed:
    """A .pck file, which can also stand at the end of a program. Format 3 and 4, of Godot 4.5 and later."""
    data.seek(start)
    magic, version, _, _, _, _, files, folder = struct.unpack("<4s5IQQ", data.read(40))
    found, places = _Packed(), {}
    if magic != b"GDPC" or version not in (3, 4):
        return found
    data.seek(start + folder)
    for _ in range(struct.unpack("<I", data.read(4))[0]):
        name = data.read(struct.unpack("<I", data.read(4))[0]).rstrip(b"\0").decode("utf-8", "replace").removeprefix("res://")
        place, size = struct.unpack("<QQ", data.read(16))
        data.seek(20, io.SEEK_CUR)  # A checksum and a few bits.
        found.sizes[name], places[name] = size, start + files + place

    def read(name: str, count: int) -> bytes:
        data.seek(places[name])
        return data.read(min(count, found.sizes[name]))

    found.read = read
    return found


def _packed(file: Path) -> _Packed:
    """What is in the finished game."""
    if file.suffix == ".html":
        return _pack(io.BytesIO(file.with_suffix(".pck").read_bytes()), 0)
    if file.suffix == ".zip":
        with zipfile.ZipFile(file) as archive:
            name = next(n for n in archive.namelist() if n.endswith(".pck"))
            return _pack(io.BytesIO(archive.read(name)), 0)
    if file.suffix == ".apk":
        found = _Packed()
        archive = zipfile.ZipFile(io.BytesIO(file.read_bytes()))
        found.sizes = {i.filename.removeprefix("assets/"): i.compress_size for i in archive.infolist() if i.filename.startswith("assets/") and i.filename != "assets/assets.sparsepck"}
        found.read = lambda name, count: archive.open(f"assets/{name}").read(count)
        return found
    data = file.read_bytes()
    size, magic = struct.unpack("<Q4s", data[-12:])
    return _pack(io.BytesIO(data), len(data) - 12 - size) if magic == b"GDPC" else _Packed()


def tell(result: Result, folder: Path, file: Path, whole: int) -> None:
    """whole: the bytes of all files of the finished game together."""
    packed = _packed(file)
    if not packed.sizes:
        return
    made_from: dict[str, str] = {}  # What the import made, and the file it was made from.
    for name in packed.sizes:
        if name.endswith((".import", ".remap")):
            for made in _PATH.findall(packed.read(name, 1 << 16).decode("utf-8", "replace")):
                made_from[made] = name.rpartition(".")[0]
    files, kinds, dimensions = Counter[str](), Counter[str](), {}
    for name, size in packed.sizes.items():
        source = name.rpartition(".")[0] if name.endswith((".import", ".remap")) else made_from.get(name, name)
        files[source] += size
        kinds[_KIND.get(PurePosixPath(source).suffix[1:].lower(), "other")] += size
        if name.endswith(".ctex") and (head := packed.read(name, 16))[:4] == b"GST2":
            dimensions[source] = struct.unpack("<II", head[8:16])
    game = sum(packed.sizes.values())
    largest = []
    together = Counter[str]()
    for name, size in files.items():  # An add-on counts as one thing.
        together["/".join(name.split("/")[:2]) + "/" if re.match("addons/[^/]+/", name) else name] += size
    for name, size in together.most_common(MOST):
        one: dict[str, Any] = {"file": f"res://{name}", "megabytes": _mb(size)}
        if name in made_from.values() and not name.endswith((".tscn", ".tres", ".gd")) and (folder / name).is_file():
            one["before_import"] = _mb((folder / name).stat().st_size)
        if name in dimensions:
            one["size"] = "{}x{}".format(*dimensions[name])
        largest.append(one)
    result.data["sizes"] = {"engine": _mb(max(0, whole - game)), "game": _mb(game), "kinds": {k: _mb(n) for k, n in kinds.most_common()}, "largest": largest}
    _smaller(result, folder, files, dimensions)


def _mb(count: int) -> float:
    return round(count / _ONE_MB, 1 if count > 10 * _ONE_MB else 3)


def _smaller(result: Result, folder: Path, files: Counter[str], dimensions: dict[str, tuple[int, int]]) -> None:
    for name, size in files.items():
        if size > _ONE_MB and name.endswith(".wav"):
            settings = folder / f"{name}.import"
            raw = settings.is_file() and re.search(r"^compress/mode=0", settings.read_text(encoding="utf-8", errors="replace"), re.M)
            hint = "Import it with compress/mode=2, which makes it a fifth, or make it an .ogg file, about a tenth." if raw else "As an .ogg file it takes about half of that. Keep .wav for short sounds."
            result.problem("sound_takes_much_room", f"res://{name} takes {_mb(size)} MB in the finished game.", file=f"res://{name}", severity="warning", hint=hint)
    pictures = {name: dimensions[name] for name, size in files.items() if size > _ONE_MB / 4 and name in dimensions}
    for name, (scale, place, line) in _drawn(folder, pictures).items():
        wide, high = pictures[name]
        new = scale * 2  # Twice as large as it is drawn, for screens with more pixels than the game was made for.
        if new <= 0.5:
            result.problem(
                "picture_larger_than_drawn", f"res://{name} is {wide}x{high} and takes {_mb(files[name])} MB, but nothing draws it larger than {round(wide * scale)}x{round(high * scale)}.", file=place, line=line, severity="warning",
                hint=f"Make the picture {round(wide * new)}x{round(high * new)}, and its scale {1 / new:.3g} times as large. That is still sharp on a screen with twice as many pixels.",
            )


def _drawn(folder: Path, pictures: dict[str, tuple[int, int]]) -> dict[str, tuple[float, str, int]]:
    """How large each picture is drawn at most, as a part of its own size, and where. Only for those of which every use is a
    Sprite2D in a scene, with a scale that nothing seems to change."""
    left = set(pictures)
    uses: dict[str, tuple[float, str, int]] = {}
    texts: dict[str, str] = {}  # Of the scripts.
    scenes: dict[str, list[Section]] = {}
    for path in _walk(folder) if left else ():
        place = path.relative_to(folder).as_posix()
        if path.suffix == ".tscn":
            scenes[place] = parse(path.read_text(encoding="utf-8-sig", errors="replace"))
        elif path.suffix in (".gd", ".tres", ".gdshader", ".cs", ".json", ".cfg", ".godot"):
            text = texts[place] = path.read_text(encoding="utf-8-sig", errors="replace")
            left -= {name for name in left if name.rpartition("/")[2] in text}  # Whoever loads it there can draw it in any size.
    if not left or any(re.search(r"\bzoom\b", text) for place, text in texts.items() if not place.startswith("addons/")):
        return {}
    closer = 1.0  # The camera can show everything larger.
    changed = set()  # Scenes that stand in another one with a scale of their own.
    for place, sections in scenes.items():
        links = {s.get("id"): s.get("path").removeprefix("res://") for s in sections if s.kind == "ext_resource"}
        moves = any(re.search(r"\bscale\b", texts.get(file, "")) for file in links.values()) or any(":scale" in value for s in sections for _, value, _ in s.properties)
        scales: dict[str, float] = {}
        for section in sections:
            used = {links.get(plain_text(i), "") for _, value, _ in section.properties for i in re.findall(r"ExtResource\(\s*(\"[^\"]*\"|\d+)\s*\)", value)} & left
            if section.kind != "node":
                left -= used
                continue
            parent, name = section.get("parent"), section.get("name")
            scale = scales.get(parent, 1.0) * _largest(section.value("scale"))
            scales["." if not parent else name if parent == "." else f"{parent}/{name}"] = scale
            closer = max(closer, _largest(section.value("zoom")))
            if scale != 1.0 and (instance := REFERENCE.search(section.attributes.get("instance", ""))):
                changed.add(links.get(instance[2], ""))
            if moves or section.get("type") != "Sprite2D":
                left -= used
            for picture in used:
                uses[picture] = max(uses.get(picture, (0.0, "", 0)), (scale, f"res://{place}", section.line))
    return {name: (scale * closer, place, line) for name, (scale, place, line) in uses.items() if name in left and place.removeprefix("res://") not in changed}


def _largest(vector: str | None) -> float:
    return max((abs(float(n)) for n in re.findall(r"-?\d+(?:\.\d*)?(?:e-?\d+)?", (vector or "").partition("(")[2])), default=1.0)
