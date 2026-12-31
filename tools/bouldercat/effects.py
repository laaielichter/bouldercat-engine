"""Recipes for the sounds that most games need. Another seed gives another sound of the same kind."""

from __future__ import annotations

import random
from typing import Any, Callable

Recipe = dict[str, Any]
KINDS: dict[str, tuple[str, Callable[[random.Random], Recipe]]] = {}


def _kind(what: str) -> Callable[[Callable[[random.Random], Recipe]], Callable[[random.Random], Recipe]]:
    def keep(make: Callable[[random.Random], Recipe]) -> Callable[[random.Random], Recipe]:
        KINDS[make.__name__.strip("_")] = (what, make)
        return make

    return keep


def recipe(kind: str, seed: int, higher: float = 1.0, longer: float = 1.0) -> Recipe:
    made = KINDS[kind][1](random.Random(f"{kind}/{seed}"))
    for layer in made["layers"]:
        for name in ("pitch", "low_pass", "high_pass", "band_pass"):
            if name in layer:
                layer[name] = _each(layer[name], lambda t, v: (t * longer, v * higher))
        for name in ("loud", "sharp"):
            if name in layer:
                layer[name] = _each(layer[name], lambda t, v: (t * longer, v))
        if "fm" in layer:
            layer["fm"] = [layer["fm"][0], _each(layer["fm"][1], lambda t, v: (t * longer, v))]
        if "after" in layer:
            layer["after"] *= longer
    if "seconds" in made:
        made["seconds"] *= longer
    return _rounded(made)


def _each(value: Any, change: Callable[[float, float], tuple[float, float]]) -> Any:
    return [list(change(t, v)) for t, v in value] if isinstance(value, list) else change(0.0, value)[1]


def _rounded(value: Any) -> Any:
    if isinstance(value, dict):
        return {k: _rounded(v) for k, v in value.items()}
    if isinstance(value, list):
        return [_rounded(v) for v in value]
    return (round(value, 3) if abs(value) < 10 else round(value)) if isinstance(value, float) else value


def _tones(wave: str, pitches: list[float], each: float, last: float, amount: float = 1.0, **more: Any) -> list[dict[str, Any]]:
    """Tones after each other. The last one rings on."""
    return [{"wave": wave, "pitch": pitch, "after": i * each, "amount": amount, "loud": [[0.0, 0.0], [0.004, 1.0], [each, 0.55], [each + 0.03, 0.0]] if i < len(pitches) - 1 else [[0.0, 0.0], [0.004, 1.0], [last, 0.0]], **more}
            for i, pitch in enumerate(pitches)]


def _up(base: float, *steps: int) -> list[float]:
    return [base * 2 ** (step / 12) for step in steps]


# --------------------------------------------------------------------------------------------------------------------------
# Moving


@_kind("the player leaves the ground")
def jump(r: random.Random) -> Recipe:
    low, seconds = r.uniform(230, 320), r.uniform(0.16, 0.22)
    way = [[0.0, low], [seconds, low * r.uniform(1.9, 2.4)]]
    return {"level": 0.5, "layers": [
        {"wave": "square", "duty": 0.3, "pitch": way, "loud": [[0.0, 0.0], [0.005, 1.0], [seconds, 0.0]], "low_pass": [[0.0, 1500.0], [seconds, 4500.0]], "amount": 0.4},
        {"wave": "sine", "pitch": way, "loud": [[0.0, 0.0], [0.005, 1.0], [seconds, 0.0]]},
        {"wave": "noise", "high_pass": 2500.0, "loud": [[0.0, 0.5], [0.04, 0.0]], "amount": 0.4}]}


@_kind("the player or something heavy comes down")
def land(r: random.Random) -> Recipe:
    return {"level": 0.6, "layers": [
        {"wave": "sine", "pitch": [[0.0, r.uniform(130, 170)], [0.12, 50.0]], "loud": [[0.0, 0.0], [0.003, 1.0], [0.17, 0.0]], "drive": 1.0},
        {"wave": "noise", "low_pass": [[0.0, r.uniform(1200, 2200)], [0.12, 300.0]], "loud": [[0.0, 0.9], [0.13, 0.0]], "amount": 0.9}]}


@_kind("one step. Make four with --count, and play one of them at random")
def step(r: random.Random) -> Recipe:
    heel, toe = r.uniform(300, 520), r.uniform(900, 1700)
    return {"level": 0.35, "layers": [
        {"wave": "noise", "band_pass": heel, "sharp": 1.2, "loud": [[0.0, 0.0], [0.004, 1.0], [0.06, 0.0]]},
        {"wave": "sine", "pitch": [[0.0, r.uniform(95, 125)], [0.05, 60.0]], "loud": [[0.0, 0.8], [0.06, 0.0]], "amount": 0.5},
        {"wave": "noise", "band_pass": toe, "sharp": 0.9, "after": r.uniform(0.035, 0.055), "loud": [[0.0, 0.0], [0.004, 0.7], [0.05, 0.0]], "amount": 0.5}]}


@_kind("something passes fast: a sword, a dodge, a dash")
def whoosh(r: random.Random) -> Recipe:
    seconds, top = r.uniform(0.25, 0.4), r.uniform(1400, 2600)
    return {"level": 0.5, "layers": [
        {"wave": "noise", "band_pass": [[0.0, 350.0], [seconds * 0.45, top], [seconds, 450.0]], "sharp": 2.2, "loud": [[0.0, 0.0], [seconds * 0.4, 1.0], [seconds, 0.0]]},
        {"wave": "noise", "high_pass": 4000.0, "loud": [[0.0, 0.0], [seconds * 0.45, 0.5], [seconds * 0.8, 0.0]], "amount": 0.3}]}


@_kind("something falls into water")
def splash(r: random.Random) -> Recipe:
    drops = [{"wave": "sine", "after": r.uniform(0.08, 0.55), "pitch": [[0.0, f := r.uniform(500, 1300)], [0.05, f * 1.9]], "loud": [[0.0, 0.0], [0.004, r.uniform(0.3, 0.6)], [0.06, 0.0]], "amount": 0.35} for _ in range(9)]
    return {"level": 0.6, "room": 0.1, "layers": [
        {"wave": "noise", "low_pass": [[0.0, 7000.0], [0.12, 2200.0], [0.6, 500.0]], "loud": [[0.0, 0.0], [0.006, 1.0], [0.12, 0.5], [0.6, 0.0]]},
        {"wave": "sine", "pitch": [[0.0, 210.0], [0.1, 90.0]], "loud": [[0.0, 0.9], [0.13, 0.0]], "amount": 0.7}, *drops]}


# --------------------------------------------------------------------------------------------------------------------------
# Getting something


@_kind("a coin or another small thing worth having")
def coin(r: random.Random) -> Recipe:
    first = r.choice([880.0, 932.3, 987.8, 1046.5])
    second = first * 2 ** (r.choice([4, 5, 7]) / 12)
    bell = {"wave": "sine", "fm": [2.0, [[0.0, 1.6], [0.4, 0.0]]]}
    return {"level": 0.45, "room": 0.1, "layers": [
        {**bell, "pitch": first, "loud": [[0.0, 0.0], [0.002, 1.0], [0.07, 0.6], [0.09, 0.0]]},
        {**bell, "pitch": second, "after": 0.075, "loud": [[0.0, 0.0], [0.002, 1.0], [0.1, 0.55], [0.5, 0.0]]},
        {"wave": "square", "pitch": second, "after": 0.075, "low_pass": 5000.0, "loud": [[0.0, 0.0], [0.002, 1.0], [0.25, 0.0]], "amount": 0.18}]}


@_kind("a thing is picked up")
def pickup(r: random.Random) -> Recipe:
    return {"level": 0.45, "layers": _tones("triangle", _up(r.uniform(420, 600), 0, r.choice([4, 5]), r.choice([7, 9])), 0.05, 0.16)
            + [{"wave": "noise", "high_pass": 3500.0, "loud": [[0.0, 0.5], [0.03, 0.0]], "amount": 0.25}]}


@_kind("the player gets stronger, or a level goes up")
def power_up(r: random.Random) -> Recipe:
    tones = _up(r.uniform(260, 350), 0, 4, 7, 12, 16, 19, 24)
    return {"level": 0.5, "room": 0.25, "layers": _tones("square", tones, 0.065, 0.45, 0.35, low_pass=4500.0, vibrato=[7.0, 0.012]) + _tones("triangle", tones, 0.065, 0.55)
            + [{"wave": "noise", "band_pass": [[0.0, 900.0], [0.5, 7000.0]], "sharp": 1.5, "loud": [[0.0, 0.0], [0.42, 0.6], [0.6, 0.0]], "amount": 0.3}]}


@_kind("a chest opens, or a secret is found")
def secret(r: random.Random) -> Recipe:
    tones = _up(r.uniform(500, 620), 0, 3, 6, 9, 12, 15, 18, 21)
    return {"level": 0.45, "room": 0.5, "layers": _tones("sine", tones, 0.075, 0.9, fm=[3.0, [[0.0, 1.0], [0.4, 0.0]]])}


@_kind("magic: many small bells")
def magic(r: random.Random) -> Recipe:
    scale = _up(r.uniform(560, 760), 0, 2, 4, 7, 9, 12, 14, 16, 19, 21, 24)
    return {"level": 0.45, "room": 0.7, "layers": [
        {"wave": "sine", "fm": [3.5, [[0.0, 1.2], [0.3, 0.0]]], "pitch": r.choice(scale[i // 2:i // 2 + 5]), "after": i * 0.055 + r.uniform(0.0, 0.02), "loud": [[0.0, 0.0], [0.003, r.uniform(0.6, 1.0)], [0.5, 0.0]]} for i in range(11)]
        + [{"wave": "noise", "band_pass": [[0.0, 2000.0], [0.7, 8000.0]], "sharp": 2.0, "loud": [[0.0, 0.0], [0.3, 0.6], [0.8, 0.0]], "amount": 0.35}]}


# --------------------------------------------------------------------------------------------------------------------------
# Menus


@_kind("a button is pressed")
def click(r: random.Random) -> Recipe:
    high = r.uniform(1100, 1700)
    return {"level": 0.35, "layers": [
        {"wave": "sine", "pitch": [[0.0, high], [0.03, high * 0.6]], "loud": [[0.0, 0.0], [0.001, 1.0], [0.045, 0.0]]},
        {"wave": "noise", "high_pass": 3000.0, "loud": [[0.0, 0.8], [0.01, 0.0]], "amount": 0.5}]}


@_kind("another button has the focus. Quieter than a click")
def hover(r: random.Random) -> Recipe:
    return {"level": 0.2, "layers": [{"wave": "sine", "pitch": r.uniform(700, 1000), "loud": [[0.0, 0.0], [0.003, 1.0], [0.04, 0.0]]}]}


@_kind("yes, done, saved")
def confirm(r: random.Random) -> Recipe:
    return {"level": 0.4, "room": 0.1, "layers": _tones("triangle", _up(r.uniform(480, 620), 0, r.choice([5, 7])), 0.08, 0.28)}


@_kind("back, closed, cancelled")
def back(r: random.Random) -> Recipe:
    return {"level": 0.35, "layers": _tones("triangle", _up(r.uniform(500, 640), 0, r.choice([-5, -7])), 0.06, 0.14)}


@_kind("that isn't possible")
def error(r: random.Random) -> Recipe:
    low = r.uniform(150, 200)
    return {"level": 0.45, "layers": _tones("square", [low, low * 0.944], 0.12, 0.2, low_pass=1400.0) + _tones("square", [low * 1.06, low], 0.12, 0.2, 0.6, low_pass=1400.0)}


# --------------------------------------------------------------------------------------------------------------------------
# Fighting


@_kind("a gun of the future")
def laser(r: random.Random) -> Recipe:
    high, seconds = r.uniform(1300, 2400), r.uniform(0.16, 0.28)
    way = [[0.0, high], [seconds, high * r.uniform(0.08, 0.16)]]
    return {"level": 0.5, "layers": [
        {"wave": "saw", "pitch": way, "low_pass": [[0.0, 7000.0], [seconds, 900.0]], "sharp": 2.5, "loud": [[0.0, 0.0], [0.002, 1.0], [seconds, 0.0]], "amount": 0.6},
        {"wave": "sine", "pitch": way, "loud": [[0.0, 0.0], [0.002, 1.0], [seconds, 0.0]]},
        {"wave": "noise", "high_pass": 3000.0, "loud": [[0.0, 1.0], [0.02, 0.0]], "amount": 0.4}]}


@_kind("a gun with powder")
def shot(r: random.Random) -> Recipe:
    body = r.uniform(130, 190)
    return {"level": 0.8, "room": r.uniform(0.3, 0.45), "layers": [
        {"wave": "noise", "low_pass": [[0.0, 10000.0], [0.05, 3500.0], [0.3, 600.0]], "loud": [[0.0, 1.0], [0.02, 0.75], [0.3, 0.0]], "drive": 3.0},
        {"wave": "sine", "pitch": [[0.0, body], [0.15, 42.0]], "loud": [[0.0, 1.0], [0.2, 0.0]], "drive": 2.0},
        {"wave": "noise", "high_pass": 3500.0, "loud": [[0.0, 1.0], [0.012, 0.0]], "amount": 0.8}]}


@_kind("something blows up")
def explosion(r: random.Random) -> Recipe:
    seconds = r.uniform(1.4, 2.0)
    debris = [{"wave": "noise", "after": r.uniform(0.15, seconds * 0.7), "band_pass": r.uniform(500, 2500), "sharp": 1.5, "loud": [[0.0, 0.0], [0.003, r.uniform(0.3, 0.8)], [r.uniform(0.04, 0.12), 0.0]], "amount": 0.3} for _ in range(10)]
    return {"level": 0.9, "room": 0.5, "layers": [
        {"wave": "noise", "low_pass": [[0.0, 7000.0], [0.12, 1800.0], [seconds, 110.0]], "loud": [[0.0, 0.0], [0.004, 1.0], [0.25, 0.7], [seconds, 0.0]], "drive": 3.0},
        {"wave": "sine", "pitch": [[0.0, r.uniform(85, 110)], [0.6, 30.0]], "loud": [[0.0, 0.0], [0.004, 1.0], [seconds * 0.7, 0.0]], "drive": 2.0, "amount": 0.9},
        {"wave": "noise", "pitch": [[0.0, 2400.0], [seconds * 0.6, 300.0]], "low_pass": 2500.0, "loud": [[0.0, 0.8], [seconds * 0.6, 0.0]], "amount": 0.4}, *debris]}


@_kind("something is hit")
def hit(r: random.Random) -> Recipe:
    return {"level": 0.65, "layers": [
        {"wave": "sine", "pitch": [[0.0, r.uniform(200, 280)], [0.09, 60.0]], "loud": [[0.0, 0.0], [0.002, 1.0], [0.13, 0.0]], "drive": 2.0},
        {"wave": "noise", "band_pass": [[0.0, r.uniform(1500, 2600)], [0.08, 500.0]], "sharp": 0.9, "loud": [[0.0, 1.0], [0.09, 0.0]], "drive": 1.5, "amount": 0.9},
        {"wave": "noise", "high_pass": 4000.0, "loud": [[0.0, 1.0], [0.008, 0.0]], "amount": 0.5}]}


@_kind("the player loses health")
def hurt(r: random.Random) -> Recipe:
    high, seconds = r.uniform(380, 520), r.uniform(0.2, 0.28)
    return {"level": 0.6, "layers": [
        {"wave": "saw", "pitch": [[0.0, high], [seconds, high * 0.4]], "vibrato": [30.0, 0.08], "low_pass": 2600.0, "loud": [[0.0, 0.0], [0.004, 1.0], [seconds, 0.0]], "drive": 1.0},
        {"wave": "noise", "pitch": 3500.0, "low_pass": 3000.0, "loud": [[0.0, 0.8], [0.08, 0.0]], "amount": 0.5}]}


@_kind("an enemy or the player is gone")
def death(r: random.Random) -> Recipe:
    high = r.uniform(420, 560)
    return {"level": 0.6, "room": 0.3, "layers": [
        {"wave": "square", "duty": 0.35, "pitch": [[0.0, high], [0.12, high * 0.9], [0.9, 55.0]], "vibrato": [11.0, 0.07], "low_pass": [[0.0, 3500.0], [0.9, 500.0]], "loud": [[0.0, 0.0], [0.005, 1.0], [0.6, 0.7], [0.95, 0.0]], "amount": 0.6},
        {"wave": "noise", "low_pass": [[0.0, 2500.0], [0.8, 200.0]], "loud": [[0.0, 0.5], [0.8, 0.0]], "amount": 0.5}]}


# --------------------------------------------------------------------------------------------------------------------------
# Things


@_kind("a heavy door: it creaks, then it shuts")
def door(r: random.Random) -> Recipe:
    low = r.uniform(55, 80)
    return {"level": 0.6, "room": 0.35, "layers": [
        {"wave": "saw", "pitch": [[0.0, low], [0.25, low * 1.7], [0.45, low * 1.2], [0.6, low * 2.0]], "band_pass": [[0.0, 800.0], [0.6, 1500.0]], "sharp": 5.0, "vibrato": [9.0, 0.12], "loud": [[0.0, 0.0], [0.1, 0.7], [0.5, 0.5], [0.62, 0.0]], "amount": 0.7},
        {"wave": "sine", "after": 0.68, "pitch": [[0.0, 120.0], [0.15, 45.0]], "loud": [[0.0, 0.0], [0.003, 1.0], [0.25, 0.0]], "drive": 1.5},
        {"wave": "noise", "after": 0.68, "low_pass": [[0.0, 2500.0], [0.2, 300.0]], "loud": [[0.0, 1.0], [0.22, 0.0]], "amount": 0.8}]}


@_kind("a bell of metal")
def bell(r: random.Random) -> Recipe:
    tone = r.uniform(380, 720)
    return {"level": 0.5, "room": 0.4, "layers": [
        {"wave": "sine", "pitch": tone, "fm": [1.4, [[0.0, 3.0], [1.5, 0.3], [2.5, 0.0]]], "loud": [[0.0, 0.0], [0.002, 1.0], [0.4, 0.6], [2.5, 0.0]]},
        {"wave": "sine", "pitch": tone * 2.76, "loud": [[0.0, 0.0], [0.002, 0.8], [0.9, 0.0]], "amount": 0.4},
        {"wave": "sine", "pitch": tone * 0.5, "loud": [[0.0, 0.0], [0.01, 0.7], [2.2, 0.0]], "amount": 0.5}]}


@_kind("somebody or something appears from nowhere")
def teleport(r: random.Random) -> Recipe:
    low = r.uniform(140, 220)
    return {"level": 0.5, "room": 0.5, "layers": [
        {"wave": "sine", "pitch": [[0.0, low], [0.5, low * 9.0]], "fm": [0.5, [[0.0, 5.0], [0.5, 0.5]]], "loud": [[0.0, 0.0], [0.4, 1.0], [0.55, 0.0]]},
        {"wave": "noise", "band_pass": [[0.0, 400.0], [0.5, 6000.0]], "sharp": 2.0, "loud": [[0.0, 0.0], [0.42, 0.9], [0.55, 0.0]], "amount": 0.6},
        {"wave": "sine", "after": 0.52, "pitch": low * 8.0, "fm": [2.0, [[0.0, 2.0], [0.4, 0.0]]], "loud": [[0.0, 0.0], [0.003, 0.8], [0.6, 0.0]], "amount": 0.5}]}


@_kind("the player wins")
def win(r: random.Random) -> Recipe:
    base = r.choice([261.6, 293.7, 329.6])
    layers = []
    for when, seconds, steps in ((0.0, 0.13, (0, 4, 7)), (0.15, 0.13, (0, 4, 7)), (0.3, 0.13, (0, 4, 7)), (0.45, 0.32, (5, 9, 12)), (0.78, 1.3, (7, 12, 16, 19))):
        for tone in _up(base, *steps):
            layers.append({"wave": "saw", "pitch": tone, "after": when, "low_pass": [[0.0, 900.0], [0.05, 3800.0], [seconds, 1600.0]], "loud": [[0.0, 0.0], [0.015, 1.0], [seconds * 0.7, 0.7], [seconds, 0.0]], "vibrato": [5.5, 0.006], "amount": 0.3})
    return {"level": 0.6, "room": 0.4, "layers": layers}


@_kind("the player loses")
def lose(r: random.Random) -> Recipe:
    base = r.choice([196.0, 220.0, 246.9])
    layers = []
    for when, seconds, steps in ((0.0, 0.3, (12, 7, 3)), (0.32, 0.3, (10, 5, 2)), (0.64, 0.3, (8, 3, 0)), (0.96, 1.3, (7, 2, -1))):
        for tone in _up(base, *steps):
            layers.append({"wave": "saw", "pitch": [[0.0, tone], [seconds, tone * (0.94 if seconds > 1.0 else 1.0)]], "after": when, "low_pass": [[0.0, 700.0], [0.05, 1900.0], [seconds, 600.0]], "loud": [[0.0, 0.0], [0.02, 1.0], [seconds * 0.7, 0.6], [seconds, 0.0]], "amount": 0.3})
    return {"level": 0.55, "room": 0.45, "layers": layers}


# --------------------------------------------------------------------------------------------------------------------------
# What goes on and on


@_kind("a loop: danger")
def alarm(r: random.Random) -> Recipe:
    tone = 8.0 * r.randint(70, 95)
    return {"level": 0.2, "seconds": 1.0, "loop": True, "layers": [{"wave": "square", "pitch": [[0.0, tone], [0.49, tone], [0.5, tone * 0.75], [0.99, tone * 0.75], [1.0, tone], [1.5, tone]], "low_pass": 2600.0}]}


@_kind("a loop: a motor. Change pitch_scale of the player with the speed")
def engine(r: random.Random) -> Recipe:
    turns = float(r.randint(44, 62))
    return {"level": 0.55, "seconds": 2.0, "loop": True, "layers": [
        {"wave": "saw", "pitch": turns, "low_pass": 520.0, "sharp": 1.4, "drive": 1.5},
        {"wave": "square", "duty": 0.3, "pitch": turns / 2, "low_pass": 380.0, "drive": 1.0, "amount": 0.7},
        {"wave": "saw", "pitch": turns * 2, "band_pass": 900.0, "sharp": 1.0, "amount": 0.25}]}


def _slowly(r: random.Random, seconds: float, low: float, high: float) -> list[list[float]]:
    """Goes up and down, and ends as it began."""
    values = [r.uniform(low, high) for _ in range(6)]
    return [[seconds * i / 6, value] for i, value in enumerate(values)] + [[seconds, values[0]], [seconds * 7 / 6, values[1]]]


@_kind("a loop: wind")
def wind(r: random.Random) -> Recipe:
    return {"level": 0.4, "seconds": 8.0, "loop": True, "layers": [
        {"wave": "noise", "band_pass": _slowly(r, 8.0, 280.0, 750.0), "sharp": 1.8, "loud": _slowly(r, 8.0, 0.55, 1.0)},
        {"wave": "noise", "band_pass": _slowly(r, 8.0, 900.0, 1700.0), "sharp": 6.0, "loud": _slowly(r, 8.0, 0.1, 0.6), "amount": 0.35}]}


@_kind("a loop: rain")
def rain(r: random.Random) -> Recipe:
    drops = [{"wave": "sine", "after": r.uniform(0.0, 5.8), "pitch": [[0.0, f := r.uniform(1800, 4200)], [0.02, f * 0.8]], "loud": [[0.0, 0.0], [0.002, r.uniform(0.3, 0.9)], [0.03, 0.0]], "amount": 0.16} for _ in range(70)]
    return {"level": 0.35, "seconds": 6.0, "loop": True, "layers": [
        {"wave": "noise", "high_pass": 900.0, "low_pass": 8500.0},
        {"wave": "noise", "low_pass": 420.0, "amount": 0.6}, *drops]}


@_kind("a loop: a fire")
def fire(r: random.Random) -> Recipe:
    cracks = [{"wave": "noise", "after": r.uniform(0.0, 4.8), "band_pass": r.uniform(1200, 5000), "sharp": 1.2, "loud": [[0.0, 0.0], [0.001, r.uniform(0.3, 1.0)], [r.uniform(0.008, 0.03), 0.0]], "amount": 1.4} for _ in range(45)]
    return {"level": 0.45, "seconds": 5.0, "loop": True, "layers": [
        {"wave": "noise", "low_pass": _slowly(r, 5.0, 260.0, 520.0), "loud": _slowly(r, 5.0, 0.7, 1.0)},
        {"wave": "noise", "band_pass": 1400.0, "sharp": 0.6, "loud": _slowly(r, 5.0, 0.15, 0.4), "amount": 0.5}, *cracks]}


@_kind("a loop: a stream or the sea")
def water(r: random.Random) -> Recipe:
    bubbles = [{"wave": "sine", "after": r.uniform(0.0, 5.8), "pitch": [[0.0, f := r.uniform(350, 1100)], [0.07, f * r.uniform(1.2, 1.7)]], "loud": [[0.0, 0.0], [0.01, r.uniform(0.2, 0.7)], [0.08, 0.0]], "amount": 0.2} for _ in range(60)]
    return {"level": 0.35, "seconds": 6.0, "loop": True, "layers": [
        {"wave": "noise", "band_pass": _slowly(r, 6.0, 420.0, 800.0), "sharp": 0.7, "loud": _slowly(r, 6.0, 0.6, 1.0)},
        {"wave": "noise", "band_pass": _slowly(r, 6.0, 1800.0, 2800.0), "sharp": 0.8, "loud": _slowly(r, 6.0, 0.3, 0.6), "amount": 0.5}, *bubbles]}


@_kind("a loop: a dark place")
def drone(r: random.Random) -> Recipe:
    low = float(r.randint(48, 62))
    return {"level": 0.4, "seconds": 8.0, "loop": True, "layers": [
        {"wave": "saw", "pitch": low, "low_pass": _slowly(r, 8.0, 130.0, 330.0), "sharp": 2.0},
        {"wave": "saw", "pitch": low + 0.25, "low_pass": _slowly(r, 8.0, 130.0, 330.0), "sharp": 2.0},
        {"wave": "sine", "pitch": low * 3 + 0.5, "loud": _slowly(r, 8.0, 0.0, 0.5), "amount": 0.3},
        {"wave": "noise", "band_pass": _slowly(r, 8.0, 180.0, 420.0), "sharp": 3.0, "loud": _slowly(r, 8.0, 0.2, 0.7), "amount": 0.5}]}
