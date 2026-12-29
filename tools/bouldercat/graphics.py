"""Turns on what graphics cards can do (DLSS, FSR, XeSS, extra frames, ray tracing) and tells what really runs, and why not."""
from __future__ import annotations

import os
from pathlib import Path
from typing import Any

from .engine import kind_of
from .project import FPS, Game, ensure_imported
from .result import Result, Stop
from .scenes import parse

_AUTO = ""  # The line goes away, so the engine chooses.
SETTINGS: dict[str, tuple[str, dict[str, str]]] = {
    "upscaler": ("upscaling/mode", {"auto": _AUTO, "off": "0", "every_pixel": "1", "quality": "2", "balanced": "3", "performance": "4"}),
    "extra_frames": ("upscaling/extra_frames", {"auto": _AUTO, "off": "0", **{str(n): str(n) for n in range(6)}}),
    "low_latency": ("upscaling/low_latency", {"auto": _AUTO, "off": "0", "on": "1", "boost": "2"}),
    "rays": ("ray_tracing/enabled", {"off": _AUTO, "on": "true"}),
    "ray_reconstruction": ("upscaling/ray_reconstruction", {"off": _AUTO, "on": "true"}),
}
_NEEDS = {
    "upscaler": "The files of the maker have to be next to the engine: docs/engine/nvidia.md and docs/engine/upscalers.md.",
    "extra_frames": "Needs a card and files that can do it, and a window in front: docs/engine/nvidia.md and docs/engine/upscalers.md.",
    "low_latency": "NVIDIA cards need the files of docs/engine/nvidia.md, AMD cards a driver with Anti-Lag 2.",
    "rays": "Needs Forward+, Vulkan and a card with ray tracing: docs/engine/rays.md.",
    "ray_reconstruction": "Needs rays=on, DLSS, and two more files of NVIDIA: docs/engine/nvidia.md.",
}


def read_choices(text: str) -> dict[str, str]:
    """rays=on,upscaler=quality"""
    choices = {}
    for part in filter(None, (p.strip() for p in text.split(","))):
        name, _, value = part.partition("=")
        if name not in SETTINGS:
            raise Stop("usage", f"--set: there is no '{name}'.", f"There are: {', '.join(SETTINGS)}. For example --set rays=on,upscaler=quality", 2)
        if value not in SETTINGS[name][1]:
            raise Stop("usage", f"--set: {name} can't be '{value}'.", f"{name} is one of: {', '.join(SETTINGS[name][1])}.", 2)
        choices[name] = value
    return choices


def write_choices(project: Path, choices: dict[str, str]) -> None:
    path = project / "project.godot"
    raw = path.read_bytes().decode("utf-8-sig")
    text = raw.replace("\r\n", "\n")
    for name, choice in choices.items():
        key, values = SETTINGS[name]
        value = values[choice]
        section = next((s for s in parse(text) if s.kind == "rendering"), None)
        places = section.places_of_values if section else {}
        if key in places:
            begin, end = places[key]
            text = f"{text[:begin]}{key}={value}{text[end:]}" if value else text[:begin] + text[end:].removeprefix("\n")
        elif value and section:
            end = max([section.header_end, *(e for _, e in places.values())])
            text = f"{text[:end]}{'' if places else chr(10)}\n{key}={value}{text[end:]}"
        elif value:
            text = f"{text.rstrip()}\n\n[rendering]\n\n{key}={value}\n"
    half = path.with_name(f"project.godot.{os.getpid()}")
    half.write_bytes((text.replace("\n", "\r\n") if "\r\n" in raw else text).encode())
    os.replace(half, path)


def graphics(result: Result, engine: str, project: Path, *, set: str, seconds: float, scene: str, size: str, seed: int, timeout: float) -> None:
    choices = read_choices(set)
    if choices:
        write_choices(project, choices)
        result.data["set"] = choices
    if kind_of(Path(engine)) != "bouldercat":
        message = "These techniques only exist in Bouldercat Engine, not in the official Godot."
        if not choices:
            raise Stop("needs_bouldercat", message, "./bouldercat build")
        result.problem("needs_bouldercat", f"The choice is in project.godot, but was not tried. {message}", severity="warning", hint="./bouldercat build")
        return
    ensure_imported(engine, project, timeout)
    answer = Game(engine, project, {"mode": "graphics", "frames": max(30, int(seconds * FPS)), "scene": scene, "seed": seed}, result, window=True, size=size).finish(timeout + seconds)
    found = answer.pop("techniques", None)
    if found is None:
        return  # The problems tell why.
    for name in ("upscaler", "extra_frames", "low_latency"):
        if not found[name]["on"] and not found[name]["why"]:
            there = answer["folders"]
            found[name]["why"] = f"This card or driver can't do it with the files in {', '.join(there)}, or it was not chosen." if there else "None of the folders dlss, fsr and xess is next to the engine."
    result.data.update({**answer, "techniques": found})
    for name, choice in choices.items():
        if choice not in ("off", "0", "auto") and not found[name]["on"]:
            result.problem("not_running", f"{name}={choice} was chosen, but it doesn't run here: {found[name]['why']}", severity="warning", hint=_NEEDS[name])
    effects = answer["effects"]
    if found["rays"]["on"] and not any(effects[n] for n in ("ssao", "ssil", "ssr")):
        result.problem("nothing_for_rays", "Ray tracing is on, but the scene asks for nothing that it does.", severity="warning", hint="Turn on ssr_enabled, ssil_enabled or ssao_enabled in the Environment: docs/engine/rays.md.")
    if found["upscaler"]["on"]:
        found["upscaler"]["switch"] = found["upscaler"]["kind"]
    for one in found.values():
        if one["on"] and one.get("switch"):
            result.next.append(f'./bouldercat bench "{project}" --rounds 3 --compare {one["switch"]}')
