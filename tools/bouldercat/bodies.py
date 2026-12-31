"""People and animals that './bouldercat model --make' knows: a recipe with bones, and clips in which they move."""

from __future__ import annotations

import math
from random import Random
from typing import Any

from .models import Part, _ball, _box, _cylinder, _fronds, _leaves, _part, _r, _ramp, _tube, _turned  # noqa: F401

SKIN = ["#f1c9a5", "#e0ac83", "#c68a5e", "#9c6540", "#6f4529", "#4f3120"]
HAIR = ["#2a1d15", "#4a2f1d", "#7a4a26", "#b8863b", "#d9c08a", "#8c2f1a", "#8a8a88"]
SHIRT = ["#3a6ea5", "#b8433a", "#4c8a4f", "#d49a2f", "#6b4e9a", "#d8d3c4", "#2f7f86"]
TROUSERS = ["#2f3a52", "#4a4036", "#5a5f66", "#6b5637", "#26282d"]
Keys = list[Any]


def _loft(line: Any, at: Any, color: Any, **more: Any) -> Part:
    return _part("loft", at, color, more, line=line)


def _shift(keys: Keys) -> Keys:
    """Half a turn later: the other leg."""
    return keys[len(keys) // 2:] + keys[:len(keys) // 2]


def _other(keys: Keys) -> Keys:
    """The same on the other side of the body."""
    return [[key[0], -key[1], -key[2]] if isinstance(key, list) else key for key in keys]


def _both(turn: dict[str, Keys], step: bool = False) -> dict[str, Keys]:
    """What the left side does, the right side does too: at the same time, or half a turn later."""
    result = {}
    for bone, keys in turn.items():
        result[bone] = keys
        if bone.startswith("Left"):
            result["Right" + bone[4:]] = _other(_shift(keys) if step else keys)
    return result


def _sides(bones: dict[str, Any]) -> dict[str, Any]:
    result = {}
    for name, about in bones.items():
        result[name] = about
        if name.startswith("Left"):
            other = {**about, "at": [-about["at"][0], *about["at"][1:]]}
            if about["parent"].startswith("Left"):
                other["parent"] = "Right" + about["parent"][4:]
            if "soles" in about:
                other["soles"] = [[-x, y, z] for x, y, z in about["soles"]]
            result["Right" + name[4:]] = other
    # A bone comes after the one that it hangs on.
    return result


def _both_parts(parts: list[Part]) -> list[Part]:
    """Parts of the left side, and the same for the right side."""
    result = []
    for part in parts:
        bone = part["bone"]
        right = ["Right" + b[4:] if b.startswith("Left") else b for b in bone] if isinstance(bone, list) else "Right" + bone[4:]
        result += [part, {"bone": right, "scale": [-1, 1, 1], "parts": [{k: v for k, v in part.items() if k != "bone"}]}]
    return result


# --------------------------------------------------------------------------------------------------------------------------
# On two legs


def _two_legs(bones: dict[str, Any], *, weight: float = 1.0, stiff: float = 0.0, arms_out: float = 0.0) -> dict[str, Any]:
    """The clips of a body on two legs. weight: how heavy it walks. stiff: 1 for a robot. arms_out: degrees between arm and body."""
    down = -13 + arms_out  # The arms hang aslant when it is built, so that they are free from the body.
    thigh = [-25, -18, -5, 9, 20, 12, -14, -27]
    knee = [4, 16, 10, 5, 8, 42, 62, 28]
    foot = [-17, 0, 0, 2, 16, 44, 36, -6]
    run_thigh = [-40, -10, 18, 36, 24, -12, -46, -56]
    run_knee = [20, 40, 24, 14, 58, 106, 98, 48]
    run_foot = [-6, 2, 8, 42, 74, 76, 34, -2]
    loose = 1.0 - stiff

    def legs(thigh: Keys, knee: Keys, foot: Keys, times: float = 1.0) -> dict[str, Keys]:
        return {"LeftUpperLeg": [_r(a * times) for a in thigh], "LeftLowerLeg": [_r(b * times) for b in knee], "LeftFoot": [_r(float(f) - (a + b) * times) for a, b, f in zip(thigh, knee, foot)]}

    def wave(size: float, count: int = 8, shift: float = 0.0) -> list[float]:
        return [round(size * math.cos(math.tau * (i / count - shift)), 2) for i in range(count)]

    def arms(swing: float, bend: float, more: float) -> dict[str, Keys]:
        return {"LeftUpperArm": [[a, 0, down] for a in wave(swing)], "LeftLowerArm": [[round(-bend - more * (0.5 - 0.5 * math.cos(math.tau * (i / 8 - 0.5))), 2), 0, 0] for i in range(8)]}

    def turned(size: float, lean: float) -> dict[str, Keys]:
        return {"Hips": [[0, -a, round(s, 2)] for a, s in zip(wave(size), wave(size * 0.4 * loose, shift=0.25))], "Spine": [[lean, 0, 0]] * 8, "Chest": [[lean * 0.4, a, 0] for a in wave(size * 2.1)], "Head": [[-lean * 0.9, -a, 0] for a in wave(size * 1.1)]}

    rest = {"LeftUpperArm": [[0, 0, down]], "LeftLowerArm": [[-12, 0, 0]]}
    breath = 1.6 * loose
    return {
        "idle": {"seconds": 3.2, "ground": True, "turn": _both({"Spine": [[0, 0, 0], [breath * 0.5, 0, 0]], "Chest": [[0, 0, 0], [-breath, 0, 0]], "Head": [[0, 0, 0], [breath * 0.6, 4 * loose, 0], [0, 0, 0], [breath * 0.6, -4 * loose, 0]], "LeftUpperArm": [[2, 0, down], [-1, 0, down + 2 * loose]], "LeftLowerArm": [[-12, 0, 0], [-15, 0, 0]]})},
        "walk": {"seconds": _r(0.98 * weight), "ground": True, "turn": {**_both({**legs(thigh, knee, foot), **arms(22 * loose + 8, 14, 16 * loose)}, True), **turned(5, 3)}},
        "run": {"seconds": _r(0.58 * weight), "ground": True, "move": {"Hips": [[0, a, 0] for a in (0.02, 0.0, 0.0, 0.05) * 2]}, "turn": {**_both({**legs(run_thigh, run_knee, run_foot), **arms(48 * loose + 14, 72, 24 * loose)}, True), **turned(7, 11)}},
        "jump": {"seconds": 0.45, "loop": False, "turn": _both({"LeftUpperLeg": [-46, 6, -30], "LeftLowerLeg": [78, 4, 52], "LeftFoot": [-30, 38, 26], "LeftUpperArm": [[34, 0, down], [-120, 0, down + 22], [-96, 0, down + 30]], "LeftLowerArm": [-34, -18, -26], "Spine": [16, -6, 3]})},
        "fall": {"seconds": 0.7, "turn": _both({"LeftUpperLeg": [-34, -28], "LeftLowerLeg": [56, 48], "LeftFoot": [20, 24], "LeftUpperArm": [[-28, 0, down + 62], [-22, 0, down + 72]], "LeftLowerArm": [-30, -38], "Spine": [6, 9]})},
        "attack": {"seconds": 0.5, "loop": False, "ground": True, "turn": {**_both(rest), "Hips": [[0, 0, 0], [0, -14, 0], [0, 18, 0], [0, 8, 0], [0, 0, 0]], "Chest": [[0, 0, 0], [-6, -34, 0], [12, 38, 0], [8, 20, 0], [0, 0, 0]], "Head": [[0, 0, 0], [0, 30, 0], [-6, -34, 0], [0, -14, 0], [0, 0, 0]],
                                                                         "RightUpperArm": [[0, 0, -down], [-150, 0, -down - 16], [-62, 0, -down + 10], [-24, 0, -down], [0, 0, -down]], "RightLowerArm": [-12, -84, -12, -20, -12], "LeftUpperLeg": [0, -8, -22, -12, 0], "LeftLowerLeg": [0, 10, 22, 12, 0], "LeftFoot": [0, -2, 0, 0, 0], "RightUpperLeg": [0, 6, 16, 8, 0], "RightLowerLeg": [0, 6, 8, 4, 0], "RightFoot": [0, -12, -10, -8, 0]}},
        "hit": {"seconds": 0.4, "loop": False, "ground": True, "turn": _both({"Spine": [0, -16, -6, 0], "Chest": [0, -12, -4, 0], "Head": [0, 18, -8, 0], "LeftUpperArm": [[0, 0, down], [-32, 0, down + 26], [-12, 0, down + 8], [0, 0, down]], "LeftLowerArm": [-12, -54, -30, -12], "LeftUpperLeg": [0, -12, -5, 0], "LeftLowerLeg": [0, 24, 10, 0], "LeftFoot": [0, -12, -5, 0]})},
        "die": {"seconds": 1.1, "loop": False, "move": {"Hips": [[0, 0, 0], [0, -0.16, -0.05], [0, _r(0.17 - bones["Hips"]["at"][1]), -0.45], [0, _r(0.12 - bones["Hips"]["at"][1]), -0.5]]}, "turn": _both({"Hips": [0, -24, -84, -90], "Spine": [0, -10, 6, 0], "Head": [0, 24, -6, 0], "LeftUpperLeg": [0, -34, -22, [2, 0, 5]], "LeftLowerLeg": [0, 62, 30, 6], "LeftFoot": [0, -14, 8, 30], "LeftUpperArm": [[0, 0, down], [-52, 0, down + 30], [-6, 0, down + 62], [4, 0, down + 52]], "LeftLowerArm": [-12, -46, -20, -10]})},
        "wave": {"seconds": 1.6, "loop": False, "ground": True, "turn": {**_both(rest), "RightUpperArm": [[0, 0, -down], [-14, 0, -132], [-14, 0, -140], [-14, 0, -128], [-14, 0, -140], [-14, 0, -130], [0, 0, -down]], "RightLowerArm": [[-12, 0, 0], [0, 0, -18], [0, 0, 32], [0, 0, -20], [0, 0, 32], [0, 0, -10], [-12, 0, 0]], "Head": [[0, 0, 0], [0, -6, -7], [0, -6, -7], [0, 0, 0]]}},
        "sit": {"seconds": 3.0, "move": {"Hips": [[0, _r(0.5 - bones["Hips"]["at"][1]), 0]]}, "turn": _both({"LeftUpperLeg": [[-88, 0, 6]], "LeftLowerLeg": [[86, 0, 0]], "LeftFoot": [[2, 0, 0]], "LeftUpperArm": [[-34, 0, down + 2], [-36, 0, down + 2]], "LeftLowerArm": [[-52, 0, 0]], "Chest": [[0, 0, 0], [-breath, 0, 0]], "Head": [[4, 0, 0], [2, 6 * loose, 0]]})},
    }


def _person_bones(high: float = 1.0, wide: float = 1.0) -> dict[str, Any]:
    def at(x: float, y: float, z: float = 0.0) -> list[float]:
        return _r([x * wide, y * high, z])

    bones = {"Hips": {"at": at(0, 0.93)}, "Spine": {"at": at(0, 1.04), "parent": "Hips"}, "Chest": {"at": at(0, 1.2), "parent": "Spine"}, "Neck": {"at": at(0, 1.43), "parent": "Chest"}, "Head": {"at": at(0, 1.5), "parent": "Neck"},
             "LeftUpperArm": {"at": at(0.168, 1.365), "parent": "Chest"}, "LeftLowerArm": {"at": at(0.262, 1.114), "parent": "LeftUpperArm"}, "LeftHand": {"at": at(0.348, 0.878), "parent": "LeftLowerArm"},
             "LeftUpperLeg": {"at": at(0.092, 0.9), "parent": "Hips"}, "LeftLowerLeg": {"at": at(0.1, 0.49, 0.005), "parent": "LeftUpperLeg"}, "LeftFoot": {"at": at(0.104, 0.085, -0.01), "parent": "LeftLowerLeg", "soles": [_r([0.104 * wide, 0, -0.07]), _r([0.104 * wide, 0, 0.16])]}}
    return _sides(bones)


def _limbs(bones: dict[str, Any], arm: list[float], leg: list[float], sleeve: Any, skin: Any, trousers: Any, *, bare: float = 0.55, material: str | None = None) -> list[Part]:
    """Arms and legs as tubes along the bones. bare: how much of the arm shows, from the hand up."""
    a, b, c = (bones[name]["at"] for name in ("LeftUpperArm", "LeftLowerArm", "LeftHand"))
    d, e, f = (bones[name]["at"] for name in ("LeftUpperLeg", "LeftLowerLeg", "LeftFoot"))
    bend_arm, bend_leg = ["LeftUpperArm", "LeftLowerArm"], ["LeftUpperLeg", "LeftLowerLeg"]
    middle = [(p + q) / 2 for p, q in zip(a, b)]
    lower = [(p + q) / 2 for p, q in zip(b, c)]
    parts = [_tube([a, middle, b, lower, c], [arm[0], arm[0] * 0.95, arm[1], arm[1] * 1.02, arm[2]], skin, sides=10, steps=3, bone=bend_arm),
             _tube([d, [(p + q) / 2 for p, q in zip(d, e)], e, [(p + q) / 2 for p, q in zip(e, f)], f], [leg[0], leg[0] * 0.9, leg[1], leg[1] * 1.0, leg[2]], trousers, sides=12, steps=3, bone=bend_leg, material=material)]
    if bare < 1:
        # A sleeve goes over the arm, to the elbow or on to the hand.
        end = [p + (q - p) * min((1 - bare) * 2, 1) for p, q in zip(a, b)] if bare >= 0.5 else [p + (q - p) * (1 - bare * 2) for p, q in zip(b, c)]
        line = [a, end] if bare >= 0.5 else [a, b, end]
        parts.append(_tube(line, [arm[0] * 1.25, arm[1] * 1.4] if bare >= 0.5 else [arm[0] * 1.25, arm[1] * 1.3, arm[2] * 1.45], sleeve, sides=10, steps=1 if bare >= 0.5 else 4, bone=bend_arm))
        parts.append(_ball(arm[0] * 1.255, a, sleeve, detail=2, bone="LeftUpperArm"))
    return _both_parts(parts)


def _hand(bones: dict[str, Any], big: float, color: Any) -> list[Part]:
    x, y, z = bones["LeftHand"]["at"]
    return _both_parts([_loft([[-0.105 * big, 0.022 * big, 0.034 * big], [-0.075 * big, 0.034 * big, 0.062 * big], [-0.03 * big, 0.038 * big, 0.07 * big], [0.012 * big, 0.034 * big, 0.044 * big]], [x + 0.006, y, z + 0.004], color, steps=2, sides=10, turn=[0, 0, 18], bone="LeftHand"),
                        _tube([[x - 0.004, y - 0.012 * big, z + 0.026 * big], [x - 0.006, y - 0.045 * big, z + 0.05 * big], [x + 0.002, y - 0.07 * big, z + 0.052 * big]], [0.013 * big, 0.014 * big, 0.009 * big], color, sides=7, steps=2, bone="LeftHand")])


def _shoe(bones: dict[str, Any], color: Any, big: float = 1.0, sole: str = "#2a2724") -> list[Part]:
    x, _, z = bones["LeftFoot"]["at"]
    return _both_parts([_loft([[-0.09, 0.075, 0.05], [-0.07, 0.085, 0.085], [0.02, 0.09, 0.1], [0.1, 0.1, 0.085], [0.155, 0.085, 0.06], [0.175, 0.05, 0.035]], [x, 0.052, z + 0.02], color, steps=2, sides=12, square=0.3, turn=[90, 0, 0], bone="LeftFoot"),
                        _box([0.098 * big, 0.022, 0.262 * big], [x, 0.011, z + 0.052], sole, round=0.008, bone="LeftFoot")])


def _face(y: float, z: float, r: Random, skin: str, brow: str, big: float = 1.0) -> list[Part]:
    parts = []
    for side in (-1, 1):
        parts += [_ball([0.0165 * big, 0.02 * big, 0.009 * big], [side * 0.047, y, z], "#f7f4ee", detail=2, bone="Head"), _ball([0.0105 * big, 0.0145 * big, 0.007 * big], [side * 0.045, y - 0.001, z + 0.006 * big], "#23303a", detail=2, bone="Head"),
                  _box([0.042, 0.009, 0.012], [side * 0.048, y + 0.042 * big, z - 0.001], brow, turn=[0, side * 14, side * -5], round=0.003, bone="Head")]
    dark = _ramp(skin, [], 0.55, 0.75)
    return [*parts, _ball([0.013, 0.018, 0.017], [0, y - 0.034, z + 0.014], skin, detail=2, bone="Head"), _box([0.045, 0.008, 0.01], [0, y - 0.078, z + 0.0], dark[1], turn=[8, 0, 0], round=0.003, bone="Head")]


def _head(y: float, skin: str, ears: bool = True) -> list[Part]:
    head = [_loft([[-0.135, 0.07, 0.08, 0.018], [-0.115, 0.125, 0.15, 0.012], [-0.05, 0.188, 0.205, 0.002], [0.03, 0.212, 0.232, -0.005], [0.09, 0.185, 0.21, -0.008], [0.128, 0.11, 0.13, -0.008], [0.14, 0.0, 0.0, -0.008]], [0, y, 0], skin, steps=3, sides=18, bone="Head"),
            _tube([[0, y - 0.21, -0.008], [0, y - 0.08, 0.0]], [0.052, 0.05], skin, sides=10, bone=["Neck", "Head"])]
    if ears:
        head += [_ball([0.014, 0.03, 0.022], [side * 0.104, y - 0.012, -0.004], skin, detail=2, bone="Head") for side in (-1, 1)]
    return head


def _hair(r: Random, y: float, color: Any, kind: int) -> list[Part]:
    top = [[0.0, 0.226, 0.235, -0.022], [0.05, 0.228, 0.248, -0.014], [0.1, 0.2, 0.225, -0.012], [0.14, 0.125, 0.145, -0.012], [0.155, 0.0, 0.0, -0.012]]
    back = _loft([[-0.09, 0.15, 0.08, -0.07], [-0.03, 0.205, 0.13, -0.062], [0.05, 0.226, 0.16, -0.055], [0.1, 0.19, 0.12, -0.045]], [0, y, 0], color, steps=2, sides=16, bone="Head")
    parts = [_loft(top, [0, y + 0.012, 0], color, steps=2, sides=18, bone="Head"), back]
    if kind == 0:  # Short, to one side.
        parts += [_loft([[-0.095, 0.03, 0.03], [-0.03, 0.055, 0.035], [0.05, 0.05, 0.035], [0.095, 0.02, 0.02]], [0.006, y + 0.088, 0.088], color, steps=2, sides=10, turn=[0, 0, 82], bone="Head")]
    elif kind == 1:  # Long.
        parts += [_loft([[-0.27, 0.13, 0.05, -0.03], [-0.16, 0.225, 0.09, -0.02], [0.0, 0.25, 0.14, 0.0], [0.09, 0.2, 0.1, 0.01]], [0, y, -0.075], color, steps=3, sides=16, bone="Head"),
                  *[_loft([[-0.2, 0.02, 0.03], [-0.1, 0.035, 0.07], [0.06, 0.03, 0.09], [0.1, 0.01, 0.04]], [side * 0.108, y, 0.0], color, steps=2, sides=10, bone="Head") for side in (-1, 1)]]
    elif kind == 2:  # A bun.
        parts += [_ball(0.062, [0, y + 0.09, -0.14], color, detail=2, bone="Head"), _loft([[-0.1, 0.02, 0.03], [0.0, 0.05, 0.04], [0.1, 0.02, 0.03]], [0, y + 0.098, 0.088], color, steps=2, sides=10, turn=[0, 0, 90], bone="Head")]
    elif kind == 3:  # Curls.
        parts += [_ball(r.uniform(0.045, 0.06), [math.cos(a) * 0.092, y + h, math.sin(a) * 0.1 - 0.02], color, detail=1, bone="Head") for h, count in ((0.05, 9), (0.1, 7), (0.145, 3)) for a in [i * math.tau / count + h * 9 for i in range(count)] if h > 0.06 or math.sin(a) < 0.45]
    return parts


def _person(r: Random, color: str) -> dict[str, Any]:
    high, wide = r.uniform(0.95, 1.05), r.uniform(0.94, 1.06)
    bones = _person_bones(high, wide)
    skin, hair, trousers = r.choice(SKIN), r.choice(HAIR), r.choice(TROUSERS)
    shirt = _ramp(color or r.choice(SHIRT), [], 0.86, 1.06)
    y = 1.615 * high
    parts = [*_head(y, skin), *_face(y + 0.004, 0.107, r, skin, hair), *_hair(r, y, _ramp(hair, [], 0.8, 1.15), r.randrange(4)),
             _loft([[h * high, w * wide, d] for h, w, d in ((0.815, 0.08, 0.1), (0.845, 0.2, 0.165), (0.9, 0.3, 0.2), (0.96, 0.28, 0.19), (1.0, 0.24, 0.16))], [0, 0, 0], trousers, steps=2, sides=16, square=0.2, bone=["Hips", "Spine"]),
             _loft([[h * high, w * wide, d, f] for h, w, d, f in ((0.945, 0.308, 0.212, 0), (1.03, 0.284, 0.2, 0), (1.13, 0.292, 0.2, 0), (1.26, 0.345, 0.218, 0.004), (1.345, 0.385, 0.196, 0), (1.395, 0.33, 0.165, -0.004), (1.43, 0.19, 0.138, -0.004), (1.445, 0.13, 0.12, -0.004))], [0, 0, 0], shirt, steps=2, sides=20, square=0.22, bone=["Hips", "Spine", "Chest"], blend=0.07),
             _turned([[0.066, -0.012], [0.078, -0.01], [0.074, 0.014], [0.062, 0.012]], [0, 1.437 * high, -0.004], shirt, ring=True, sides=16, bone="Chest")]
    parts += _limbs(bones, [0.046, 0.039, 0.028], [0.09, 0.063, 0.05], shirt, skin, trousers, bare=r.choice([0.55, 0.62, 0.04]))
    parts += _hand(bones, 1.0, skin) + _shoe(bones, r.choice(["#3a2a20", "#e6e3dc", "#23252a", "#7a3a2a"]))
    return {"bones": bones, "parts": parts, "clips": _two_legs(bones)}


def _robot(r: Random, color: str) -> dict[str, Any]:
    bones = _person_bones()
    paint, steel = _ramp(color or r.choice(["#d8dbe0", "#e0a52a", "#4f8fb8", "#b5483a"]), [], 0.82, 1.05), ["#3a3f46", "#575d66"]
    light = r.choice(["#5fe0ff", "#ffb03a", "#7dff8a"])
    y = 1.62
    parts = [_box([0.27, 0.24, 0.24], [0, y, 0], paint, round=0.04, bone="Head", material="paint"), _box([0.21, 0.085, 0.02], [0, y + 0.015, 0.118], "#15181c", round=0.008, bone="Head"),
             *[_ball([0.024, 0.024, 0.01], [side * 0.052, y + 0.016, 0.129], light, detail=2, bone="Head", material="light") for side in (-1, 1)], *[_cylinder(0.045, 0.03, [side * 0.147, y, 0], steel, turn=[0, 0, 90], sides=14, bone="Head", material="steel") for side in (-1, 1)],
             _cylinder(0.006, 0.13, [0.09, y + 0.17, -0.04], steel, sides=6, bone="Head", material="steel"), _ball(0.016, [0.09, y + 0.24, -0.04], light, detail=2, bone="Head", material="light"),
             _cylinder(0.045, 0.14, [0, 1.46, 0], steel, sides=12, bone="Neck", material="steel"),
             _loft([[1.13, 0.27, 0.2], [1.2, 0.36, 0.25], [1.36, 0.42, 0.27], [1.42, 0.36, 0.22]], [0, 0, 0], paint, sides=16, square=0.75, bone="Chest", material="paint"), _box([0.16, 0.1, 0.02], [0, 1.31, 0.13], steel, round=0.006, bone="Chest", material="steel"), _ball([0.03, 0.03, 0.012], [0, 1.31, 0.142], light, detail=2, bone="Chest", material="light"),
             _cylinder(0.085, 0.14, [0, 1.08, 0], steel, sides=14, bone=["Spine", "Chest"], material="steel"), _loft([[0.87, 0.2, 0.17], [0.92, 0.29, 0.21], [1.02, 0.27, 0.2]], [0, 0, 0], paint, sides=16, square=0.7, bone="Hips", material="paint")]
    a, b, c, d, e, f = (bones[name]["at"] for name in ("LeftUpperArm", "LeftLowerArm", "LeftHand", "LeftUpperLeg", "LeftLowerLeg", "LeftFoot"))

    def between(p: list[float], q: list[float], share: float) -> list[float]:
        return [u + (v - u) * share for u, v in zip(p, q)]

    limbs = [_ball(0.07, a, paint, detail=2, bone="LeftUpperArm", material="paint"), _tube([a, b], 0.03, steel, sides=10, bone="LeftUpperArm", material="steel"), _tube([between(a, b, 0.25), between(a, b, 0.78)], [0.052, 0.045], paint, sides=12, bone="LeftUpperArm", material="paint"),
             _ball(0.042, b, steel, detail=2, bone="LeftLowerArm", material="steel"), _tube([between(b, c, 0.1), between(b, c, 0.95)], [0.045, 0.056], paint, sides=12, bone="LeftLowerArm", material="paint"), _ball(0.035, c, steel, detail=2, bone="LeftHand", material="steel"),
             *[_box([0.018, 0.09, 0.024], [c[0] + x, c[1] - 0.07, c[2] + z], steel, round=0.005, bone="LeftHand", material="steel") for x, z in ((0.022, -0.02), (0.022, 0.02), (-0.018, 0.0))],
             _ball(0.066, d, steel, detail=2, bone="LeftUpperLeg", material="steel"), _tube([between(d, e, 0.12), between(d, e, 0.86)], [0.075, 0.058], paint, sides=12, bone="LeftUpperLeg", material="paint"), _ball(0.054, e, steel, detail=2, bone="LeftLowerLeg", material="steel"),
             _tube([between(e, f, 0.12), between(e, f, 0.92)], [0.058, 0.07], paint, sides=12, bone="LeftLowerLeg", material="paint"), _box([0.13, 0.085, 0.27], [f[0], 0.0425, 0.045], steel, round=0.02, bone="LeftFoot", material="steel")]
    return {"materials": {"paint": {"rough": 0.4, "metal": 0.2}, "steel": {"rough": 0.4, "metal": 0.7}, "light": {"glow": light}}, "bones": bones, "parts": [*parts, *_both_parts(limbs)], "clips": _two_legs(bones, stiff=0.8, weight=1.1)}


def _knight(r: Random, color: str) -> dict[str, Any]:
    bones = _person_bones(1.0, 1.04)
    steel, dark, cloth = ["#7d858f", "#aab2bb"], ["#3a3f46", "#4d535b"], _ramp(color or r.choice(["#a8322c", "#2f5fa0", "#3f7a45", "#6b4e9a"]), [], 0.8, 1.05)
    y = 1.615
    parts = [_loft([[-0.15, 0.17, 0.19, 0.0], [-0.1, 0.225, 0.25, 0.004], [0.04, 0.24, 0.262, 0.0], [0.11, 0.2, 0.22, -0.004], [0.15, 0.1, 0.11, -0.004], [0.158, 0, 0, -0.004]], [0, y, 0], steel, steps=2, sides=18, bone="Head", material="steel"),
             _box([0.17, 0.022, 0.03], [0, y + 0.012, 0.122], "#0f1114", bone="Head"), _box([0.018, 0.13, 0.03], [0, y - 0.05, 0.127], steel, round=0.004, bone="Head", material="steel"), *[_box([0.008, 0.05, 0.02], [side * x, y - 0.07, 0.122 - x * 0.2], "#0f1114", bone="Head") for side in (-1, 1) for x in (0.03, 0.05)],
             _loft([[-0.14, 0.02, 0.03, -0.09], [-0.04, 0.035, 0.09, -0.06], [0.06, 0.035, 0.1, 0.0], [0.13, 0.015, 0.05, 0.05]], [0, y + 0.2, -0.05], cloth, steps=3, sides=10, bone="Head"), _tube([[0, 1.4, 0], [0, 1.5, 0]], 0.062, dark, sides=12, bone=["Neck", "Head"], material="steel"),
             _loft([[0.99, 0.3, 0.21], [1.13, 0.31, 0.215], [1.26, 0.385, 0.26, 0.012], [1.36, 0.4, 0.23, 0.004], [1.42, 0.24, 0.17], [1.45, 0.16, 0.15]], [0, 0, 0], steel, steps=2, sides=20, square=0.2, bone=["Hips", "Spine", "Chest"], blend=0.03, material="steel"),
             _loft([[0.73, 0.47, 0.38], [0.82, 0.43, 0.33], [0.96, 0.375, 0.25], [1.02, 0.322, 0.226]], [0, 0, 0], cloth, steps=2, sides=20, bone="Hips"), _turned([[0.152, -0.025], [0.162, -0.025], [0.162, 0.025], [0.152, 0.025]], [0, 1.0, 0], ["#4a2f1d", "#5e3f28"], ring=True, sides=18, scale=[1.0, 1.0, 0.74], bone="Hips"), _box([0.05, 0.05, 0.02], [0, 1.0, 0.118], "#c79a3f", round=0.006, bone="Hips", material="steel"),
             _plate_cross(cloth)]
    parts += _limbs(bones, [0.052, 0.044, 0.036], [0.092, 0.068, 0.055], dark, dark, dark, bare=1.0, material="steel")
    a, b, c, e, f = (bones[name]["at"] for name in ("LeftUpperArm", "LeftLowerArm", "LeftHand", "LeftLowerLeg", "LeftFoot"))
    plates = [_ball([0.095, 0.08, 0.095], [a[0] + 0.012, a[1] + 0.012, 0], steel, detail=2, bone="LeftUpperArm", material="steel"), _tube([[b[0] + 0.012, b[1] - 0.045, 0], [c[0], c[1] + 0.02, 0]], [0.06, 0.047], steel, sides=12, bone="LeftLowerArm", material="steel"), _ball(0.052, b, steel, detail=2, bone="LeftLowerArm", material="steel"),
              _ball([0.076, 0.078, 0.084], [e[0], e[1], 0.012], steel, detail=2, bone="LeftLowerLeg", material="steel"), _tube([[e[0], e[1] - 0.06, 0], [f[0], f[1] + 0.02, -0.004]], [0.082, 0.07], steel, sides=12, bone="LeftLowerLeg", material="steel")]
    parts += _both_parts(plates) + _hand(bones, 1.1, dark) + _shoe(bones, steel)
    x, hand_y, z = -c[0], c[1] - 0.05, c[2] + 0.01
    parts += [{"at": _r([x, hand_y, z]), "turn": [78, 0, 0], "bone": "RightHand", "parts": [_cylinder(0.016, 0.2, [0, 0, 0], ["#4a2f1d", "#5e3f28"], sides=8), _ball(0.026, [0, -0.115, 0], "#c79a3f", detail=2, material="steel"), _box([0.2, 0.028, 0.034], [0, 0.11, 0], "#c79a3f", round=0.008, material="steel"),
                                                                                                                  _loft([[0.0, 0.05, 0.014], [0.62, 0.04, 0.012], [0.74, 0.0, 0.0]], [0, 0.12, 0], ["#a9b1ba", "#d5dade"], sides=4, material="steel")]},
              {"at": _r([b[0] + 0.095, (b[1] + c[1]) / 2 - 0.02, 0.0]), "turn": [0, 90, 0], "bone": "LeftLowerArm", "parts": [_plate_shield(0.0, 1.0, steel, "steel"), _plate_shield(0.012, 0.86, cloth, "")]}]
    clips = _two_legs(bones, weight=1.08, arms_out=6)
    return {"materials": {"steel": {"rough": 0.38, "metal": 0.65}}, "bones": bones, "parts": parts, "clips": clips}


def _plate_cross(color: Any) -> Part:
    return _part("plate", [0, 1.24, 0.138], color, {"bone": "Chest", "turn": [-4, 0, 0]}, line=[[-0.02, -0.09], [0.02, -0.09], [0.02, 0.0], [0.07, 0.0], [0.07, 0.04], [0.02, 0.04], [0.02, 0.09], [-0.02, 0.09], [-0.02, 0.04], [-0.07, 0.04], [-0.07, 0.0], [-0.02, 0.0]], depth=0.02)


def _plate_shield(z: float, big: float, color: Any, material: str) -> Part:
    line = [[-0.2, 0.24], [0.2, 0.24], [0.21, 0.02], [0.16, -0.16], [0.0, -0.32], [-0.16, -0.16], [-0.21, 0.02]]
    return _part("plate", [0, 0, z], color, {"material": material}, line=[[_r(x * big), _r(y * big)] for x, y in line], depth=0.024)


def _zombie(r: Random, color: str) -> dict[str, Any]:
    made = _person(r, color or r.choice(["#5b5a44", "#4a4f58", "#6a4038"]))
    skin = r.choice(["#7f9a6a", "#8a9a86", "#6f8a70"])
    text = {tone: skin for tone in SKIN}

    def rot(part: Any) -> Any:
        if isinstance(part, dict):
            return {k: rot(v) for k, v in part.items()}
        if isinstance(part, list):
            return [rot(v) for v in part]
        return {"#23303a": "#d8d04a", "#f7f4ee": "#2a2a22"}.get(part, text.get(part, part)) if isinstance(part, str) else part

    made["parts"] = rot(made["parts"])
    y = made["bones"]["Head"]["at"][1]
    made["parts"] += [_ball([0.05, 0.035, 0.02], [0.09, y - 0.28, 0.095], "#5a1f1a", bumpy=0.4, detail=2, bone="Chest"), _ball([0.03, 0.02, 0.012], [-0.04, y + 0.03, 0.103], "#5a1f1a", bumpy=0.4, detail=2, bone="Head")]
    clips = _two_legs(made["bones"], weight=1.9, stiff=0.45)
    for name in ("idle", "walk", "run"):  # Arms ahead, head aslant, and it drags its legs.
        turn = clips[name]["turn"]
        count = len(turn["Head"])
        turn.update({"LeftUpperArm": [[-72 + 5 * math.sin(math.tau * i / count), 0, -8] for i in range(count)], "RightUpperArm": [[-80 + 5 * math.cos(math.tau * i / count), 0, 10] for i in range(count)], "LeftLowerArm": [[-14, 0, 0]], "RightLowerArm": [[-8, 0, 0]], "LeftHand": [[34, 0, 0]], "RightHand": [[20, 0, 0]],
                     "Head": [[8, 6, 14 + 3 * math.sin(math.tau * i / count)] for i in range(count)], "Spine": [[12 + 2 * math.sin(math.tau * i / count), 0, -5] for i in range(count)]})
        clips[name]["turn"] = {bone: [_r(key) for key in keys] for bone, keys in turn.items()}
    made["clips"] = clips
    return made


# --------------------------------------------------------------------------------------------------------------------------
# On four legs


def _four_legs(high: float, long: float, wide: float, neck: list[float], head: list[float], tail: list[list[float]], foot: float) -> dict[str, Any]:
    """The bones of an animal: how high its hips are, from there to its shoulders, and how far its legs are apart."""
    back, front, w = -long / 2, long / 2, wide / 2
    bones: dict[str, Any] = {"Hips": {"at": _r([0, high, back])}, "Spine": {"at": _r([0, high * 1.02, 0]), "parent": "Hips"}, "Chest": {"at": _r([0, high, front]), "parent": "Spine"}, "Neck": {"at": _r(neck), "parent": "Chest"}, "Head": {"at": _r(head), "parent": "Neck"}}
    for i, at in enumerate(tail[:-1]):
        bones[f"Tail{i + 1}"] = {"at": _r(at), "parent": "Hips" if i == 0 else f"Tail{i}"}
    bones.update({
        "LeftFrontUpper": {"at": _r([w, high * 0.82, front]), "parent": "Chest"}, "LeftFrontLower": {"at": _r([w, high * 0.45, front - high * 0.03]), "parent": "LeftFrontUpper"}, "LeftFrontFoot": {"at": _r([w, high * 0.13, front - high * 0.01]), "parent": "LeftFrontLower", "soles": [_r([w, 0, front - foot * 0.3]), _r([w, 0, front + foot * 0.7])]},
        "LeftBackUpper": {"at": _r([w, high * 0.86, back]), "parent": "Hips"}, "LeftBackLower": {"at": _r([w, high * 0.52, back + high * 0.12]), "parent": "LeftBackUpper"}, "LeftBackFoot": {"at": _r([w, high * 0.27, back - high * 0.13]), "parent": "LeftBackLower", "soles": [_r([w, 0, back - high * 0.1 - foot * 0.3]), _r([w, 0, back - high * 0.1 + foot * 0.7])]}})
    return _sides(bones)


def _legs_of(bones: dict[str, Any], thick: float, color: Any, foot: float, hoof: Any, haunch: float = 1.5) -> list[Part]:
    f, g, h = (bones[name]["at"] for name in ("LeftFrontUpper", "LeftFrontLower", "LeftFrontFoot"))
    a, b, c = (bones[name]["at"] for name in ("LeftBackUpper", "LeftBackLower", "LeftBackFoot"))
    front, back = [f[0], foot * 0.3, f[2]], [a[0], foot * 0.3, a[2] - (a[2] - c[2]) * 0.8]
    return _both_parts([_tube([[f[0] * 0.8, f[1] * 1.08, f[2]], g, h, front], [thick * 1.5, thick, thick * 0.72, thick * 0.75], color, sides=10, steps=3, bone=["LeftFrontUpper", "LeftFrontLower", "LeftFrontFoot"], blend=thick),
                        _tube([[a[0] * 0.75, a[1] * 1.05, a[2]], [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2, (a[2] + b[2]) / 2], b, c, back], [thick * haunch * 1.35, thick * haunch * 1.15, thick * 1.05, thick * 0.72, thick * 0.75], color, sides=10, steps=3, bone=["LeftBackUpper", "LeftBackLower", "LeftBackFoot"], blend=thick),
                        *[_loft([[0, thick * 1.9, foot * 0.9, foot * 0.12], [foot * 0.22, thick * 1.9, foot * 0.86, foot * 0.1], [foot * 0.45, thick * 1.5, foot * 0.55, 0.0]], [x, 0, z], hoof, steps=2, sides=12, square=0.2, bone=bone) for x, z, bone in ((f[0], f[2], "LeftFrontFoot"), (back[0], back[2], "LeftBackFoot"))]])


def _on_four(bones: dict[str, Any], *, weight: float = 1.0, wag: float = 20.0, bow: tuple[float, float] = (14.0, 42.0), chin: float = 62.0) -> dict[str, Any]:
    def turn(keys: Keys, share: float) -> Keys:
        """Later by a share of the clip."""
        count = round(len(keys) * share) % len(keys)
        return keys[len(keys) - count:] + keys[:len(keys) - count]

    def legs(front: list[Keys], back: list[Keys], when: tuple[float, float, float, float]) -> dict[str, Keys]:
        result = {}
        for side, end, keys, share in (("Left", "Back", back, when[0]), ("Left", "Front", front, when[1]), ("Right", "Back", back, when[2]), ("Right", "Front", front, when[3])):
            upper, lower, flat = keys
            result.update({f"{side}{end}Upper": turn(upper, share), f"{side}{end}Lower": turn(lower, share), f"{side}{end}Foot": turn([_r(float(c) - a - b) for a, b, c in zip(upper, lower, flat)], share)})
        return result

    def wave(size: float, times: int = 1, shift: float = 0.0, count: int = 8) -> list[float]:
        return [round(size * math.sin(math.tau * (times * i / count + shift)), 2) for i in range(count)]

    # Each leg: its upper part, its lower part, and how its foot is turned to the ground.
    walk = [[-26, -16, -4, 10, 22, 11, -15, -31], [0, 4, 4, 0, 4, 58, 72, 22], [-4, 0, 0, 0, 14, 60, 28, -8]], [[-26, -17, -4, 11, 24, 13, -13, -31], [2, 8, 6, 0, -2, 46, 68, 24], [-4, 0, 0, 2, 16, 56, 26, -8]]
    run = [[-46, -16, 18, 42, 30, -4, -38, -56], [4, 10, 4, 12, 66, 98, 72, 26], [-10, 0, 6, 34, 74, 76, 24, -12]], [[-46, -14, 22, 44, 30, 2, -32, -54], [10, 14, 0, -4, 46, 88, 82, 34], [-10, 0, 8, 34, 70, 74, 26, -12]]
    tails = [name for name in bones if name.startswith("Tail")]

    def tail(size: float, times: int = 1, lift: float = 0.0) -> dict[str, Keys]:
        return {name: [[lift if i == 0 else 0, v, 0] for v in wave(size, times, -0.12 * i)] for i, name in enumerate(tails)}

    high = bones["Hips"]["at"][1]
    side = bones["LeftFrontUpper"]["at"][0]
    neck, head = bones["Neck"]["at"], bones["Head"]["at"]
    rest = math.degrees(math.atan2(head[1] - neck[1], head[2] - neck[2]))  # How steep its neck goes up,
    bend = _r(rest + 62 - bow[0])  # and how far that bends to reach the ground.
    tilt, fold = bow
    nod = _r(chin - tilt - bend)  # The mouth ends this far below level.
    lying = {f"{s}{e}{p}": [0, a * 0.4, a, a] for s in ("Left", "Right") for e, p, a in (("Front", "Upper", -18), ("Front", "Lower", 34), ("Front", "Foot", 20), ("Back", "Upper", -10), ("Back", "Lower", 20), ("Back", "Foot", 10))}
    return {
        "idle": {"seconds": 2.8, "ground": True, "turn": {"Spine": [[0, 0, 0], [0.8, 0, 0]], "Neck": [[0, 0, 0], [2, 5, 0], [0, 0, 0], [3, -5, 0]], "Head": [[0, 0, 0], [-1, 6, 4], [0, 0, 0], [-2, -6, -3]], **tail(wag, 2 if wag > 15 else 1)}},
        "walk": {"seconds": _r(0.84 * weight), "ground": True, "turn": {**legs(*walk, (0, 0.25, 0.5, 0.75)), "Hips": [[0, a, b] for a, b in zip(wave(2.5), wave(2))], "Chest": [[0, a, b] for a, b in zip(wave(-4), wave(-3))], "Neck": [[a, 0, 0] for a in wave(4, 2)], "Head": [[a, 0, 0] for a in wave(-3, 2, -0.1)], **tail(wag * 0.7)}},
        "run": {"seconds": _r(0.36 * weight), "ground": True, "move": {"Hips": [[0, _r(a * high), 0] for a in (0.03, 0.0, 0.0, 0.05, 0.1, 0.02, 0.0, 0.06)]},
                "turn": {**legs(*run, (0, 0.5, 0.125, 0.625)), "Hips": [[a, 0, 0] for a in wave(7, shift=0.05)], "Spine": [[a, 0, 0] for a in wave(-9, shift=0.1)], "Chest": [[a, 0, 0] for a in wave(-8, shift=0.1)], "Neck": [[14 + a, 0, 0] for a in wave(8, shift=0.05)], "Head": [[-10 + a, 0, 0] for a in wave(5)], **tail(5, lift=-14)}},
        "jump": {"seconds": 0.5, "loop": False, "turn": {**{f"{s}{b}": keys for s in ("Left", "Right") for b, keys in (("FrontUpper", [0, -52, -58]), ("FrontLower", [0, 78, 44]), ("FrontFoot", [0, 34, 28]), ("BackUpper", [0, 40, 46]), ("BackLower", [0, -8, 6]), ("BackFoot", [0, 24, 30]))}, "Hips": [0, -22, -10], "Neck": [0, 8, 4]}},
        "fall": {"seconds": 0.8, "turn": {**{f"{s}{b}": keys for s in ("Left", "Right") for b, keys in (("FrontUpper", [-34, -28]), ("FrontLower", [18, 24]), ("BackUpper", [-18, -12]), ("BackLower", [26, 20]))}, "Hips": [8, 6]}},
        "attack": {"seconds": 0.55, "loop": False, "ground": True, "turn": {**{f"{s}{b}": keys for s in ("Left", "Right") for b, keys in (("FrontUpper", [0, 14, -26, -10, 0]), ("FrontLower", [0, 16, 6, 4, 0]), ("BackUpper", [0, -18, 16, 6, 0]), ("BackLower", [0, 30, -4, 0, 0]), ("BackFoot", [0, -12, -6, 0, 0]), ("FrontFoot", [0, -30, 18, 6, 0]))}, "Neck": [0, -26, 26, 8, 0], "Head": [0, 22, -34, 4, 0]}},
        "hit": {"seconds": 0.4, "loop": False, "ground": True, "turn": {"Neck": [0, -30, -8, 0], "Head": [0, 24, 6, 0], "Spine": [[0, 0, 0], [0, 14, 0], [0, 4, 0], [0, 0, 0]], "Chest": [[0, 0, 0], [0, 12, 6], [0, 4, 0], [0, 0, 0]]}},
        "eat": {"seconds": 2.4, "ground": True, "turn": {"Hips": [tilt], **{f"{s}{b}": [a] for s in ("Left", "Right") for b, a in (("BackUpper", -tilt), ("FrontUpper", -tilt - fold), ("FrontLower", fold * 2), ("FrontFoot", -fold))}, "Neck": [[bend, 0, 0], [bend + 3, 5, 0], [bend, 0, 0], [bend + 3, -5, 0]], "Head": [[nod, 0, 0], [_r(nod + 10), 0, 0]] * 2, **tail(wag * 0.5)}},
        "die": {"seconds": 0.9, "loop": False, "move": {"Hips": [[0, 0, 0], [side, -0.12 * high, 0], [side * 1.5, _r(-high + side * 1.7), 0], [side * 1.5, _r(-high + side * 1.5), 0]]}, "turn": {"Hips": [[0, 0, 0], [0, 0, 24], [0, 0, 92], [0, 0, 88]], "Neck": [0, -14, 18, 14], "Head": [0, 10, 8, 6], **lying}}}


def _dog(r: Random, color: str) -> dict[str, Any]:
    fur = _ramp(color or r.choice(["#b98a55", "#6b4a30", "#d8c7a8", "#4a4644", "#a8623a"]), [], 0.85, 1.08)
    light = r.choice([fur, ["#e6dccb", "#f3ecdf"]])
    high, long = r.uniform(0.5, 0.56), r.uniform(0.5, 0.58)
    front = long / 2
    neck, head = [0, high * 1.08, front + 0.08], [0, high * 1.42, front + 0.17]
    tail = [[0, high * 1.08, -front - 0.1], [0, high * 1.3, -front - 0.22], [0, high * 1.6, -front - 0.27]]
    bones = _four_legs(high, long, 0.17, neck, head, tail, 0.1)
    x, y, z = head
    parts = [_loft([[-front - 0.13, 0.08, 0.1, 0.0], [-front - 0.06, 0.18, 0.2, 0.01], [-front * 0.3, 0.19, 0.215, 0.0], [front * 0.5, 0.215, 0.27, 0.025], [front + 0.05, 0.19, 0.25, 0.005], [front + 0.13, 0.1, 0.12, -0.03]], [0, high * 0.98, 0], fur, steps=3, sides=16, turn=[90, 0, 0], bone=["Hips", "Spine", "Chest"], blend=0.12),
             _tube([[0, high * 0.98, front], neck, [0, y - 0.01, z - 0.02]], [0.1, 0.082, 0.07], fur, sides=12, steps=3, bone=["Chest", "Neck", "Head"], blend=0.05),
             _loft([[-0.09, 0.1, 0.1, 0.0], [-0.03, 0.155, 0.15, 0.0], [0.04, 0.14, 0.135, 0.005], [0.085, 0.085, 0.085, 0.022], [0.17, 0.068, 0.062, 0.03], [0.2, 0.04, 0.035, 0.028]], [0, y + 0.01, z + 0.03], fur, steps=3, sides=16, turn=[90, 0, 0], bone="Head"),
             _loft([[0.07, 0.06, 0.03], [0.15, 0.058, 0.03], [0.185, 0.03, 0.02]], [0, y - 0.045, z + 0.03], light, steps=2, sides=12, turn=[90, 0, 0], bone="Head"), _ball([0.021, 0.016, 0.014], [0, y - 0.005, z + 0.232], "#1d1a19", detail=2, bone="Head"),
             _tube(tail, [0.035, 0.03, 0.012], fur, sides=8, steps=4, bone=["Tail1", "Tail2"], blend=0.05), _turned([[0.083, -0.014], [0.092, -0.014], [0.092, 0.014], [0.083, 0.014]], [0, high * 1.2, front + 0.108], "#b8332c", ring=True, sides=16, turn=[24, 0, 0], bone="Neck")]
    ears = r.randrange(2)
    for side in (-1, 1):
        parts += [_ball([0.012, 0.014, 0.008], [side * 0.042, y + 0.036, z + 0.1], "#1d1a19", detail=2, bone="Head"),
                  _loft([[-0.09, 0.05, 0.012], [-0.03, 0.065, 0.018], [0.03, 0.03, 0.015]], [side * 0.082, y + 0.035, z + 0.02], fur if ears else ["#3a2a20", "#4a372b"], steps=2, sides=10, turn=[0, side * 70, side * 12], bone="Head") if ears else _loft([[-0.04, 0.055, 0.02], [0.02, 0.045, 0.016], [0.075, 0.0, 0.0]], [side * 0.05, y + 0.095, z + 0.0], fur, steps=2, sides=10, turn=[-8, 0, side * -12], bone="Head")]
    parts += _legs_of(bones, 0.034, fur, 0.1, light)
    return {"bones": bones, "parts": parts, "clips": _on_four(bones, weight=0.85, wag=28)}


def _cat(r: Random, color: str) -> dict[str, Any]:
    fur = _ramp(color or r.choice(["#d98a3d", "#6f6a66", "#2b2928", "#e8e0d2", "#a88a66"]), [], 0.85, 1.1)
    high, long = 0.27, 0.3
    front = long / 2
    neck, head = [0, high * 1.08, front + 0.03], [0, high * 1.33, front + 0.08]
    tail = [[0, high * 1.05, -front - 0.06], [0, high * 1.15, -front - 0.17], [0, high * 1.6, -front - 0.22], [0, high * 1.95, -front - 0.18]]
    bones = _four_legs(high, long, 0.088, neck, head, tail, 0.052)
    x, y, z = head
    parts = [_loft([[-front - 0.075, 0.05, 0.06, 0.0], [-front - 0.03, 0.1, 0.115, 0.006], [0, 0.108, 0.12, 0.008], [front * 0.7, 0.1, 0.122, 0.006], [front + 0.05, 0.07, 0.08, -0.008]], [0, high * 0.98, 0], fur, steps=3, sides=16, turn=[90, 0, 0], bone=["Hips", "Spine", "Chest"], blend=0.07),
             _tube([[0, high * 0.98, front], neck, [0, y, z]], [0.052, 0.045, 0.042], fur, sides=12, steps=3, bone=["Chest", "Neck", "Head"], blend=0.03),
             _ball([0.062, 0.054, 0.056], [0, y + 0.018, z + 0.012], fur, detail=3, bone="Head"), _ball([0.03, 0.02, 0.02], [0, y + 0.0, z + 0.058], ["#e8dfd0", "#f3ede2"], detail=2, bone="Head"), _ball([0.007, 0.005, 0.005], [0, y + 0.012, z + 0.076], "#c7776d", detail=1, bone="Head"),
             _tube(tail, [0.017, 0.016, 0.016, 0.011], fur, sides=8, steps=4, bone=["Tail1", "Tail2", "Tail3"], blend=0.04)]
    eye = r.choice(["#8fbf3a", "#e0b52a", "#5aa0c8"])
    for side in (-1, 1):
        parts += [_ball([0.0125, 0.0125, 0.007], [side * 0.026, y + 0.03, z + 0.06], eye, detail=2, bone="Head"), _ball([0.004, 0.0105, 0.004], [side * 0.026, y + 0.03, z + 0.0655], "#14110f", detail=2, bone="Head"),
                  _loft([[-0.02, 0.042, 0.016], [0.045, 0.0, 0.0]], [side * 0.036, y + 0.072, z + 0.008], fur, sides=8, turn=[-6, 0, side * -16], bone="Head"), *[_tube([[side * 0.02, y + 0.004, z + 0.066], [side * 0.075, y + h, z + 0.05]], 0.0008, "#f0ece4", sides=3, bone="Head") for h in (0.014, -0.004)]]
    if r.random() < 0.6:  # Stripes.
        dark = _ramp(fur[0], [], 0.6, 0.75)
        parts += [_turned([[0.0585, -0.006], [0.0605, -0.006], [0.0605, 0.006], [0.0585, 0.006]], [0, high * 0.98 - 0.004, at], dark, ring=True, sides=16, turn=[90, 0, 0], scale=[0.9, 1, 1.02], bone=bone) for at, bone in ((-0.1, "Hips"), (-0.045, "Spine"), (0.01, "Spine"), (0.065, "Chest"))]
    parts += _legs_of(bones, 0.0175, fur, 0.052, r.choice([fur, ["#f0ebe2", "#ffffff"]]), 1.6)
    return {"bones": bones, "parts": parts, "clips": _on_four(bones, weight=0.72, wag=12)}


def _horse(r: Random, color: str) -> dict[str, Any]:
    fur = _ramp(color or r.choice(["#7a4a2b", "#4a2f20", "#b98c5e", "#d9d4ca", "#2c2725"]), [], 0.85, 1.08)
    mane = r.choice([["#1f1916", "#2e2622"], ["#d9cdb4", "#efe6d2"]])
    high, long = 1.28, 1.0
    front = long / 2
    neck, head = [0, high * 1.02, front + 0.16], [0, high * 1.46, front + 0.5]
    tail = [[0, high * 1.03, -front - 0.24], [0, high * 0.85, -front - 0.38], [0, high * 0.42, -front - 0.4]]
    bones = _four_legs(high, long, 0.32, neck, head, tail, 0.15)
    x, y, z = head
    parts = [_loft([[-front - 0.3, 0.2, 0.28, 0.02], [-front - 0.12, 0.52, 0.56, 0.0], [-front * 0.3, 0.55, 0.6, 0.04], [front * 0.5, 0.54, 0.64, 0.06], [front + 0.1, 0.42, 0.58, 0.02], [front + 0.27, 0.2, 0.3, -0.03]], [0, high * 0.97, 0], fur, steps=3, sides=18, turn=[90, 0, 0], bone=["Hips", "Spine", "Chest"], blend=0.3),
             _tube([[0, high * 0.94, front - 0.02], neck, [0, high * 1.25, front + 0.35], [0, y + 0.01, z - 0.03]], [0.3, 0.24, 0.175, 0.12], fur, sides=14, steps=3, bone=["Chest", "Neck", "Head"], blend=0.12),
             _loft([[-0.12, 0.13, 0.15, 0.0], [-0.02, 0.21, 0.26, 0.0], [0.16, 0.175, 0.2, 0.01], [0.36, 0.12, 0.135, 0.02], [0.46, 0.125, 0.135, 0.02], [0.51, 0.07, 0.07, 0.02]], [0, y, z], fur, steps=3, sides=16, turn=[128, 0, 0], bone="Head"),
             _tube([tail[0], [0, high * 0.98, -front - 0.34], *tail[1:]], [0.045, 0.06, 0.08, 0.03], mane, sides=10, steps=4, bone=["Tail1", "Tail2"], blend=0.15),
             _part("plate", [0, 0, 0], mane, {"turn": [0, -90, 0], "bone": ["Neck", "Head"], "blend": 0.12}, line=[[front - 0.1, high * 1.05], [front - 0.12, high * 1.13], [front - 0.02, high * 1.26], [front + 0.13, high * 1.39], [front + 0.26, high * 1.5], [front + 0.4, high * 1.575], [front + 0.5, high * 1.56], [front + 0.45, high * 1.45], [front + 0.3, high * 1.28], [front + 0.12, high * 1.1]], depth=0.035), _loft([[-0.12, 0.02, 0.03], [0, 0.07, 0.05], [0.05, 0.03, 0.03]], [0, y + 0.1, z + 0.1], mane, steps=2, sides=8, turn=[-50, 0, 0], bone="Head")]
    for side in (-1, 1):
        parts += [_ball([0.016, 0.026, 0.026], [side * 0.088, y - 0.03, z + 0.115], "#14110f", detail=2, bone="Head"), _loft([[-0.03, 0.05, 0.03], [0.03, 0.05, 0.026], [0.12, 0.0, 0.0]], [side * 0.06, y + 0.15, z - 0.01], fur, steps=2, sides=8, turn=[10, 0, side * -10], bone="Head"), _ball([0.012, 0.016, 0.014], [side * 0.043, y - 0.33, z + 0.36], "#2a1f1a", detail=1, bone="Head")]
    parts += _legs_of(bones, 0.07, fur, 0.15, ["#1f1b18", "#332c27"], 1.75)
    return {"bones": bones, "parts": parts, "clips": _on_four(bones, weight=1.25, wag=9, bow=(7, 28), chin=36)}


# --------------------------------------------------------------------------------------------------------------------------
# With wings, fins, eight legs or none


def _bird(r: Random, color: str) -> dict[str, Any]:
    feathers = _ramp(color or r.choice(["#3f7fbf", "#c8452c", "#e0b02a", "#4a4a4e", "#4f9a5a"]), [], 0.75, 1.1)
    belly = ["#e8dfcc", "#f5efe2"]
    bones = _sides({"Body": {"at": [0, 0.13, 0]}, "Head": {"at": [0, 0.185, 0.06], "parent": "Body"}, "Tail": {"at": [0, 0.13, -0.08], "parent": "Body"}, "LeftWing": {"at": [0.046, 0.148, 0.03], "parent": "Body"}, "LeftWingTip": {"at": [0.15, 0.15, 0.02], "parent": "LeftWing"}, "LeftLeg": {"at": [0.025, 0.09, 0.0], "parent": "Body"}, "LeftFoot": {"at": [0.025, 0.012, 0.0], "parent": "LeftLeg", "soles": [[0.025, 0, -0.01], [0.025, 0, 0.03]]}})
    wing = [[0.0, 0.035], [0.1, 0.045], [0.17, 0.032], [0.235, -0.008], [0.21, -0.03], [0.18, -0.04], [0.145, -0.05], [0.105, -0.058], [0.06, -0.06], [0.0, -0.045]]
    parts = [_loft([[-0.1, 0.03, 0.03, 0.0], [-0.05, 0.085, 0.085, 0.0], [0.01, 0.11, 0.115, 0.004], [0.06, 0.085, 0.095, -0.004], [0.09, 0.05, 0.05, -0.02]], [0, 0.135, 0], feathers, steps=3, sides=16, turn=[80, 0, 0], bone="Body"), _ball([0.044, 0.045, 0.065], [0, 0.12, 0.014], belly, detail=2, bone="Body"),
             _ball(0.043, [0, 0.2, 0.066], feathers, detail=3, bone="Head"), _loft([[0, 0.022, 0.02], [0.035, 0.0, 0.0]], [0, 0.195, 0.104], "#e8a02a", sides=8, turn=[96, 0, 0], bone="Head"), _part("plate", [0, 0.135, -0.075], feathers, {"turn": [-82, 0, 0], "bone": "Tail"}, line=[[-0.015, 0], [0.015, 0], [0.036, 0.13], [0.0, 0.142], [-0.036, 0.13]], depth=0.006)]
    for side in (-1, 1):
        parts.append(_ball([0.006, 0.008, 0.008], [side * 0.036, 0.208, 0.086], "#14110f", detail=2, bone="Head"))
    parts += _both_parts([_part("plate", [0.04, 0.149, 0.03], feathers, {"turn": [90, 0, 0], "bone": ["LeftWing", "LeftWingTip"], "blend": 0.03}, line=[[x, -z] for x, z in wing], depth=0.008), _tube([[0.025, 0.1, 0.0], [0.025, 0.05, -0.006], [0.025, 0.008, 0.0]], 0.0045, "#d8912a", sides=6, bone="LeftLeg"), *[_tube([[0.025, 0.008, 0.0], [0.025 + x, 0.004, z]], 0.0035, "#d8912a", sides=5, bone="LeftFoot") for x, z in ((0, 0.032), (0.014, 0.026), (-0.014, 0.026), (0, -0.018))]])
    folded, tip = [72, 86, 0], [0, 0, 0]
    rest = _both({"LeftWing": [folded], "LeftWingTip": [tip]})
    tucked = _both({"LeftLeg": [[74, 0, 0]], "LeftFoot": [[30, 0, 0]]})
    return {"bones": bones, "parts": parts, "clips": {
        "idle": {"seconds": 2.6, "ground": True, "turn": {**rest, "Head": [[0, 0, 0], [0, 32, 6], [0, 32, 0], [0, -28, -6], [12, -28, 0], [0, 0, 0]], "Tail": [0, 0, -8, 0]}},
        "walk": {"seconds": 0.42, "speed": 0.4, "ground": True, "move": {"Body": [[0, 0, 0], [0, 0.03, 0], [0, 0.035, 0], [0, 0, 0]]}, "turn": {**rest, **_both({"LeftLeg": [-16, 26, -10, -22], "LeftFoot": [16, 10, 10, 22]}), "Body": [6, -6, 0, 8], "Head": [-6, 6, 0, -8]}},
        "fly": {"seconds": 0.36, "move": {"Body": [[0, 0.0, 0], [0, 0.014, 0], [0, 0.0, 0], [0, -0.014, 0]]}, "turn": {**_both({"LeftWing": [[0, 0, 48], [6, 0, 4], [0, 0, -42], [-8, 0, 6]], "LeftWingTip": [[0, 0, 14], [0, 0, 26], [0, 0, -10], [0, 0, -34]]}), **tucked, "Body": [4, 0, 4, 8], "Head": [-6, -2, -6, -10]}},
        "glide": {"seconds": 2.4, "turn": {**_both({"LeftWing": [[0, 0, 10], [0, 0, 14]], "LeftWingTip": [[0, 0, 6], [0, 0, 2]]}), **tucked, "Body": [[0, 0, 3], [0, 0, -3]]}},
        "hit": {"seconds": 0.35, "loop": False, "turn": {**_both({"LeftWing": [folded, [0, 10, 20], folded], "LeftWingTip": [tip, [0, 0, 10], tip]}), "Body": [0, -26, 0], "Head": [0, 20, 0]}},
        "die": {"seconds": 0.8, "loop": False, "move": {"Body": [[0, 0, 0], [0, 0.02, 0], [0, -0.075, 0]]}, "turn": {**_both({"LeftWing": [folded, [0, 0, 30], [0, 0, 8]], "LeftWingTip": [tip, [0, 0, 0], [0, 0, -6]], "LeftLeg": [0, 20, 30]}), "Body": [0, 60, 178], "Head": [0, 20, 20]}}}}


def _fish(r: Random, color: str) -> dict[str, Any]:
    scales = _ramp(color or r.choice(["#e07a2a", "#3f8fc8", "#d8c23a", "#7a9ab0", "#c84a6a"]), [], 0.8, 1.15)
    fin = _ramp(scales[0], [], 0.75, 1.0)
    bones = {"Body": {"at": [0, 0, 0.05]}, "Back": {"at": [0, 0, -0.05], "parent": "Body"}, "Tail": {"at": [0, 0, -0.14], "parent": "Back"}, "LeftFin": {"at": [0.045, -0.02, 0.05], "parent": "Body"}, "RightFin": {"at": [-0.045, -0.02, 0.05], "parent": "Body"}}
    parts = [_loft([[-0.17, 0.014, 0.04], [-0.1, 0.05, 0.09], [0.0, 0.092, 0.16], [0.08, 0.09, 0.15], [0.14, 0.062, 0.09], [0.17, 0.03, 0.035]], [0, 0, 0], scales, steps=3, sides=16, turn=[90, 0, 0], bone=["Tail", "Back", "Body"], blend=0.05),
             _part("plate", [0, 0, -0.16], fin, {"turn": [0, -90, 0], "bone": "Tail"}, line=[[0, -0.015], [-0.11, -0.09], [-0.085, 0.0], [-0.11, 0.09], [0, 0.015]], depth=0.006), _part("plate", [0, 0.07, 0], fin, {"turn": [0, -90, 0], "bone": ["Back", "Body"]}, line=[[-0.06, 0.0], [0.06, 0.0], [0.02, 0.045], [-0.07, 0.06]], depth=0.006), _part("plate", [0, -0.07, -0.02], fin, {"turn": [0, -90, 0], "bone": "Back"}, line=[[-0.04, 0.005], [0.03, 0.0], [-0.05, -0.04]], depth=0.006)]
    for side, name in ((1, "LeftFin"), (-1, "RightFin")):
        parts += [_ball([0.007, 0.013, 0.013], [side * 0.036, 0.015, 0.115], "#f4f1e6", detail=2, bone="Body"), _ball([0.005, 0.008, 0.008], [side * 0.041, 0.015, 0.117], "#14110f", detail=2, bone="Body"), _part("plate", [side * 0.042, -0.02, 0.05], fin, {"turn": [70, 0, side * -30], "bone": name}, line=[[0, 0.012], [side * 0.06, -0.01], [side * 0.05, -0.045], [0, -0.012]], depth=0.005)]

    def swim(size: float, seconds: float, speed: float) -> dict[str, Any]:
        wave = [[[0, _r(size * times * math.sin(math.tau * (i / 8 - late))), 0] for i in range(8)] for times, late in ((0.3, 0.0), (0.8, 0.12), (1.4, 0.3))]
        return {"seconds": seconds, "speed": speed, "turn": {"Body": wave[0], "Back": wave[1], "Tail": wave[2], "LeftFin": [[0, 0, 8], [0, 0, -24]], "RightFin": [[0, 0, -8], [0, 0, 24]]}}

    return {"bones": bones, "parts": parts, "clips": {"idle": swim(9, 1.8, 0), "swim": swim(17, 0.8, 0.8), "die": {"seconds": 1.4, "loop": False, "turn": {"Body": [[0, 0, 0], [0, 0, 100], [0, 0, 180]], "Tail": [[0, 0, 0], [0, 20, 0], [0, 6, 0]]}}}}


def _spider(r: Random, color: str) -> dict[str, Any]:
    fur = _ramp(color or r.choice(["#2b2624", "#4a3324", "#3a2f3f"]), [], 0.8, 1.3)
    bones: dict[str, Any] = {"Body": {"at": [0, 0.2, 0.04]}, "Belly": {"at": [0, 0.21, -0.06], "parent": "Body"}}
    parts = [_ball([0.085, 0.06, 0.1], [0, 0.2, 0.05], fur, detail=3, bone="Body"), _ball([0.13, 0.115, 0.16], [0, 0.245, -0.19], fur, detail=3, bone="Belly"), *[_ball([0.05 - i * 0.012, 0.012, 0.03], [0, 0.35 - i * 0.012 - i * i * 0.004, -0.16 - i * 0.05], r.choice(["#b8332c", "#d89a2a"]) if i == 0 else "#b8332c", detail=2, bone="Belly") for i in range(3)]]
    turn: dict[str, Keys] = {}
    stand, hit, die = {}, {}, {}
    for i, angle in enumerate((38, 12, -14, -42)):
        for side, name in ((1, "Left"), (-1, "Right")):
            way = [side * math.cos(math.radians(angle)), math.sin(math.radians(angle))]
            hip, knee, end = [way[0] * 0.075, 0.2, 0.05 + way[1] * 0.085], [way[0] * 0.24, 0.36, 0.05 + way[1] * 0.26], [way[0] * 0.44, 0.0, 0.05 + way[1] * 0.5]
            upper, lower = f"{name}Leg{i + 1}", f"{name}Shin{i + 1}"
            bones[upper] = {"at": _r(hip), "parent": "Body"}
            bones[lower] = {"at": _r(knee), "parent": upper, "soles": [_r(end)]}
            parts.append(_tube([hip, [(a + b) / 2 + (0.02 if k == 1 else 0) for k, (a, b) in enumerate(zip(hip, knee))], knee, [(a + b) / 2 for a, b in zip(knee, end)], end], [0.022, 0.021, 0.018, 0.012, 0.004], fur, sides=7, steps=2, bone=[upper, lower], blend=0.02))
            late = (i % 2 + (side < 0)) % 2
            step = [[0, _r(side * 15 * math.cos(math.tau * (k / 8 + late / 2))), _r(side * 17 * max(math.sin(math.tau * (k / 8 + late / 2)), 0))] for k in range(8)]
            turn[upper] = step
            stand[upper] = [[0, 0, 0], [0, 0, side * 1.5]]
            hit[upper] = [[0, 0, 0], [0, 0, side * 16], [0, 0, 0]]
            die[upper], die[lower] = [[0, 0, 0], [0, 0, side * 24], [0, 0, side * 40]], [[0, 0, 0], [0, 0, side * -40], [0, 0, side * -76]]
    for side in (-1, 1):
        parts += [*[_ball(0.012 - k * 0.003, [side * (0.022 + k * 0.022), 0.225 + k * 0.008, 0.143 - k * 0.012], "#d8332c", detail=1, bone="Body", material="eye") for k in range(2)], _loft([[-0.05, 0.0, 0.0], [0.0, 0.022, 0.022]], [side * 0.026, 0.16, 0.13], "#15110f", sides=8, turn=[-14, 0, 0], bone="Body")]
    return {"materials": {"eye": {"rough": 0.1, "glow": "#5a0a08"}}, "bones": bones, "parts": parts, "clips": {
        "idle": {"seconds": 2.2, "turn": {**stand, "Belly": [0, -4]}}, "walk": {"seconds": 0.5, "ground": True, "turn": {**turn, "Belly": [[0, 3, 0], [0, -3, 0]]}},
        "attack": {"seconds": 0.5, "loop": False, "move": {"Body": [[0, 0, 0], [0, 0.03, -0.06], [0, 0.05, 0.14], [0, 0, 0]]}, "turn": {"Body": [0, -28, 10, 0], **{f"{s}Leg1": [[0, 0, 0], [0, 0, k * 62], [0, 0, k * 6], [0, 0, 0]] for s, k in (("Left", 1), ("Right", -1))}}},
        "hit": {"seconds": 0.35, "loop": False, "move": {"Body": [[0, 0, 0], [0, -0.06, -0.05], [0, 0, 0]]}, "turn": hit}, "die": {"seconds": 0.9, "loop": False, "move": {"Body": [[0, 0, 0], [0, 0.12, 0], [0, -0.04, 0]]}, "turn": {**die, "Body": [[0, 0, 0], [0, 0, 100], [0, 0, 180]]}}}}


def _slime(r: Random, color: str) -> dict[str, Any]:
    jelly = _ramp(color or r.choice(["#4fae4a", "#4a8fd0", "#c05ab0", "#e0a030"]), [], 0.75, 1.25)
    bones = {"Body": {"at": [0, 0, 0]}, "Top": {"at": [0, 0.26, 0], "parent": "Body"}}
    parts = [_loft([[0, 0.62, 0.6], [0.05, 0.72, 0.7], [0.18, 0.7, 0.68], [0.34, 0.54, 0.52], [0.45, 0.32, 0.3], [0.49, 0, 0]], [0, 0, 0], jelly, steps=3, sides=24, bone=["Body", "Top"], blend=0.16, material="jelly"), _ball([0.07, 0.03, 0.05], [-0.12, 0.4, 0.13], "#ffffff", detail=2, turn=[30, 0, 28], bone="Top", material="jelly")]
    for side in (-1, 1):
        parts += [_ball([0.042, 0.058, 0.022], [side * 0.11, 0.27, 0.278], "#16201a", detail=2, turn=[-20, 0, 0], bone="Top"), _ball([0.013, 0.016, 0.01], [side * 0.11 + 0.012, 0.292, 0.293], "#ffffff", detail=1, bone="Top")]
    parts.append(_tube([[-0.05, 0.19, 0.334], [0, 0.172, 0.342], [0.05, 0.19, 0.334]], 0.009, "#16201a", sides=6, steps=3, bone="Top"))
    hop = {"scale": {"Body": [[1.14, 0.78, 1.14], [0.9, 1.2, 0.9], [0.95, 1.08, 0.95], [1.2, 0.7, 1.2]]}, "move": {"Body": [[0, 0, 0], [0, 0.2, 0], [0, 0.22, 0], [0, 0, 0]]}}
    return {"materials": {"jelly": {"rough": 0.15}}, "bones": bones, "parts": parts, "clips": {
        "idle": {"seconds": 1.6, "scale": {"Body": [[1, 1, 1], [1.05, 0.92, 1.05]]}, "turn": {"Top": [[0, 0, 2], [0, 0, -2]]}}, "walk": {"seconds": 0.75, "speed": 0.8, **hop}, "run": {"seconds": 0.5, "speed": 2.0, **hop},
        "jump": {"seconds": 0.4, "loop": False, "scale": {"Body": [[1.2, 0.7, 1.2], [0.8, 1.35, 0.8], [0.92, 1.12, 0.92]]}}, "fall": {"seconds": 0.8, "scale": {"Body": [[0.9, 1.15, 0.9], [0.93, 1.1, 0.93]]}},
        "attack": {"seconds": 0.5, "loop": False, "move": {"Body": [[0, 0, 0], [0, 0, -0.1], [0, 0.12, 0.3], [0, 0, 0]]}, "scale": {"Body": [[1, 1, 1], [1.2, 0.7, 0.9], [0.9, 1.0, 1.35], [1, 1, 1]]}, "turn": {"Top": [0, -8, 10, 0]}},
        "hit": {"seconds": 0.35, "loop": False, "scale": {"Body": [[1, 1, 1], [1.3, 0.6, 1.3], [0.92, 1.1, 0.92], [1, 1, 1]]}}, "die": {"seconds": 0.8, "loop": False, "scale": {"Body": [[1, 1, 1], [0.9, 1.2, 0.9], [1.5, 0.12, 1.5], [1.6, 0.06, 1.6]]}}}}


BODIES = {
    "person": ("a person with clothes and hair; every seed is somebody else", _person),
    "knight": ("a knight with a sword and a shield", _knight),
    "robot": ("a robot on two legs", _robot),
    "zombie": ("a zombie with its arms ahead", _zombie),
    "dog": ("a dog that wags its tail", _dog),
    "cat": ("a cat", _cat),
    "horse": ("a horse", _horse),
    "bird": ("a small bird that walks and flies", _bird),
    "fish": ("a fish of 30 cm", _fish),
    "spider": ("a spider as large as a dog", _spider),
    "slime": ("a slime that hops", _slime),
}
