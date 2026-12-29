"""Lists and writes the input actions in project.godot. Their text is long, and the engine says nothing about a mistake in it."""

from __future__ import annotations

import os
import re
from pathlib import Path
from typing import Any

from .result import Result, Stop
from .scenes import near, parse

_SPECIAL = 1 << 22
KEYS = {
    **{chr(c): c for c in range(ord("A"), ord("Z") + 1)}, **{chr(c): c for c in range(ord("0"), ord("9") + 1)}, "Space": 32,
    **{name: _SPECIAL | n for n, name in enumerate(("Escape", "Tab", "Backtab", "Backspace", "Enter", "KpEnter", "Insert", "Delete", "Pause", "Print", "SysReq", "Clear", "Home", "End", "Left", "Up", "Right", "Down", "PageUp", "PageDown", "Shift", "Ctrl", "Meta", "Alt", "CapsLock", "NumLock", "ScrollLock"), 1)},
    **{f"F{n}": _SPECIAL | (0x1B + n) for n in range(1, 25)},
    "KpMultiply": _SPECIAL | 0x81, "KpDivide": _SPECIAL | 0x82, "KpSubtract": _SPECIAL | 0x83, "KpPeriod": _SPECIAL | 0x84, "KpAdd": _SPECIAL | 0x85, **{f"Kp{n}": _SPECIAL | (0x86 + n) for n in range(10)},
    "Apostrophe": 39, "Comma": 44, "Minus": 45, "Period": 46, "Slash": 47, "Semicolon": 59, "Equal": 61, "BracketLeft": 91, "Backslash": 92, "BracketRight": 93, "QuoteLeft": 96,
}
MOUSE = {"left": 1, "right": 2, "middle": 3, "wheel_up": 4, "wheel_down": 5, "wheel_left": 6, "wheel_right": 7, "back": 8, "forward": 9}
BUTTONS = {name: n for n, name in enumerate(("a", "b", "x", "y", "back", "guide", "start", "left_stick", "right_stick", "left_shoulder", "right_shoulder", "dpad_up", "dpad_down", "dpad_left", "dpad_right"))}
AXES = {
    "left_stick_left": (0, -1), "left_stick_right": (0, 1), "left_stick_up": (1, -1), "left_stick_down": (1, 1), "right_stick_left": (2, -1), "right_stick_right": (2, 1),
    "right_stick_up": (3, -1), "right_stick_down": (3, 1), "left_trigger": (4, 1), "right_trigger": (5, 1),
}
_OTHER_NAMES = {"esc": "Escape", "return": "Enter", "control": "Ctrl", "arrowleft": "Left", "arrowright": "Right", "arrowup": "Up", "arrowdown": "Down", "del": "Delete", "spacebar": "Space"}
_BEGIN = '"resource_local_to_scene":false,"resource_name":"","device":-1'
_HELD = '"window_id":0,"alt_pressed":false,"shift_pressed":false,"ctrl_pressed":false,"meta_pressed":false'


def _event(kind: str, name: str) -> str:
    if kind == "keys":
        return f'Object(InputEventKey,{_BEGIN},{_HELD},"pressed":false,"keycode":0,"physical_keycode":{KEYS[name]},"key_label":0,"unicode":0,"location":0,"echo":false,"script":null)'
    if kind == "mouse":
        return f'Object(InputEventMouseButton,{_BEGIN},{_HELD},"button_mask":0,"position":Vector2(0, 0),"global_position":Vector2(0, 0),"factor":1.0,"button_index":{MOUSE[name]},"canceled":false,"pressed":false,"double_click":false,"script":null)'
    if name in BUTTONS:
        return f'Object(InputEventJoypadButton,{_BEGIN},"button_index":{BUTTONS[name]},"pressure":0.0,"pressed":false,"script":null)'
    axis, way = AXES[name]
    return f'Object(InputEventJoypadMotion,{_BEGIN},"axis":{axis},"axis_value":{way}.0,"script":null)'


def _names(kind: str, given: list[str]) -> list[str]:
    known = {"keys": KEYS, "mouse": MOUSE, "gamepad": {**BUTTONS, **AXES}}[kind]
    plain = {re.sub(r"[\s_-]", "", k).lower(): k for k in known}
    found = []
    for name in given:
        short = re.sub(r"[\s_-]", "", name).lower()
        real = plain.get(short) or (_OTHER_NAMES.get(short) if kind == "keys" else None)
        if real is None:
            close = near(short, plain)
            raise Stop("input_unknown", f"There is no {'key' if kind == 'keys' else f'{kind} button'} \"{name}\".", f"Did you mean \"{plain[close]}\"?" if close else f"There are: {', '.join(known)}.", 2)
        found.append(real)
    return list(dict.fromkeys(found))


def _describe(value: str) -> dict[str, Any]:
    """What an action listens to, from its text."""
    shown: dict[str, Any] = {}

    def add(kind: str, name: str) -> None:
        shown.setdefault(kind, []).append(name)

    for kind, inside in re.findall(r"Object\((InputEvent\w+),((?:[^()]|\([^()]*\))*)\)", value):
        numbers = {k: float(v) for k, v in re.findall(r'"(\w+)":(-?[\d.]+)', inside)}
        if kind == "InputEventKey":
            code = int(numbers.get("physical_keycode") or numbers.get("keycode") or 0)
            held = "".join(f"{m}+" for m in ("ctrl", "shift", "alt", "meta") if f'"{m}_pressed":true' in inside)
            add("keys", held + next((k for k, v in KEYS.items() if v == code), str(code)))
        elif kind == "InputEventMouseButton":
            add("mouse", next((k for k, v in MOUSE.items() if v == numbers.get("button_index")), "?"))
        elif kind == "InputEventJoypadButton":
            add("gamepad", next((k for k, v in BUTTONS.items() if v == numbers.get("button_index")), "?"))
        elif kind == "InputEventJoypadMotion":
            way = 1 if numbers.get("axis_value", 0) > 0 else -1
            add("gamepad", next((k for k, v in AXES.items() if v == (numbers.get("axis"), way)), "?"))
        else:
            add("other", kind)
    return shown


def actions(result: Result, project: Path, name: str, *, given: dict[str, list[str]], deadzone: float, remove: bool) -> None:
    path = project / "project.godot"
    raw = path.read_bytes().decode("utf-8-sig")
    text = raw.replace("\r\n", "\n")
    section = next((s for s in parse(text) if s.kind == "input"), None)
    there = {n: v for n, v, _ in section.properties} if section else {}
    events = [_event(kind, one) for kind, names in given.items() for one in _names(kind, names)]
    if (events or remove) and not name:
        raise Stop("usage", "Which action?", "./bouldercat input <project> jump --keys Space", 2)
    if events and remove:
        raise Stop("usage", "--remove doesn't go with keys or buttons.", exit_code=2)
    if name and not re.fullmatch(r"[\w./-]+", name):
        raise Stop("usage", f"\"{name}\" can't be the name of an action here.", "Use letters, numbers and _.", 2)
    if name and not events and name not in there:
        close = near(name, there)
        raise Stop("action_unknown", f"There is no input action \"{name}\" in project.godot.", f"Did you mean \"{close}\"?" if close else f"There are: {', '.join(there) or 'none'}. To make it: ./bouldercat input <project> {name} --keys Space", 1)
    if events:
        value = f'{{\n"deadzone": {deadzone},\n"events": [' + ", ".join(events) + "\n]\n}"
        if name in there:
            begin, end = section.places_of_values[name]
            text = f"{text[:begin]}{name}={value}{text[end:]}"
        elif section:
            end = max([section.header_end, *(e for _, e in section.places_of_values.values())])
            text = f"{text[:end]}{'' if there else chr(10)}\n{name}={value}{text[end:]}"
        else:
            text = f"{text.rstrip()}\n\n[input]\n\n{name}={value}\n"
        there[name] = value
    elif remove:
        begin, end = section.places_of_values[name]
        text = text[:begin] + text[end:].removeprefix("\n")
        del there[name]
    if events or remove:
        half = path.with_name(f"project.godot.{os.getpid()}")
        half.write_bytes((text.replace("\n", "\r\n") if "\r\n" in raw else text).encode())
        os.replace(half, path)
        result.next.append(f'./bouldercat check "{project}"')
    result.data["actions"] = {n: _describe(v) for n, v in there.items() if not name or n == name}
    if not name:
        result.next.append("ui_left, ui_right, ui_up and ui_down are always there, for the arrow keys and a gamepad. ui_accept (Enter, Space) and ui_cancel (Escape) too, but without a gamepad: see docs/writing-games.md, 'An input action'.")
