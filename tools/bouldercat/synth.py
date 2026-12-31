"""Makes sounds from numbers: waves, noise, filters and a room. No packages and no recordings."""

from __future__ import annotations

import math
import random
import struct
import sys
import wave
from array import array
from bisect import bisect_right
from pathlib import Path
from typing import Any, Callable

RATE = 44100
WAVES = ("sine", "triangle", "square", "saw", "noise")
_BLOCK = 32  # So many samples keep the same pitch and filter.
_TAU = math.tau
# What a layer can have besides 'wave', and what it is without.
LAYER = {"pitch": 440.0, "loud": None, "amount": 1.0, "after": 0.0, "low_pass": None, "high_pass": None, "band_pass": None, "sharp": 0.7, "fm": None, "vibrato": None, "drive": 0.0, "duty": 0.5}


class Wrong(ValueError):
    """The recipe can't be made. The message says why."""


def points(value: Any, seconds: float, name: str) -> list[tuple[float, float]]:
    """A number, numbers that follow each other evenly, or pairs of a time and a number."""
    def number(x: Any) -> float:
        if isinstance(x, bool) or not isinstance(x, (int, float)) or not math.isfinite(x):
            raise Wrong(f"'{name}' has to be a number, a list of numbers, or a list of [seconds, number]. It is {value!r}.")
        return float(x)

    if not isinstance(value, (list, tuple)):
        return [(0.0, number(value))]
    if not value:
        raise Wrong(f"'{name}' is empty.")
    if all(isinstance(x, (list, tuple)) and len(x) == 2 for x in value):
        pairs = [(number(t), number(v)) for t, v in value]
        if pairs != sorted(pairs, key=lambda pair: pair[0]):
            raise Wrong(f"The times in '{name}' have to go up.")
        return pairs
    return [(seconds * i / max(len(value) - 1, 1), number(v)) for i, v in enumerate(value)]


def curve(given: list[tuple[float, float]], by_ratio: bool = False) -> Callable[[float], float]:
    """The value at a time. A pitch goes by ratio, so that every octave takes as long."""
    if len(given) == 1:
        only = given[0][1]
        return lambda t: only
    times = [t for t, _ in given]
    values = [math.log(max(v, 1e-3)) if by_ratio else v for _, v in given]

    def at(t: float) -> float:
        i = bisect_right(times, t)
        if i == 0:
            value = values[0]
        elif i == len(times):
            value = values[-1]
        else:
            before, after = times[i - 1], times[i]
            value = values[i - 1] + (values[i] - values[i - 1]) * (t - before) / (after - before)
        return math.exp(value) if by_ratio else value

    return at


def length(layer: dict[str, Any]) -> float:
    loud = layer.get("loud")
    return loud[-1][0] if isinstance(loud, (list, tuple)) and loud and isinstance(loud[-1], (list, tuple)) else 0.0


def render_layer(layer: dict[str, Any], seconds: float, chance: random.Random, rate: int = RATE) -> list[float]:
    """The samples of one layer, which lasts as long as its loudness says, or else `seconds`."""
    unknown = sorted(set(layer) - set(LAYER) - {"wave"})
    if unknown:
        raise Wrong(f"A layer has no '{unknown[0]}'. It can have: wave, {', '.join(LAYER)}.")
    kind = layer.get("wave", "sine")
    if kind not in WAVES:
        raise Wrong(f"There is no wave '{kind}'. There are: {', '.join(WAVES)}.")
    seconds = length(layer) or seconds
    has_pitch = "pitch" in layer or kind != "noise"
    pitch = curve(points(layer.get("pitch", 440.0), seconds, "pitch"), True)
    loud = curve(points(1.0 if layer.get("loud") is None else layer["loud"], seconds, "loud"))
    amount, drive, duty = (points(layer.get(name, LAYER[name]), seconds, name)[0][1] for name in ("amount", "drive", "duty"))
    duty = min(max(duty, 0.02), 0.98)
    filters = [(name, curve(points(layer[name], seconds, name), True)) for name in ("high_pass", "band_pass", "low_pass") if layer.get(name) is not None]
    sharp = max(points(layer.get("sharp", 0.7), seconds, "sharp")[0][1], 0.1)
    ratio, index = 0.0, curve([(0.0, 0.0)])
    if layer.get("fm") is not None:
        if not isinstance(layer["fm"], (list, tuple)) or len(layer["fm"]) != 2:
            raise Wrong("'fm' has to be [ratio, depth]: how often the pitch of the wave that shakes this one, and how much. The depth can be a list over time.")
        ratio, index = points(layer["fm"][0], seconds, "fm")[0][1], curve(points(layer["fm"][1], seconds, "fm"))
    shake, depth = (0.0, 0.0) if layer.get("vibrato") is None else (v for _, v in points(layer["vibrato"], 1.0, "vibrato")[:2])

    states = [[0.0, 0.0] for _ in filters]
    sine, tangent, uniform = math.sin, math.tan, chance.random
    turn = other = held = 0.0
    out: list[float] = []
    count = int(seconds * rate)
    volume = loud(0.0)
    for start in range(0, count, _BLOCK):
        t, size = start / rate, min(_BLOCK, count - start)
        step = min(pitch(t) * (1.0 + depth * sine(_TAU * shake * t)) / rate, 0.49)
        block: list[float] = []
        add = block.append
        if kind == "sine" and ratio:
            bend = index(t)
            for _ in range(size):
                add(sine(_TAU * turn + bend * sine(_TAU * other)))
                turn, other = (turn + step) % 1.0, (other + step * ratio) % 1.0
        elif kind == "sine":
            block = [sine(_TAU * (turn + step * i)) for i in range(size)]
            turn = (turn + step * size) % 1.0
        elif kind == "triangle":
            for _ in range(size):
                add(4.0 * abs(turn - 0.5) - 1.0)
                turn = (turn + step) % 1.0
        elif kind == "noise" and not has_pitch:
            block = [2.0 * uniform() - 1.0 for _ in range(size)]
        elif kind == "noise":  # Holds each value for a while, which sounds coarse, like the first game computers.
            for _ in range(size):
                turn += step
                if turn >= 1.0:
                    turn -= 1.0
                    held = 2.0 * uniform() - 1.0
                add(held)
        else:  # The corners of a saw and a square are rounded a little. Otherwise they give tones that don't belong there.
            for _ in range(size):
                value = 2.0 * turn - 1.0
                if turn < step:
                    x = turn / step
                    value -= x + x - x * x - 1.0
                elif turn > 1.0 - step:
                    x = (turn - 1.0) / step
                    value -= x * x + x + x + 1.0
                if kind == "square":
                    second = (turn + 1.0 - duty) % 1.0
                    lower = 2.0 * second - 1.0
                    if second < step:
                        x = second / step
                        lower -= x + x - x * x - 1.0
                    elif second > 1.0 - step:
                        x = (second - 1.0) / step
                        lower -= x * x + x + x + 1.0
                    value = lower - value + 2.0 * duty - 1.0
                add(value)
                turn = (turn + step) % 1.0
        for (name, at), state in zip(filters, states):
            g = tangent(math.pi * min(max(at(t), 10.0), rate * 0.45) / rate)
            k = 1.0 / sharp
            a1 = 1.0 / (1.0 + g * (g + k))
            a2 = g * a1
            a3 = g * a2
            one, two = state
            passed: list[float] = []
            add = passed.append
            for value in block:
                v3 = value - two
                v1 = a1 * one + a2 * v3
                v2 = two + a2 * one + a3 * v3
                one, two = 2.0 * v1 - one, 2.0 * v2 - two
                add(v2 if name == "low_pass" else v1 * k if name == "band_pass" else value - k * v1 - v2)
            state[0], state[1] = one, two
            block = passed
        if drive > 0.0:
            block = [math.tanh(value * (1.0 + drive)) for value in block]
        # Squared, because the ear hears a straight line as something that stops at once.
        before, volume = volume, loud(t + size / rate)
        slope = (volume - before) / size
        out += [value * amount * (before + slope * i) * abs(before + slope * i) for i, value in enumerate(block)]
    return out


def add_to(target: list[float], start: int, more: list[float], amount: float = 1.0) -> None:
    end = start + len(more)
    if end > len(target):
        target.extend([0.0] * (end - len(target)))
    target[start:end] = [a + b * amount for a, b in zip(target[start:end], more)] if amount != 1.0 else list(map(float.__add__, target[start:end], more))


def room(dry: list[float], amount: float, rate: int = RATE, side: int = 0) -> list[float]:
    """Walls that answer: a larger amount is a larger room. `side` makes a left and a right that differ."""
    tail = int(rate * (0.15 + 1.6 * amount))
    source = dry + [0.0] * tail
    wet = [0.0] * len(source)
    back = 0.68 + 0.24 * min(amount, 1.0)
    for size in (1557, 1617, 1491, 1422):
        size = int((size + side * 23) * rate / 44100)
        line, at, dull = [0.0] * size, 0, 0.0
        for i, value in enumerate(source):
            held = line[at]
            dull = held * 0.75 + dull * 0.25
            line[at] = value + dull * back
            at = at + 1 if at + 1 < size else 0
            wet[i] += held
    for size in (225, 556):
        size = int((size + side * 23) * rate / 44100)
        line, at = [0.0] * size, 0
        for i, value in enumerate(wet):
            held = line[at]
            line[at] = value + held * 0.5
            at = at + 1 if at + 1 < size else 0
            wet[i] = held - value * 0.5
    share = 0.12 + 0.2 * amount
    return [a + b * share for a, b in zip(source, wet)]


def make(recipe: dict[str, Any], seed: int, rate: int = RATE) -> list[float]:
    """The samples of a whole recipe, between -1 and 1."""
    unknown = sorted(set(recipe) - {"layers", "room", "level", "seconds", "loop"})
    layers = recipe.get("layers")
    if unknown or not isinstance(layers, list) or not layers or not all(isinstance(layer, dict) for layer in layers):
        raise Wrong(f"A recipe has no '{unknown[0]}'. It has: layers, and if you like room, level, seconds and loop." if unknown else "A recipe needs 'layers', a list with at least one layer, such as {\"wave\": \"sine\", \"pitch\": [300, 600]}.")
    seconds = points(recipe.get("seconds", 0.3), 1.0, "seconds")[0][1]
    walls = min(max(points(recipe.get("room", 0.0), 1.0, "room")[0][1], 0.0), 1.0)
    if not 0.0 < seconds <= 120.0 or any(length(layer) > 120.0 for layer in layers):
        raise Wrong("A sound takes more than 0 and at most 120 seconds.")
    # A loop is made longer than it is. What is too much fades over its beginning, so that nobody hears where it begins.
    has_noise = any(layer.get("wave") == "noise" for layer in layers)
    seam = min(seconds / 3, 0.5 if has_noise else 0.02) if recipe.get("loop") else 0.0
    out: list[float] = []
    for number, layer in enumerate(layers):
        after = max(points(layer.get("after", 0.0), 1.0, "after")[0][1], 0.0)
        add_to(out, int(after * rate), render_layer(layer, seconds + seam, random.Random(f"{seed}/{number}"), rate))
    if walls:
        out = room(out, walls, rate)
    if recipe.get("loop"):
        size, over = int(seconds * rate), int(seam * rate)
        out += [0.0] * (size + over - len(out))
        for i in range(over):
            part = i / over
            rise, fall = (math.sqrt(part), math.sqrt(1.0 - part)) if has_noise else (part, 1.0 - part)
            out[i] = out[i] * rise + out[size + i] * fall
        out = out[:size]
    else:
        last = min(len(out), int(0.004 * rate))
        for i in range(last):
            out[-1 - i] *= i / last
    return louder(out, min(max(points(recipe.get("level", 0.5), 1.0, "level")[0][1], 0.01), 1.0))


def louder(samples: list[float], peak: float) -> list[float]:
    most = max(map(abs, samples), default=0.0)
    if most < 1e-6:
        raise Wrong("This recipe is silent.")
    return [value * peak / most for value in samples]


def write(path: Path, sides: list[list[float]], rate: int, loop: bool) -> None:
    """A .wav file. Godot repeats it by itself when the file says that it is a loop."""
    if loop:  # Godot also plays the value at the end of a loop, on its way back to the first. So the first stands there again.
        sides = [side + side[:1] for side in sides]
    whole = array("h", bytes(2 * len(sides) * len(sides[0])))
    for number, side in enumerate(sides):
        whole[number::len(sides)] = array("h", [int(max(-1.0, min(1.0, value)) * 32767) for value in side])
    if sys.byteorder == "big":
        whole.byteswap()
    data = whole.tobytes()
    chunks = [(b"fmt ", struct.pack("<HHIIHH", 1, len(sides), rate, rate * 2 * len(sides), 2 * len(sides), 16)), (b"data", data)]
    if loop:
        chunks.append((b"smpl", struct.pack("<15I", 0, 0, 1000000000 // rate, 60, 0, 0, 0, 1, 0, 0, 0, 0, len(sides[0]) - 1, 0, 0)))
    body = b"WAVE" + b"".join(name + struct.pack("<I", len(chunk)) + chunk + b"\0" * (len(chunk) % 2) for name, chunk in chunks)
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"RIFF" + struct.pack("<I", len(body)) + body)


def read(path: Path) -> tuple[list[float], int]:
    """The samples of a .wav file with all channels in one, and how many there are in a second."""
    with wave.open(str(path), "rb") as file:
        channels, width, rate, count = file.getnchannels(), file.getsampwidth(), file.getframerate(), file.getnframes()
        data = file.readframes(count)
    if width == 1:
        whole = [(byte - 128) / 128 for byte in data]
    elif width == 3:
        whole = [int.from_bytes(data[i:i + 3], "little", signed=True) / 8388608 for i in range(0, len(data) - 2, 3)]
    else:
        values = array("h" if width == 2 else "i", data[:len(data) // width * width])
        if sys.byteorder == "big":
            values.byteswap()
        whole = [value / (32768 if width == 2 else 2147483648) for value in values]
    return whole if channels == 1 else [sum(whole[i:i + channels]) / channels for i in range(0, len(whole) - channels + 1, channels)], rate
