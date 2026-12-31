"""The things that './bouldercat model --make' knows. Each is a function that writes a recipe, a little different for every seed."""

from __future__ import annotations

import math
from random import Random
from typing import Any, Callable

Part = dict[str, Any]
WOOD, DARK_WOOD, PALE_WOOD, BARK, STONE, IRON = ["#6b4a2e", "#8a6340"], ["#3f2b1c", "#5a3f29"], ["#a5804f", "#c39d6a"], ["#4a3626", "#6a4f38"], ["#6d6a64", "#94908a"], ["#2f3236", "#4a4e54"]
METAL = {"iron": {"rough": 0.45, "metal": 0.8}}


def _r(value: Any) -> Any:
    """Short numbers, because an agent reads them."""
    return [_r(v) for v in value] if isinstance(value, (list, tuple)) else round(value, 3) if isinstance(value, float) else value


def _part(shape: str, at: Any, color: Any, more: dict[str, Any], **own: Any) -> Part:
    return {key: _r(value) for key, value in {"shape": shape, **own, "at": at, "color": color, **more}.items() if value is not None}


def _box(size: Any, at: Any, color: Any, **more: Any) -> Part:
    return _part("box", at, color, more, size=size)


def _cylinder(radius: Any, height: float, at: Any, color: Any, **more: Any) -> Part:
    return _part("cylinder", at, color, more, radius=radius, height=height)


def _ball(radius: Any, at: Any, color: Any, **more: Any) -> Part:
    return _part("ball", at, color, more, radius=radius)


def _tube(line: Any, radius: Any, color: Any, **more: Any) -> Part:
    return _part("tube", None, color, more, line=line, radius=radius)


def _turned(line: Any, at: Any, color: Any, **more: Any) -> Part:
    return _part("turned", at, color, more, line=line)


def _plate(line: Any, depth: float, at: Any, color: Any, **more: Any) -> Part:
    return _part("plate", at, color, more, line=line, depth=depth)


def _leaves(radius: Any, at: Any, color: Any, **more: Any) -> Part:
    return _part("leaves", at, color, more, radius=radius)


def _fronds(count: int, length: Any, width: float, at: Any, color: Any, **more: Any) -> Part:
    return _part("fronds", at, color, more, count=count, length=length, width=width)


def _ramp(color: str, usual: list[str], darker: float = 0.45, lighter: float = 1.15) -> list[str]:
    """From dark to light around one color, for whoever asks for another color than the usual ones."""
    if not color:
        return usual
    rgb = [int(color[i:i + 2], 16) for i in (1, 3, 5)]
    return ["#" + "".join(f"{min(round(v * times), 255):02x}" for v in rgb) for times in (darker, lighter)]


# --------------------------------------------------------------------------------------------------------------------------
# What grows


def _tree(r: Random, color: str) -> dict[str, Any]:
    high = r.uniform(4.6, 6.2)
    green = _ramp(color, ["#35602a", "#659a39", "#a3c45a"])
    lean = [r.uniform(-0.25, 0.25), r.uniform(-0.25, 0.25)]
    top = [lean[0] * 2, high * 0.72, lean[1] * 2]
    parts = [_tube([[0, -0.2, 0], [0, 0.25, 0], [lean[0], high * 0.4, lean[1]], top], [0.34, 0.21, 0.17, 0.07], BARK, steps=3, sides=9)]
    begin = r.uniform(0, math.tau)
    crowns = [([top[0], high * 0.8, top[2]], r.uniform(1.05, 1.3))]
    for i in range(5):
        angle = begin + math.tau * i / 5 + r.uniform(-0.3, 0.3)
        far, y = r.uniform(1.0, 1.45), high * r.uniform(0.52, 0.7)
        end = [lean[0] + math.cos(angle) * far, y, lean[1] + math.sin(angle) * far]
        low = high * r.uniform(0.33, 0.42)
        parts.append(_tube([[lean[0] * 0.9, low, lean[1] * 0.9], [lean[0] + math.cos(angle) * far * 0.45, (low + y) / 2 - 0.05, lean[1] + math.sin(angle) * far * 0.45], end], [0.1, 0.07, 0.03], BARK, steps=2, sides=6, solid=False))
        crowns.append((end, r.uniform(0.85, 1.15)))
    parts += [_leaves([wide, wide * 0.82, wide], [at[0], at[1] + 0.2, at[2]], green, count=300, leaf=[0.36, 0.2], vary=0.1) for at, wide in crowns]
    return {"parts": parts}


def _birch(r: Random, color: str) -> dict[str, Any]:
    high = r.uniform(5.5, 7.0)
    green = _ramp(color, ["#3d5c20", "#7c9c38", "#b9c65a"])
    lean = r.uniform(-0.3, 0.3)
    parts = [_tube([[0, -0.2, 0], [0, 0.3, 0], [lean * 0.5, high * 0.5, 0], [lean, high * 0.93, 0]], [0.17, 0.12, 0.09, 0.02], ["#c9c5b8", "#e6e2d6"], steps=3, sides=8)]
    for i in range(9):  # The dark marks on the white bark.
        y = r.uniform(0.4, high * 0.6)
        angle = r.uniform(0, 360)
        wide = 0.125 - 0.045 * y / (high * 0.5)
        x = lean * 0.5 * min(y / (high * 0.5), 1.0)
        parts.append({"at": _r([x, y, 0]), "turn": _r([0, angle, 0]), "parts": [_box([r.uniform(0.06, 0.12), r.uniform(0.025, 0.05), 0.03], [0, 0, wide - 0.012], "#35322d", solid=False)]})
    for i in range(7):
        share = i / 6
        angle = i * 2.4 + r.uniform(-0.3, 0.3)
        far = (1 - share) * 0.6 + 0.05
        wide = 1.0 - share * 0.42
        parts.append(_leaves([wide, wide * 1.05, wide], [lean * (0.5 + share * 0.5) + math.cos(angle) * far, high * (0.48 + share * 0.47), math.sin(angle) * far], green, count=210, leaf=[0.28, 0.19], vary=0.08, sway=0.06))
    return {"parts": parts}


def _pine(r: Random, color: str) -> dict[str, Any]:
    high = r.uniform(6.0, 8.5)
    green = _ramp(color, ["#26492c", "#467646", "#82ab6b"])
    wide = high * r.uniform(0.2, 0.24)
    return {"parts": [
        _tube([[0, -0.2, 0], [0, 0.3, 0], [0, high * 0.96, 0]], [0.3, 0.2, 0.02], BARK, sides=8),
        _fronds(13, [wide, 0.3], wide * 0.42, [0, high * 0.58, 0], green, rows=max(round(high * 1.9), 8), height=high * 0.78, up=[-2, 38], droop=34, bends=6, jagged=0.45, fold=0.5, begins=0.5, uneven=0.16, sway=0.03),
        _fronds(5, 0.45, 0.16, [0, high * 0.93, 0], green[1:], up=72, droop=8, fold=0.4),
        _cylinder([wide * 0.62, 0.05], high * 0.76, [0, high * 0.57, 0], ["#101f13", "#22402a"], sides=9, solid=False)]}


def _palm(r: Random, color: str) -> dict[str, Any]:
    high = r.uniform(4.8, 6.5)
    bend = r.uniform(0.6, 1.5)
    green = _ramp(color, ["#3a5a1e", "#6f9a34", "#a9c257"])
    top = [bend, high, 0.0]
    line = [[0, -0.2, 0], [bend * 0.12, high * 0.3, 0], [bend * 0.45, high * 0.68, 0], top]
    return {"parts": [
        _tube(line, [0.26, 0.17, 0.14, 0.13], ["#6e5a42", "#94805f"], steps=4, sides=9),
        _fronds(9, 2.5, 0.62, [top[0], top[1] + 0.02, 0], green, up=38, droop=105, bends=14, jagged=0.5, fold=0.75, begins=0.25, uneven=0.12, sway=0.05),
        _fronds(6, 2.0, 0.5, [top[0], top[1] + 0.08, 0], green, up=66, droop=95, bends=14, jagged=0.5, fold=0.75, begins=0.25, uneven=0.12, sway=0.05),
        *[_ball(0.12, [top[0] + math.cos(a) * 0.17, top[1] - 0.12, math.sin(a) * 0.17], "#5b3d23", detail=2, solid=False) for a in (0.4, 2.3, 4.4)]]}


def _bush(r: Random, color: str) -> dict[str, Any]:
    green = _ramp(color, ["#31592a", "#5f8f3a", "#98b956"])
    parts = []
    for i in range(4):
        angle = i * math.tau / 3 + r.uniform(-0.4, 0.4)
        wide, far = (0.55, 0.0) if i == 3 else (r.uniform(0.36, 0.48), r.uniform(0.3, 0.42))
        parts.append(_leaves([wide, wide * 0.85, wide], [math.cos(angle) * far, wide * 0.7, math.sin(angle) * far], green, count=130, leaf=[0.2, 0.12], vary=0.1, sway=0.02))
    return {"parts": parts}


def _grass(r: Random, color: str) -> dict[str, Any]:
    green = _ramp(color, ["#47702b", "#7fae45", "#bcd277"])
    return {"parts": [_fronds(34, 0.42, 0.028, [0, 0, 0], green, spread=0.2, up=82, droop=48, fold=0.2, begins=0.9, uneven=0.3, sway=0.35),
                      _fronds(16, 0.26, 0.032, [0, 0, 0], green[:2], spread=0.24, up=68, droop=50, fold=0.2, begins=0.9, uneven=0.3, sway=0.3)]}


def _fern(r: Random, color: str) -> dict[str, Any]:
    green = _ramp(color, ["#335a26", "#659845", "#a3c463"])
    return {"parts": [_fronds(9, 0.85, 0.24, [0, 0.02, 0], green, up=62, droop=88, bends=12, jagged=0.6, fold=0.45, uneven=0.18, sway=0.08),
                      _fronds(6, 0.6, 0.18, [0, 0.02, 0], green, up=80, droop=60, bends=10, jagged=0.6, fold=0.45, uneven=0.2, sway=0.08)]}


def _flower(r: Random, color: str) -> dict[str, Any]:
    parts: list[Part] = [_fronds(9, 0.2, 0.035, [0, 0, 0], ["#2f4f1f", "#6a9238"], up=62, droop=60, uneven=0.25, sway=0.1)]
    petals = _ramp(color, r.choice([["#c22f2a", "#ef6a4a"], ["#d9a21b", "#ffe05c"], ["#7a4fc0", "#b993ec"], ["#d8d4e6", "#ffffff"], ["#c94f8a", "#f5a3c6"]]), 0.75, 1.2)
    for i in range(3):
        angle, far, high = i * 2.1 + r.uniform(-0.4, 0.4), 0.0 if i == 0 else r.uniform(0.06, 0.11), r.uniform(0.28, 0.44)
        x, z = math.cos(angle) * far, math.sin(angle) * far
        parts += [_tube([[x * 0.3, 0, z * 0.3], [x * 0.8, high * 0.6, z * 0.8], [x, high, z]], 0.006, "#4c7a2c", sides=4, steps=2, solid=False),
                  _fronds(8, 0.075, 0.05, [x, high, z], petals, up=22, droop=18, fold=0.1, begins=0.5, uneven=0.05, sway=0.0),
                  _ball([0.022, 0.014, 0.022], [x, high + 0.006, z], "#7a4a12" if i % 2 else "#e0a82e", detail=1, solid=False)]
    return {"parts": parts}


def _mushroom(r: Random, color: str) -> dict[str, Any]:
    cap = _ramp(color, ["#8e2319", "#c8452c"], 0.75, 1.1)
    parts: list[Part] = []
    for i, big in enumerate((1.0, r.uniform(0.5, 0.65), r.uniform(0.3, 0.45))):
        angle = r.uniform(0, math.tau)
        x, z = (0.0, 0.0) if i == 0 else (math.cos(angle) * 0.16 * (1.3 - i * 0.15), math.sin(angle) * 0.16 * (1.3 - i * 0.15))
        dots = [_ball([0.014 * big, 0.006 * big, 0.014 * big], [math.cos(a) * 0.115 * f * big, (0.2 + 0.075 * math.sqrt(max(1 - f * f, 0))) * big, math.sin(a) * 0.115 * f * big], "#efe6d2", detail=1, solid=False) for a, f in ((0.3, 0.3), (1.9, 0.62), (3.2, 0.5), (4.3, 0.72), (5.5, 0.6))]
        parts.append({"at": _r([x, 0.0, z]), "turn": _r([r.uniform(-8, 8), 0, r.uniform(-8, 8)]), "parts": [
            _turned([[0.045 * big, -0.03], [0.032 * big, 0.06 * big], [0.028 * big, 0.2 * big]], [0, 0, 0], ["#cfc3a8", "#efe7d4"], sides=10, solid=i == 0),
            _turned([[0.0, 0.185 * big], [0.1 * big, 0.18 * big], [0.115 * big, 0.2 * big], [0.095 * big, 0.243 * big], [0.05 * big, 0.268 * big], [0.0, 0.275 * big]], [0, 0, 0], cap, sides=16, solid=i == 0), *dots]})
    return {"parts": parts}


def _cactus(r: Random, color: str) -> dict[str, Any]:
    green = _ramp(color, ["#2f5a34", "#5f8f4f"], 0.7)
    high = r.uniform(1.9, 2.6)
    arm = r.uniform(0.75, 1.1)
    return {"parts": [
        _tube([[0, -0.1, 0], [0, high * 0.5, 0], [0, high - 0.12, 0], [0, high, 0]], [0.2, 0.22, 0.19, 0.08], green, sides=12),
        _tube([[0, arm, 0], [0.42, arm + 0.05, 0], [0.5, arm + 0.3, 0], [0.5, arm + 0.75, 0], [0.5, arm + 0.85, 0]], [0.11, 0.12, 0.13, 0.12, 0.04], green, sides=10, steps=3),
        _tube([[0, arm + 0.3, 0], [-0.36, arm + 0.33, 0.05], [-0.44, arm + 0.52, 0.05], [-0.44, arm + 0.9, 0.05], [-0.44, arm + 0.98, 0.05]], [0.09, 0.1, 0.11, 0.1, 0.03], green, sides=10, steps=3),
        _fronds(6, 0.09, 0.05, [0, high - 0.02, 0], ["#c43d6b", "#f08aa8"], up=55, droop=20, fold=0.1)]}


def _rock(r: Random, color: str) -> dict[str, Any]:
    gray = _ramp(color, ["#5b5751", "#8f8a82", "#a6a198"], 0.6)
    size = [r.uniform(0.62, 0.85), r.uniform(0.42, 0.62), r.uniform(0.5, 0.7)]
    return {"parts": [_ball(size, [0, size[1] * 0.55, 0], gray, cuts=13, bumpy=0.12, bumps=2.0, detail=3)]}


def _rocks(r: Random, color: str) -> dict[str, Any]:
    gray = _ramp(color, ["#5b5751", "#8f8a82", "#a6a198"], 0.6)
    parts = []
    for i, big in enumerate((0.75, 0.48, 0.36, 0.22, 0.16, 0.12)):
        angle = i * 2.4 + r.uniform(-0.4, 0.4)
        far = 0.0 if i == 0 else 0.55 + r.uniform(0.1, 0.35)
        parts.append(_ball([big * r.uniform(0.85, 1.1), big * r.uniform(0.6, 0.85), big * r.uniform(0.8, 1.0)], [math.cos(angle) * far, big * 0.4, math.sin(angle) * far], gray, cuts=11, bumpy=0.12, bumps=2.0, detail=3 if big > 0.3 else 2, vary=0.12))
    return {"parts": parts}


def _cliff(r: Random, color: str) -> dict[str, Any]:
    gray = _ramp(color, ["#57524b", "#85807a", "#a09a90"], 0.6)
    parts = []
    for i in range(5):
        high = r.uniform(2.2, 4.2) * (1.0 if i < 3 else 0.55)
        x, z = (i - 1) * 1.7 if i < 3 else (i - 3.5) * 2.6, 0.0 if i < 3 else 1.1
        parts.append(_ball([r.uniform(1.15, 1.5), high / 1.6, r.uniform(1.0, 1.3)], [x, high * 0.36, z + r.uniform(-0.2, 0.2)], gray, cuts=16, bumpy=0.14, bumps=2.2, detail=3, vary=0.08, turn=[0, r.uniform(0, 360), 0]))
    return {"parts": parts}


def _stump(r: Random, color: str) -> dict[str, Any]:
    parts = [_turned([[0.36, -0.1], [0.3, 0.08], [0.26, 0.3], [0.265, 0.42], [0.245, 0.44]], [0, 0, 0], _ramp(color, BARK), sides=14),
             _cylinder(0.235, 0.02, [0, 0.44, 0], "#c09a66", sides=14, solid=False), _cylinder(0.15, 0.012, [0, 0.449, 0], "#a8814f", sides=14, solid=False), _cylinder(0.07, 0.012, [0, 0.453, 0], "#c7a26e", sides=12, solid=False)]
    for i in range(5):
        angle = i * math.tau / 5 + r.uniform(-0.3, 0.3)
        x, z = math.cos(angle), math.sin(angle)
        parts.append(_tube([[x * 0.2, 0.2, z * 0.2], [x * 0.38, 0.05, z * 0.38], [x * r.uniform(0.55, 0.7), -0.06, z * r.uniform(0.55, 0.7)]], [0.09, 0.07, 0.02], _ramp(color, BARK), sides=6, steps=2, solid=False))
    return {"parts": parts}


def _log(r: Random, color: str) -> dict[str, Any]:
    long, bark = r.uniform(1.7, 2.3), _ramp(color, BARK)
    return {"parts": [
        _cylinder([0.23, 0.2], long, [0, 0.21, 0], bark, turn=[0, 0, 90], sides=14),
        _cylinder(0.19, 0.012, [long / 2 + 0.004, 0.21, 0], "#c09a66", turn=[0, 0, 90], sides=14, solid=False),
        _cylinder(0.21, 0.012, [-long / 2 - 0.004, 0.21, 0], "#b48d5b", turn=[0, 0, 90], sides=14, solid=False),
        _cylinder([0.08, 0.06], 0.24, [long * 0.18, 0.42, 0.08], bark, turn=[24, 0, 8], sides=8, solid=False),
        _ball([0.36, 0.07, 0.13], [-long * 0.2, 0.4, 0], ["#3d5a22", "#6d8d36"], bumpy=0.4, bumps=2.5, solid=False)]}


# --------------------------------------------------------------------------------------------------------------------------
# What people made


def _crate(r: Random, color: str) -> dict[str, Any]:
    wood, frame = _ramp(color, WOOD, 0.75), _ramp(color, DARK_WOOD, 0.5, 0.8)
    posts = _box([0.1, 1.0, 0.1], [0.45, 0.5, 0.45], frame, round=0.012, mirror="xz", solid=False)
    parts = [_box([1, 1, 1], [0, 0.5, 0], wood, shown=False), _box([0.88, 0.88, 0.88], [0, 0.5, 0], ["#2a1c11", "#33231a"], solid=False), posts]
    for side in range(4):
        parts.append({"at": [0, 0.5, 0], "turn": [0, side * 90, 0], "parts": [
            *[_box([0.86, 0.19, 0.03], [0, -0.3 + i * 0.2, 0.45], wood, vary=0.16, solid=False) for i in range(4)],
            _box([0.84, 0.1, 0.05], [0, 0.45, 0.47], frame, round=0.01, solid=False), _box([0.84, 0.1, 0.05], [0, -0.45, 0.47], frame, round=0.01, solid=False),
            _box([1.05, 0.09, 0.03], [0, 0, 0.475], frame, turn=[0, 0, 42], solid=False)]})
    parts += [_box([0.94, 0.03, 0.17], [0, 0.975, -0.38 + i * 0.19], wood, vary=0.16, solid=False) for i in range(5)]
    return {"parts": parts}


def _barrel(r: Random, color: str) -> dict[str, Any]:
    wood = _ramp(color, WOOD, 0.75)
    hoops = [_turned([[a, y - 0.03], [a + 0.015, y - 0.03], [b + 0.015, y + 0.03], [b, y + 0.03]], [0, 0.45, 0], IRON, ring=True, sides=20, material="iron", solid=False) for y, a, b in ((-0.36, 0.337, 0.347), (-0.14, 0.366, 0.37), (0.14, 0.37, 0.366), (0.36, 0.347, 0.337))]
    body = _turned([[0.31, -0.44], [0.345, -0.22], [0.355, 0], [0.345, 0.22], [0.31, 0.44], [0.3, 0.44], [0.3, 0.4], [0, 0.4]], [0, 0.45, 0], wood, sides=20)
    lines = _tube([[0, -0.44, 0.311], [0, -0.22, 0.3455], [0, 0, 0.3555], [0, 0.22, 0.3455], [0, 0.44, 0.311]], 0.004, "#2a1c11", sides=4, solid=False, repeat={"count": 14})
    return {"materials": METAL, "parts": [body, {"at": [0, 0.45, 0], "parts": [lines]}, *hoops]}


def _chest(r: Random, color: str) -> dict[str, Any]:
    wood, iron = _ramp(color, ["#5a3a22", "#7a5330"], 0.7), ["#8a6a2a", "#c79a3f"]
    half = [[0.26 * math.cos(math.pi * i / 10), 0.24 * math.sin(math.pi * i / 10)] for i in range(11)]
    band = [[0.275 * math.cos(math.pi * i / 10), 0.255 * math.sin(math.pi * i / 10)] for i in range(11)]
    parts = [_box([0.86, 0.36, 0.52], [0, 0.18, 0], wood, round=0.015), _plate(half, 0.86, [0, 0.38, 0], wood, turn=[0, 90, 0]),
             _box([0.88, 0.03, 0.54], [0, 0.365, 0], iron, material="gold", round=0.005, solid=False)]
    for x in (-0.36, 0.36):
        parts += [_box([0.07, 0.37, 0.55], [x, 0.185, 0], iron, material="gold", round=0.008, solid=False), _plate(band, 0.07, [x, 0.38, 0], iron, turn=[0, 90, 0], material="gold", solid=False)]
    parts += [_box([0.13, 0.16, 0.04], [0, 0.37, 0.275], iron, material="gold", round=0.012, solid=False), _box([0.03, 0.055, 0.02], [0, 0.35, 0.292], "#1c1510", solid=False)]
    return {"materials": {"gold": {"rough": 0.35, "metal": 0.8}}, "parts": parts}


def _pot(r: Random, color: str) -> dict[str, Any]:
    clay = _ramp(color, ["#8a4a2c", "#b86d44"], 0.7)
    wide, high = r.uniform(0.2, 0.27), r.uniform(0.42, 0.6)
    neck = wide * r.uniform(0.45, 0.65)
    outside = [[wide * 0.5, 0], [wide * 0.85, high * 0.2], [wide, high * 0.45], [wide * 0.85, high * 0.7], [neck, high * 0.85], [neck, high * 0.92], [neck * 1.3, high]]
    inside = [[neck * 1.15, high], [neck * 0.85, high * 0.9], [neck * 0.8, high * 0.8], [0, high * 0.75]]
    return {"parts": [_turned(outside + inside, [0, 0, 0], clay, sides=20),
                      _turned([[wide * 0.985, high * 0.4], [wide * 1.02, high * 0.42], [wide * 1.02, high * 0.48], [wide * 0.985, high * 0.5]], [0, 0, 0], "#e0c08a", ring=True, sides=20, solid=False)]}


def _fence(r: Random, color: str) -> dict[str, Any]:
    wood = _ramp(color, PALE_WOOD, 0.7)
    parts = [_box([2, 1.0, 0.12], [0, 0.5, 0], wood, shown=False), _box([0.11, 1.2, 0.11], [-0.95, 0.5, 0], wood, round=0.012, taper=0.92, solid=False)]
    parts += [_box([2, 0.09, 0.045], [0, y, 0.0], wood, vary=0.1, solid=False) for y in (0.32, 0.78)]
    for i in range(9):
        high = r.uniform(0.9, 0.98)
        parts.append(_plate([[-0.055, 0], [0.055, 0], [0.055, high - 0.07], [0, high], [-0.055, high - 0.07]], 0.028, [-0.74 + i * 0.205, 0.05, 0.038], wood, turn=[0, 0, r.uniform(-1.5, 1.5)], vary=0.12, solid=False))
    return {"parts": parts}


def _stone_wall(r: Random, color: str) -> dict[str, Any]:
    gray = _ramp(color, STONE, 0.7)
    parts = [_box([2, 0.9, 0.42], [0, 0.45, 0], gray, shown=False), _box([1.96, 0.8, 0.3], [0, 0.4, 0], "#3e3b37", solid=False)]
    for row in range(4):
        x = -1.0
        while x < 0.97:
            wide = min(r.uniform(0.26, 0.46), 1.0 - x)
            if 1.0 - x - wide < 0.18:
                wide = 1.0 - x
            parts.append(_box([wide - 0.02, 0.21, r.uniform(0.38, 0.44)], [x + wide / 2, 0.105 + row * 0.222, 0], gray, round=0.035, vary=0.16, turn=[0, r.uniform(-2, 2), r.uniform(-1.5, 1.5)], solid=False))
            x += wide
    return {"parts": parts}


def _table(r: Random, color: str) -> dict[str, Any]:
    wood = _ramp(color, WOOD, 0.75)
    return {"parts": [*[_box([1.5, 0.045, 0.2], [0, 0.74, -0.305 + i * 0.2033], wood, round=0.008, vary=0.1) for i in range(4)],
                      _box([0.08, 0.72, 0.08], [0.65, 0.36, 0.32], wood, round=0.01, mirror="xz"),
                      _box([1.3, 0.09, 0.03], [0, 0.67, 0.32], wood, round=0.006, mirror="z", solid=False), _box([0.03, 0.09, 0.62], [0.65, 0.67, 0], wood, round=0.006, mirror="x", solid=False)]}


def _chair(r: Random, color: str) -> dict[str, Any]:
    wood = _ramp(color, WOOD, 0.75)
    return {"parts": [_box([0.44, 0.04, 0.44], [0, 0.45, 0], wood, round=0.012), _box([0.05, 0.44, 0.05], [0.18, 0.22, 0.18], wood, round=0.008, mirror="x"),
                      _box([0.05, 0.98, 0.05], [0.18, 0.49, -0.19], wood, round=0.008, mirror="x"),
                      *[_box([0.33, 0.07, 0.025], [0, y, -0.19], wood, round=0.008) for y in (0.64, 0.77, 0.91)],
                      _box([0.33, 0.03, 0.025], [0, 0.2, 0.18], wood, solid=False), _box([0.025, 0.03, 0.33], [0.18, 0.24, 0], wood, mirror="x", solid=False)]}


def _bench(r: Random, color: str) -> dict[str, Any]:
    wood = _ramp(color, PALE_WOOD, 0.7)
    side = [[-0.24, 0], [-0.17, 0], [-0.13, 0.36], [0.17, 0.36], [0.2, 0], [0.27, 0], [0.24, 0.42], [-0.17, 0.42], [-0.29, 0.86], [-0.34, 0.86], [-0.2, 0.38]]
    return {"materials": METAL, "parts": [
        *[_plate(side, 0.05, [x, 0, 0], IRON, turn=[0, -90, 0], material="iron", solid=False) for x in (-0.65, 0.65)],
        *[_box([1.6, 0.035, 0.09], [0, 0.44, -0.12 + i * 0.105], wood, round=0.01, vary=0.08) for i in range(4)],
        *[_box([1.6, 0.09, 0.03], [0, 0.56 + i * 0.12, -0.185 - i * 0.033], wood, round=0.01, turn=[-15, 0, 0], vary=0.08) for i in range(3)]]}


def _lamp(r: Random, color: str) -> dict[str, Any]:
    iron = _ramp(color, ["#1f2326", "#383d42"], 0.7)
    return {"materials": {**METAL, "light": {"glow": "#ffd9a0"}}, "parts": [
        _turned([[0.17, 0], [0.17, 0.08], [0.12, 0.14], [0.1, 0.4], [0.06, 0.5], [0.045, 0.6], [0.035, 2.9], [0.06, 2.93], [0.06, 2.98], [0.03, 3.0]], [0, 0, 0], iron, sides=12, material="iron"),
        _cylinder([0.09, 0.15], 0.36, [0, 3.2, 0], "#ffdfae", sides=6, material="light", flat=True, solid=False),
        _cylinder([0.105, 0.165], 0.37, [0, 3.2, 0], iron, sides=6, material="iron", solid=False, shown=False),
        *[_tube([[math.cos(a) * 0.095, 3.01, math.sin(a) * 0.095], [math.cos(a) * 0.158, 3.4, math.sin(a) * 0.158]], 0.011, iron, sides=4, material="iron", solid=False) for a in [i * math.tau / 6 + math.pi / 2 for i in range(6)]],
        _turned([[0.2, 3.38], [0.2, 3.41], [0.07, 3.54], [0.03, 3.56], [0.03, 3.62], [0, 3.65]], [0, 0, 0], iron, sides=12, material="iron", solid=False)]}


def _torch(r: Random, color: str) -> dict[str, Any]:
    return {"materials": {**METAL, "fire": {"glow": color or "#ff9a2e"}}, "parts": [
        _box([0.1, 0.2, 0.03], [0, 0.1, -0.1], IRON, material="iron", round=0.01), _tube([[0, 0.05, -0.1], [0, 0.03, 0.02], [0, 0.1, 0.04]], 0.013, IRON, steps=3, sides=6, material="iron", solid=False),
        _cylinder([0.018, 0.03], 0.5, [0, 0.22, 0.07], DARK_WOOD, turn=[14, 0, 0], sides=8), _cylinder([0.036, 0.055], 0.1, [0, 0.46, 0.13], IRON, turn=[14, 0, 0], sides=10, material="iron", solid=False),
        _turned([[0.03, 0], [0.055, 0.06], [0.045, 0.13], [0.02, 0.2], [0, 0.27]], [0, 0.5, 0.14], "#ffb84d", sides=7, material="fire", solid=False)]}


def _campfire(r: Random, color: str) -> dict[str, Any]:
    parts = [_ball([0.11, 0.08, 0.1], [math.cos(a) * 0.45, 0.04, math.sin(a) * 0.45], STONE, cuts=7, vary=0.15, turn=[0, r.uniform(0, 360), 0], solid=False) for a in [i * math.tau / 10 for i in range(10)]]
    parts += [_cylinder([0.05, 0.04], 0.62, [math.cos(a) * 0.16, 0.16, math.sin(a) * 0.16], ["#1f1510", "#5a3f29"], turn=[math.degrees(math.sin(a) * -0.95), 0, math.degrees(math.cos(a) * 0.95)], sides=7, solid=False) for a in [i * math.tau / 5 + 0.2 for i in range(5)]]
    parts += [_turned([[0.05 * big, 0], [0.1 * big, 0.1 * big], [0.075 * big, 0.24 * big], [0.03 * big, 0.36 * big], [0, 0.46 * big]], [x, 0.08, z], "#ffb84d", sides=7, material="fire", solid=False) for x, z, big in ((0, 0, 1.15), (0.09, 0.05, 0.75), (-0.07, 0.07, 0.65))]
    parts += [_cylinder(0.42, 0.03, [0, 0.01, 0], "#221c18", sides=14, solid=False), _cylinder(0.5, 0.35, [0, 0.17, 0], STONE, shown=False)]
    return {"materials": {"fire": {"glow": color or "#ff8a24"}}, "parts": parts}


def _sign(r: Random, color: str) -> dict[str, Any]:
    wood = _ramp(color, PALE_WOOD, 0.75)
    return {"parts": [_box([0.1, 1.5, 0.1], [0, 0.7, 0], DARK_WOOD, round=0.012, taper=0.9),
                      _plate([[-0.45, -0.13], [0.36, -0.13], [0.5, 0], [0.36, 0.13], [-0.45, 0.13]], 0.05, [0.08, 1.2, 0.07], wood, turn=[0, 0, r.uniform(-3, 3)]),
                      _plate([[0.42, -0.11], [-0.32, -0.11], [-0.45, 0], [-0.32, 0.11], [0.42, 0.11]], 0.05, [-0.05, 0.88, 0.07], wood, turn=[0, 0, r.uniform(-4, 4)])]}


def _ladder(r: Random, color: str) -> dict[str, Any]:
    wood = _ramp(color, PALE_WOOD, 0.75)
    return {"parts": [_box([0.5, 3.0, 0.08], [0, 1.5, 0], wood, shown=False), _box([0.06, 3.0, 0.06], [0.22, 1.5, 0], wood, round=0.012, mirror="x", solid=False),
                      _cylinder(0.02, 0.42, [0, 0.25, 0], wood, turn=[0, 0, 90], sides=8, repeat={"count": 10, "step": [0, 0.28, 0]}, vary=0.1, solid=False)]}


def _well(r: Random, color: str) -> dict[str, Any]:
    gray, roof = _ramp(color, STONE, 0.7), ["#6e3324", "#a0543a"]
    parts: list[Part] = [_turned([[0.72, 0], [0.72, 0.72], [0.5, 0.72], [0.5, 0.12]], [0, 0, 0], ["#3e3b37", "#4a4742"], ring=True, sides=16, solid=False), _cylinder(0.76, 0.8, [0, 0.4, 0], gray, shown=False), _cylinder(0.52, 0.04, [0, 0.25, 0], "#1f4456", sides=16, solid=False)]
    for row in range(4):
        parts.append(_box([0.36, 0.19, 0.28], [0, 0.1 + row * 0.2, 0.62], gray, round=0.035, vary=0.0, solid=False, repeat={"count": 12}, turn=[0, 0, 0]) if row % 2 == 0 else {"turn": [0, 15, 0], "parts": [_box([0.36, 0.19, 0.28], [0, 0.1 + row * 0.2, 0.62], gray, round=0.035, solid=False, repeat={"count": 12})]})
    parts += [_box([0.1, 1.75, 0.1], [0.62, 1.55, 0], DARK_WOOD, round=0.01, mirror="x"), _cylinder(0.05, 1.24, [0, 1.6, 0], WOOD, turn=[0, 0, 90], sides=8, solid=False), _tube([[0.06, 1.6, 0.05], [0.06, 1.02, 0.05]], 0.012, "#b59a68", sides=5, solid=False),
              _turned([[0.1, 0], [0.13, 0.22], [0.115, 0.22], [0.09, 0.03]], [0.06, 0.8, 0.05], WOOD, sides=12, solid=False),
              _box([1.6, 0.05, 0.8], [0, 2.42, 0.32], roof, turn=[38, 0, 0], round=0.01), _box([1.6, 0.05, 0.8], [0, 2.42, -0.32], roof, turn=[-38, 0, 0], round=0.01),
              _plate([[-0.5, 0], [0.5, 0], [0, 0.4]], 0.06, [0.62, 2.24, 0], WOOD, turn=[0, 90, 0], mirror="x", solid=False)]
    return {"parts": parts}


def _pillar(r: Random, color: str) -> dict[str, Any]:
    gray = _ramp(color, ["#a39c8d", "#cfc8b8"], 0.75)
    flutes = 16
    ring = [[(0.27 if i % 2 else 0.245) * math.cos(math.tau * i / (flutes * 2)), (0.27 if i % 2 else 0.245) * math.sin(math.tau * i / (flutes * 2))] for i in range(flutes * 2)]
    return {"parts": [_box([0.8, 0.16, 0.8], [0, 0.08, 0], gray, round=0.02), _turned([[0.36, 0.16], [0.38, 0.22], [0.33, 0.28], [0.29, 0.33]], [0, 0, 0], gray, sides=24, solid=False),
                      _plate(ring, 2.45, [0, 1.52, 0], gray, turn=[90, 0, 0], solid=False), _cylinder(0.27, 2.45, [0, 1.52, 0], gray, shown=False),
                      _turned([[0.27, 2.72], [0.3, 2.76], [0.3, 2.8], [0.37, 2.9]], [0, 0, 0], gray, sides=24, solid=False), _box([0.8, 0.14, 0.8], [0, 2.97, 0], gray, round=0.02)]}


def _arch(r: Random, color: str) -> dict[str, Any]:
    gray = _ramp(color, STONE, 0.75)
    parts = []
    for side in (-1, 1):
        parts += [_box([0.5, 0.36, 0.55], [side * 1.0, 0.18 + i * 0.365, 0], gray, round=0.03, vary=0.1, turn=[0, r.uniform(-2, 2), 0]) for i in range(5)]
    for i in range(9):
        a, b = math.pi * i / 9 + 0.012, math.pi * (i + 1) / 9 - 0.012
        parts.append(_plate([[0.76 * math.cos(a), 0.76 * math.sin(a)], [1.25 * math.cos(a), 1.25 * math.sin(a)], [1.25 * math.cos(b), 1.25 * math.sin(b)], [0.76 * math.cos(b), 0.76 * math.sin(b)]], 0.55 if i != 4 else 0.62, [0, 1.81, 0], gray, vary=0.1))
    return {"parts": parts}


def _stairs(r: Random, color: str) -> dict[str, Any]:
    gray = _ramp(color, STONE, 0.75)
    ramp = _plate([[-1.2, 0], [1.2, 0], [1.2, 1.44]], 1.5, [0, 0, 0], gray, shown=False)  # To walk up without bumps.
    return {"parts": [ramp, *[_box([0.31, 0.18 * (i + 1), 1.5], [-1.05 + i * 0.3, 0.09 * (i + 1), 0], gray, round=0.015, vary=0.05, solid=False) for i in range(8)]]}


def _tent(r: Random, color: str) -> dict[str, Any]:
    cloth = _ramp(color, ["#8a5b2f", "#c99a5b"], 0.6)
    return {"parts": [_plate([[0, 1.62], [1.15, -0.03], [1.19, 0.0], [0, 1.7]], 2.6, [0, 0, 0], cloth, mirror="x"),
                      _plate([[0, 1.6], [-1.1, 0], [1.1, 0]], 0.03, [0, 0, -1.25], cloth), _plate([[0, 1.58], [-1.1, 0], [-0.42, 0]], 0.03, [0, 0, 1.25], cloth, mirror="x"),
                      _tube([[0, 0, 1.28], [0, 1.78, 1.28]], 0.03, WOOD, sides=6, solid=False), _tube([[0, 0, -1.28], [0, 1.78, -1.28]], 0.03, WOOD, sides=6, solid=False),
                      *[_tube([[0, 1.68, z], [0, 0, z * 1.75]], 0.008, "#d8cbb0", sides=4, solid=False) for z in (1.28, -1.28)]]}


def _house(r: Random, color: str) -> dict[str, Any]:
    wall = _ramp(color, ["#c9b797", "#e6d9bd"], 0.85, 1.05)
    roof = r.choice([["#6e3324", "#a9583c"], ["#3d4650", "#667380"], ["#5a4630", "#8d7048"]])
    beam, wide, long, high, peak = DARK_WOOD, r.uniform(4.6, 5.6), r.uniform(5.8, 7.2), 2.6, r.uniform(1.9, 2.5)
    x, z, thick = wide / 2, long / 2, 0.2
    parts: list[Part] = [_box([wide + 0.3, 0.3, long + 0.3], [0, 0.1, 0], STONE, round=0.03)]

    def side(length: float, holes: list[tuple[float, float, float, float]], at: list[float], turn: float) -> None:
        """A wall with holes in it: from, to, lowest, highest. The player can go in through the door."""
        own: list[Part] = []
        left = -length / 2
        for a, b, low, top in [*holes, (length / 2, length / 2, 0, 0)]:
            if a > left + 0.01:
                own.append(_box([a - left, high, thick], [(a + left) / 2, high / 2, 0], wall, material="wall"))
            if b > a:
                own += [_box([b - a, high - top, thick], [(a + b) / 2, (high + top) / 2, 0], wall, material="wall")]
                if low > 0:
                    own += [_box([b - a, low, thick], [(a + b) / 2, low / 2, 0], wall, material="wall"), _box([b - a, top - low, 0.03], [(a + b) / 2, (low + top) / 2, 0], ["#33505e", "#7fa3b0"], material="glass"),
                            _box([b - a + 0.16, 0.07, 0.3], [(a + b) / 2, low, 0.02], beam, solid=False), _box([0.05, top - low, 0.06], [(a + b) / 2, (low + top) / 2, 0], beam, solid=False), _box([b - a, 0.05, 0.06], [(a + b) / 2, (low + top) / 2, 0], beam, solid=False)]
                own += [_box([0.09, top - low + 0.1, 0.27], [a - 0.02, (low + top) / 2, 0], beam, solid=False), _box([0.09, top - low + 0.1, 0.27], [b + 0.02, (low + top) / 2, 0], beam, solid=False), _box([b - a + 0.22, 0.11, 0.27], [(a + b) / 2, top + 0.03, 0], beam, solid=False)]
            left = b
        own += [_box([length, 0.14, 0.26], [0, high - 0.05, 0], beam, solid=False)]
        parts.append({"at": _r([at[0], 0.25, at[1]]), "turn": [0, turn, 0], "parts": own})

    door = r.uniform(-0.5, 0.5)
    side(wide, [(-x + 0.6, -x + 1.35, 1.0, 1.95), (door - 0.5 + 0.35, door + 0.5 + 0.35, 0.0, 2.1)], [0, z - thick / 2], 0)
    side(wide, [(-0.5, 0.5, 1.0, 1.95)], [0, -z + thick / 2], 180)
    for turn, at in ((90, x - thick / 2), (-90, -x + thick / 2)):
        side(long - 2 * thick, [(-long * 0.28, -long * 0.28 + 0.95, 1.0, 1.95), (long * 0.12, long * 0.12 + 0.95, 1.0, 1.95)], [at, 0], turn)
    parts += [_box([0.18, high, 0.18], [x - 0.08, 0.25 + high / 2, z - 0.08], beam, round=0.012, mirror="xz", solid=False)]
    gable = [[-x, 0], [x, 0], [0, peak]]
    parts += [_plate(gable, thick, [0, 0.25 + high, z - thick / 2], wall, material="wall", mirror="z"), _box([0.14, peak * 0.9, 0.24], [0, 0.25 + high + peak * 0.45, z - thick / 2], beam, mirror="z", solid=False)]
    # The roof goes over the walls on all sides, with rows of tiles that lie over each other.
    steep = math.atan2(peak, x)
    length = math.hypot(x, peak) + 0.45
    rows = 9
    tile = length / rows
    for s in (1, -1):
        own = [_box([length, 0.06, long + 0.7], [length / 2, -0.04, 0], beam, material="roof")]
        own += [_box([tile * 1.25, 0.05, long + 0.8], [tile * (i + 0.5), 0.035, 0], roof, turn=[0, 0, 3.5], vary=0.12, material="roof", solid=False) for i in range(rows)]
        parts.append({"at": _r([0, 0.25 + high + peak + 0.08, 0]), "turn": [0, 0 if s == 1 else 180, 0], "parts": [{"turn": _r([0, 0, -math.degrees(steep)]), "parts": own}]})
    parts += [_box([0.3, 0.1, long + 0.84], [0, 0.25 + high + peak + 0.13, 0], roof, round=0.03, material="roof", solid=False)]
    cx, cz = x * 0.45, -z * 0.45
    base = 0.25 + high + peak * (1 - cx / x)
    parts += [_box([0.6, peak + 0.5, 0.6], [cx, base + (peak + 0.5) / 2 - 0.35, cz], ["#7d4a38", "#96604a"], round=0.02, material="wall"), _box([0.72, 0.12, 0.72], [cx, base + peak + 0.18, cz], STONE, round=0.02, solid=False), _cylinder(0.14, 0.22, [cx, base + peak + 0.32, cz], ["#7d4a38", "#96604a"], sides=10, solid=False)]
    return {"materials": {"wall": {"rough": 0.95}, "roof": {"rough": 0.8}, "glass": {"rough": 0.08, "metal": 0.2}}, "parts": parts}


def _tower(r: Random, color: str) -> dict[str, Any]:
    gray, high = _ramp(color, STONE, 0.75), r.uniform(7.0, 9.0)
    parts: list[Part] = [_turned([[2.1, 0], [2.0, 0.5], [1.75, 0.7], [1.65, high], [1.65, high]], [0, 0, 0], gray, sides=20, material="wall"),
                         _turned([[1.65, high - 0.5], [2.05, high], [2.05, high + 0.45], [0, high + 0.45]], [0, 0, 0], gray, sides=20, material="wall"),
                         _box([0.62, 0.6, 0.3], [0, high + 0.72, 1.86], gray, round=0.03, repeat={"count": 10}, solid=False),
                         _turned([[1.72, 0.0], [1.72, 0.9], [2.05, 0.9], [2.05, 0]], [0, high + 0.4, 0], gray, ring=True, sides=20, shown=False, solid=False)]
    for i in range(14):  # Some stones stick out, so that it doesn't look like a pipe.
        y = r.uniform(1.2, high - 0.9)
        parts.append({"turn": _r([0, r.uniform(0, 360), 0]), "parts": [_box([r.uniform(0.35, 0.6), 0.24, 0.16], [0, y, 1.72 - 0.1 * y / high - 0.04], gray, round=0.03, vary=0.15, solid=False)]})
    for i in range(3):
        parts.append({"turn": [0, i * 130 + 40, 0], "parts": [_box([0.22, 0.8, 0.12], [0, high * (0.35 + i * 0.2), 1.68], "#15161a", solid=False), _box([0.42, 0.14, 0.2], [0, high * (0.35 + i * 0.2) + 0.47, 1.68], gray, round=0.02, solid=False)]})
    door = [[-0.5, 0], [0.5, 0], [0.5, 1.4], [0.35, 1.75], [0, 1.95], [-0.35, 1.75], [-0.5, 1.4]]
    parts += [_plate(door, 0.24, [0, 0, 1.96], WOOD, solid=False), _plate([[x * 1.3, y * 1.12] for x, y in door], 0.2, [0, 0, 1.92], gray, solid=False), _ball(0.05, [0.32, 0.95, 2.1], IRON, material="iron", solid=False)]
    return {"materials": {**METAL, "wall": {"rough": 0.95}}, "parts": parts}


def _bridge(r: Random, color: str) -> dict[str, Any]:
    wood = _ramp(color, WOOD, 0.75)

    def up(x: float) -> float:
        return 0.55 * math.cos(x / 3.0 * math.pi / 2)

    parts: list[Part] = []
    for i in range(24):
        x = -2.875 + i * 0.25
        parts.append(_box([0.235, 0.06, 1.8], [x, up(x) + 0.05, 0], wood, turn=[0, 0, -math.degrees(math.atan(0.55 * math.pi / 6 * math.sin(x / 3.0 * math.pi / 2)))], round=0.01, vary=0.14, solid=False))
    line = [[x, up(x) - 0.06, 0.75] for x in (-3, -2, -1, 0, 1, 2, 3)]
    parts += [_tube(line, 0.09, DARK_WOOD, steps=2, sides=6, mirror="z", solid=False), _tube([[a[0] * 0.95, a[1] + 1.0, 0.82] for a in line], 0.04, wood, steps=2, sides=6, mirror="z", solid=False)]
    parts += [_box([0.1, 1.15, 0.1], [x, up(x) + 0.5, 0.82], DARK_WOOD, round=0.012, mirror="z", solid=False) for x in (-2.8, -1.4, 0, 1.4, 2.8)]
    for i in range(6):  # To walk on and not to fall off.
        a, b = -3 + i, -2 + i
        parts += [_plate([[a, up(a) - 0.12], [b, up(b) - 0.12], [b, up(b) + 0.08], [a, up(a) + 0.08]], 1.8, [0, 0, 0], wood, shown=False), _box([1, 1.1, 0.1], [(a + b) / 2, up((a + b) / 2) + 0.55, 0.82], wood, shown=False, mirror="z")]
    return {"parts": parts}


def _coin(r: Random, color: str) -> dict[str, Any]:
    gold = _ramp(color, ["#c98a1a", "#ffd34d"], 0.8, 1.2)
    star = [[(0.12 if i % 2 == 0 else 0.052) * math.sin(math.tau * i / 10), (0.12 if i % 2 == 0 else 0.052) * math.cos(math.tau * i / 10)] for i in range(10)]
    return {"materials": {"gold": {"rough": 0.25, "metal": 0.6}}, "parts": [
        {"at": [0, 0.25, 0], "parts": [_cylinder(0.21, 0.04, [0, 0, 0], gold, turn=[90, 0, 0], sides=28, material="gold"),
                                       {"turn": [90, 0, 0], "parts": [_turned([[0.205, -0.035], [0.25, -0.035], [0.25, 0.035], [0.205, 0.035]], [0, 0, 0], gold, ring=True, sides=28, material="gold", solid=False)]},
                                       _plate(star, 0.065, [0, 0, 0], gold, material="gold", solid=False)]}]}


def _gem(r: Random, color: str) -> dict[str, Any]:
    glass = _ramp(color, r.choice([["#1c6fae", "#7fe0ff"], ["#a01f3a", "#ff7f8f"], ["#1f8a4a", "#8af0a6"], ["#6a2fb0", "#cf9bff"]]), 0.7, 1.3)
    return {"materials": {"gem": {"rough": 0.05, "metal": 0.3, "glow": _ramp(glass[0], [], 0.18)[0]}}, "parts": [_turned([[0, 0], [0.2, 0.24], [0.14, 0.36], [0, 0.37]], [0, 0, 0], glass, sides=8, flat=True, material="gem")]}


def _crystals(r: Random, color: str) -> dict[str, Any]:
    glass = _ramp(color, ["#4a3aa8", "#8fb4ff"], 0.6, 1.3)
    parts: list[Part] = [_ball([0.42, 0.16, 0.36], [0, 0.04, 0], STONE, cuts=9, bumpy=0.15)]
    for i in range(7):
        angle, lean = i * 2.4, 0.0 if i == 0 else r.uniform(16, 38)
        high, wide = (0.95 if i == 0 else r.uniform(0.35, 0.65)), (0.13 if i == 0 else r.uniform(0.06, 0.1))
        parts.append({"at": _r([math.cos(angle) * (0 if i == 0 else 0.13), 0.08, math.sin(angle) * (0 if i == 0 else 0.13)]), "turn": _r([math.sin(angle) * lean, 0, -math.cos(angle) * lean]), "parts": [
            _turned([[wide * 0.8, -0.05], [wide, high * 0.72], [0, high]], [0, 0, 0], glass, sides=6, flat=True, material="crystal", vary=0.1, solid=i == 0)]})
    return {"materials": {"crystal": {"rough": 0.08, "metal": 0.1, "glow": _ramp(glass[0], [], 0.35)[0]}}, "parts": parts}


KINDS: dict[str, tuple[str, Callable[[Random, str], dict[str, Any]]]] = {
    "tree": ("a tree with leaves", _tree),
    "birch": ("a slender tree with white bark", _birch),
    "pine": ("a tall pine", _pine),
    "palm": ("a palm that leans over", _palm),
    "bush": ("a round bush", _bush),
    "grass": ("a tuft of grass, for hundreds with BcScatter", _grass),
    "fern": ("a fern", _fern),
    "flower": ("three flowers; another seed gives another color", _flower),
    "mushroom": ("a group of mushrooms", _mushroom),
    "cactus": ("a cactus with two arms", _cactus),
    "rock": ("one stone of more than a meter", _rock),
    "rocks": ("a group of stones", _rocks),
    "cliff": ("a wall of rock, 5 m wide", _cliff),
    "stump": ("what is left of a tree", _stump),
    "log": ("a fallen trunk with moss", _log),
    "crate": ("a wooden crate of 1 m", _crate),
    "barrel": ("a barrel with iron hoops", _barrel),
    "chest": ("a treasure chest", _chest),
    "pot": ("a clay pot", _pot),
    "coin": ("a coin with a star, to collect", _coin),
    "gem": ("a gem, to collect", _gem),
    "crystals": ("crystals that give light, on a stone", _crystals),
    "fence": ("2 m of fence; the next one goes on at 2 m along x", _fence),
    "stone_wall": ("2 m of low wall; the next one goes on at 2 m along x", _stone_wall),
    "table": ("a table", _table),
    "chair": ("a chair", _chair),
    "bench": ("a bench in a park", _bench),
    "lamp": ("a street lamp; put an OmniLight3D at 3.2 m", _lamp),
    "torch": ("a torch for on a wall behind it, at -z", _torch),
    "campfire": ("a fire with stones around it", _campfire),
    "sign": ("a signpost with two arrows", _sign),
    "ladder": ("a ladder of 3 m", _ladder),
    "well": ("a well with a roof", _well),
    "pillar": ("a pillar of 3 m", _pillar),
    "arch": ("a gate of stones, 1.5 m wide", _arch),
    "stairs": ("8 steps up along x, and to the physics a slope", _stairs),
    "bridge": ("a wooden bridge of 6 m along x", _bridge),
    "tent": ("a tent", _tent),
    "house": ("a house to walk into, with the door at +z", _house),
    "tower": ("a round tower of a castle", _tower),
}
