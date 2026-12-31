"""Writes a piece of music that goes round without a seam, from a mood and a number. No recordings, and nobody's song."""

from __future__ import annotations

import random
from typing import Any, NamedTuple

from . import hearing, synth

RATE, LOUDNESS = 32000, -20.0
SCALES = {"major": (0, 2, 4, 5, 7, 9, 11), "minor": (0, 2, 3, 5, 7, 8, 10), "dorian": (0, 2, 3, 5, 7, 9, 10), "mixolydian": (0, 2, 4, 5, 7, 9, 10), "phrygian": (0, 1, 3, 5, 7, 8, 10)}


class Mood(NamedTuple):
    what: str
    tempo: tuple[int, int]
    scale: str
    chords: tuple[tuple[int, ...], ...]  # Steps of the scale, one for each bar.
    base: tuple[tuple[str, str], ...]  # A way to play, and with what.
    lead: str
    drums: str
    room: float
    busy: float  # How many notes a tune has.


MOODS = {
    "calm": Mood("a village, a menu, building something", (70, 82), "major", ((0, 4, 5, 3), (0, 2, 3, 4), (3, 0, 4, 5)), (("hold", "pad"), ("ripple", "piano"), ("low", "bass")), "bell", "", 0.6, 0.35),
    "happy": Mood("a sunny level, a puzzle, winning", (114, 126), "major", ((0, 3, 4, 0), (0, 5, 3, 4), (0, 4, 3, 4)), (("offbeat", "pluck"), ("bounce", "bass"), ("hold", "pad")), "whistle", "light", 0.25, 0.75),
    "sad": Mood("a loss, an ending, rain", (62, 72), "minor", ((0, 5, 2, 6), (0, 3, 5, 4), (5, 6, 0, 0)), (("ripple", "piano"), ("hold", "strings"), ("low", "bass")), "piano", "", 0.7, 0.4),
    "tense": Mood("sneaking, a trap, little time", (88, 98), "phrygian", ((0, 0, 1, 0), (0, 5, 1, 0), (0, 0, 3, 1)), (("pulse", "bass"), ("hold", "strings")), "bell", "ticking", 0.5, 0.25),
    "battle": Mood("a fight, a boss, a chase", (138, 152), "minor", ((0, 5, 2, 6), (0, 0, 5, 6), (0, 3, 5, 4)), (("drive", "growl"), ("stab", "brass"), ("hold", "strings")), "brass", "full", 0.25, 0.7),
    "mystery": Mood("a cave, ruins, space", (70, 84), "dorian", ((0, 3, 0, 6), (0, 1, 3, 0), (0, 6, 3, 3)), (("hold", "pad"), ("sparkle", "bell"), ("low", "bass")), "whistle", "", 0.85, 0.3),
    "adventure": Mood("a journey, a wide world", (100, 112), "mixolydian", ((0, 6, 3, 0), (0, 4, 6, 3), (0, 3, 6, 4)), (("hold", "strings"), ("bounce", "bass"), ("ripple", "pluck")), "brass", "march", 0.45, 0.6),
    "retro": Mood("a game for an old computer", (132, 146), "minor", ((0, 5, 6, 0), (0, 3, 6, 2), (0, 5, 3, 4)), (("arpeggio", "chip"), ("drive", "round")), "chip", "chip", 0.0, 0.8),
}
_STEREO = {"piano": -0.25, "pluck": 0.3, "bell": 0.35, "chip": -0.2, "brass": 0.15, "whistle": 0.1, "hat": 0.3, "open": 0.3, "tick": -0.35, "snare": -0.05, "strings": -0.1}
_ECHO = {"bass": 0.0, "growl": 0.0, "round": 0.0, "kick": 0.05, "hat": 0.2, "snare": 0.4}  # How much of it goes into the room. The rest: all.


def _layers(sound: str, pitch: float, seconds: float) -> list[dict[str, Any]]:
    """An instrument: the layers of one note."""
    def shape(attack: float, held: float, release: float) -> list[list[float]]:
        return [[0.0, 0.0], [attack, 1.0], [max(seconds, attack + 0.01), held], [max(seconds, attack + 0.01) + release, 0.0]]

    def struck(ring: float) -> list[list[float]]:
        return [[0.0, 0.0], [0.004, 1.0], [ring * 0.25, 0.55], [ring, 0.0]]

    low = max(pitch, 40.0)
    return {
        "pad": lambda: [{"wave": "saw", "pitch": pitch * bend, "low_pass": [[0.0, 500.0], [seconds / 2, 1100.0], [seconds + 0.8, 500.0]], "loud": shape(0.35, 0.9, 0.8), "amount": 0.30} for bend in (0.997, 1.003)] + [{"wave": "sine", "pitch": pitch, "loud": shape(0.3, 0.9, 0.8), "amount": 0.35}],
        "strings": lambda: [{"wave": "saw", "pitch": pitch * bend, "low_pass": 2300.0, "vibrato": [5.2, 0.004], "loud": shape(0.18, 0.95, 0.5), "amount": 0.26} for bend in (0.996, 1.0, 1.005)],
        "piano": lambda: [{"wave": "sine", "pitch": pitch, "fm": [1.0, [[0.0, 1.4], [0.5, 0.3], [2.0, 0.0]]], "loud": struck(2.0)}, {"wave": "sine", "pitch": pitch * 2.001, "loud": struck(0.9), "amount": 0.25}, {"wave": "noise", "band_pass": 1800.0, "loud": [[0.0, 0.5], [0.012, 0.0]], "amount": 0.3}],
        "pluck": lambda: [{"wave": "saw", "pitch": pitch, "low_pass": [[0.0, 4200.0], [0.25, 700.0]], "loud": struck(0.55), "amount": 0.6}, {"wave": "triangle", "pitch": pitch, "loud": struck(0.7), "amount": 0.6}],
        "bell": lambda: [{"wave": "sine", "pitch": pitch, "fm": [3.5, [[0.0, 1.3], [0.6, 0.0]]], "loud": struck(2.2), "amount": 0.8}, {"wave": "sine", "pitch": pitch * 2.0, "loud": struck(1.2), "amount": 0.25}],
        "whistle": lambda: [{"wave": "triangle", "pitch": pitch, "vibrato": [5.6, 0.006], "loud": shape(0.03, 0.8, 0.12), "amount": 0.9}, {"wave": "noise", "band_pass": min(pitch * 2, 9000.0), "sharp": 6.0, "loud": shape(0.03, 0.5, 0.08), "amount": 0.25}],
        "brass": lambda: [{"wave": "saw", "pitch": pitch * bend, "low_pass": [[0.0, 700.0], [0.07, 3200.0], [max(seconds, 0.1), 1700.0]], "vibrato": [5.4, 0.004], "loud": shape(0.03, 0.8, 0.12), "amount": 0.4} for bend in (0.998, 1.002)],
        "chip": lambda: [{"wave": "square", "duty": 0.25, "pitch": pitch, "loud": shape(0.002, 0.7, 0.02), "amount": 0.55}],
        "round": lambda: [{"wave": "triangle", "pitch": low, "loud": shape(0.002, 0.9, 0.02)}],
        "bass": lambda: [{"wave": "sine", "pitch": low, "loud": shape(0.01, 0.8, 0.12)}, {"wave": "triangle", "pitch": low * 2, "low_pass": 900.0, "loud": shape(0.01, 0.6, 0.1), "amount": 0.35}],
        "growl": lambda: [{"wave": "saw", "pitch": low, "low_pass": [[0.0, 1500.0], [0.12, 500.0]], "sharp": 1.2, "drive": 1.0, "loud": shape(0.004, 0.8, 0.04), "amount": 0.6}, {"wave": "sine", "pitch": low, "loud": shape(0.004, 0.9, 0.05), "amount": 0.7}],
        "kick": lambda: [{"wave": "sine", "pitch": [[0.0, 170.0], [0.05, 62.0], [0.2, 44.0]], "loud": [[0.0, 0.0], [0.002, 1.0], [0.24, 0.0]], "drive": 1.0}, {"wave": "noise", "low_pass": 3500.0, "loud": [[0.0, 0.7], [0.012, 0.0]], "amount": 0.4}],
        "snare": lambda: [{"wave": "noise", "band_pass": 2400.0, "sharp": 0.6, "loud": [[0.0, 1.0], [0.05, 0.6], [0.17, 0.0]]}, {"wave": "sine", "pitch": [[0.0, 240.0], [0.06, 170.0]], "loud": [[0.0, 1.0], [0.1, 0.0]], "amount": 0.6}],
        "hat": lambda: [{"wave": "noise", "high_pass": 7500.0, "loud": [[0.0, 1.0], [0.045, 0.0]], "amount": 0.7}],
        "open": lambda: [{"wave": "noise", "high_pass": 6500.0, "loud": [[0.0, 1.0], [0.05, 0.6], [0.24, 0.0]], "amount": 0.6}],
        "tick": lambda: [{"wave": "sine", "pitch": 2100.0, "loud": [[0.0, 1.0], [0.02, 0.0]], "amount": 0.5}],
        "boom": lambda: [{"wave": "sine", "pitch": [[0.0, 95.0], [0.5, 38.0]], "loud": [[0.0, 0.0], [0.004, 1.0], [0.9, 0.0]], "drive": 1.0}, {"wave": "noise", "low_pass": 500.0, "loud": [[0.0, 0.8], [0.4, 0.0]], "amount": 0.5}],
        "crunch": lambda: [{"wave": "noise", "pitch": 5200.0, "loud": [[0.0, 0.9], [0.09, 0.0]], "amount": 0.6}],
    }[sound]()


class Note(NamedTuple):
    part: str  # base, lead or drums
    sound: str
    beat: float
    beats: float
    pitch: int  # As MIDI counts: 60 is the C in the middle, and 0 means that the sound has no pitch.
    loud: float


def compose(mood: str, seconds: float, seed: int, tempo: int = 0) -> tuple[list[Note], int, int, str]:
    """The notes, how many beats there are, how many in a minute, and the key."""
    m, chance = MOODS[mood], random.Random(f"{mood}/{seed}")
    tempo = tempo or chance.randint(*m.tempo)
    bars = max(4, round(seconds * tempo / 60 / 16) * 4)  # Whole sentences of four bars.
    scale, root = SCALES[m.scale], chance.randint(48, 57)
    first, second = chance.sample(m.chords, 2)

    def tone(step: int, octave: int = 0) -> int:
        return root + 12 * (octave + step // 7) + scale[step % 7]

    notes: list[Note] = []
    sentences = [_sentence(chance, m.busy) for _ in range(2)]
    for bar in range(bars):
        part, of = bar // 4, max(bars // 4, 1)
        middle = of >= 4 and part % 4 == 2  # The third sentence of four has other chords and another tune.
        chord = (second if middle else first)[bar % 4]
        fresh = bar % 16 < 4 and of >= 4 and m.drums != "full"  # A longer piece begins with less.
        for number, (way, sound) in enumerate(m.base):
            if fresh and number == len(m.base) - 1 and len(m.base) > 2:
                continue
            notes += [n._replace(beat=n.beat + bar * 4) for n in _accompany(way, sound, chord, tone, chance)]
        if not (fresh and m.busy < 0.5) and not (mood == "tense" and bar % 4 < 2):
            notes += [n._replace(beat=n.beat + bar * 4) for n in _tune(m.lead, sentences[middle][bar % 4], chord, tone, bar % 4 == 3, 1 if middle else 0)]
        if m.drums and not fresh:
            notes += [n._replace(beat=n.beat + bar * 4) for n in _drum(m.drums, bar, chance)]
    names = ("C", "C sharp", "D", "E flat", "E", "F", "F sharp", "G", "A flat", "A", "B flat", "B")
    return notes, bars * 4, tempo, f"{names[root % 12]} {m.scale}"


def _accompany(way: str, sound: str, chord: int, tone: Any, chance: random.Random) -> list[Note]:
    three = [tone(chord + i) for i in (0, 2, 4)]
    while three[0] > 57:  # Chords that lie close together sound calmer than ones that jump.
        three = [three[-1] - 12, *three[:-1]]
    low = tone(chord, -1)
    low -= 12 if low > 50 else 0

    def add(beat: float, beats: float, pitch: int, loud: float) -> Note:
        return Note("base", sound, beat, beats, pitch, loud)

    if way == "hold":
        return [add(0, 4, pitch, 0.30) for pitch in (*three, tone(chord + 6))[:4 if sound == "pad" else 3]]
    if way == "low":
        return [add(0, 3.5, low, 0.75)] + ([add(3.5, 0.5, low + 7, 0.5)] if chance.random() < 0.3 else [])
    if way == "bounce":
        return [add(0, 0.9, low, 0.8), add(1.5, 0.4, low, 0.55), add(2, 0.9, low + 7, 0.7), add(3.5, 0.4, low + (12 if chance.random() < 0.5 else 7), 0.5)]
    if way == "drive":
        return [add(i / 2, 0.42, low + (12 if i in (3, 6) else 0), 0.8 if i % 2 == 0 else 0.6) for i in range(8)]
    if way == "pulse":
        return [add(i / 2, 0.3, low + (1 if i == 7 else 0), (0.75, 0.35, 0.5, 0.35)[i % 4]) for i in range(8)]
    if way == "offbeat":
        return [add(beat, 0.4, pitch + 12, 0.33) for beat in (0.5, 1.5, 2.5, 3.5) for pitch in three]
    if way == "stab":
        return [add(beat, 0.35, pitch, 0.36) for beat in (0, 1.5, 3) for pitch in (three[0], three[0] + 7, three[0] + 12)]
    wide = [three[0], three[1], three[2], three[0] + 12, three[1] + 12, three[2] + 12]
    if way == "ripple":
        return [add(i / 2, 1.0, wide[at], 0.42 if i % 4 == 0 else 0.3) for i, at in enumerate((0, 2, 3, 4, 5, 4, 3, 2))]
    if way == "sparkle":
        return [add(i / 2, 1.0, chance.choice(wide) + 12, chance.uniform(0.15, 0.35)) for i in range(8) if chance.random() < 0.4]
    return [add(i / 4, 0.22, wide[i % 4] + 12, 0.32) for i in range(16)]  # arpeggio


def _sentence(chance: random.Random, busy: float) -> list[list[tuple[float, float, int]]]:
    """Four bars of a tune, as (beat, beats, step away from the chord). The second answers the first, the last comes to rest."""
    def bar() -> list[tuple[float, float, int]]:
        many = ((1, 0.5, 0.5, 1, 1), (0.5, 0.5, 1, 0.5, 0.5, 1), (1.5, 0.5, 1, 1), (0.75, 0.75, 0.5, 1, 1))
        few = ((2, 2), (3, 1), (2, 1, 1), (1.5, 2.5))
        rhythm = chance.choice(many if chance.random() < busy else few)
        found, beat, step = [], 0.0, chance.choice((0, 2, 4))
        for beats in rhythm:
            if beat in (0.0, 2.0):  # On the heavy beats a tone of the chord, and in between one close by.
                step = min((0, 2, 4, 7), key=lambda s: abs(s - step - chance.choice((-1, 0, 1, 2))))
            else:
                step = max(-2, min(8, step + chance.choice((-1, 1, 1, -1, 2, -2))))
            found.append((beat, beats, step))
            beat += beats
        return found

    first, other = bar(), bar()
    answer = first[:-1] + [(first[-1][0], first[-1][1], first[-1][2] + chance.choice((-1, 1)))]
    return [first, answer, other, [(0.0, 1.0, 2), (1.0, 3.0, 0)]]


def _tune(sound: str, bar: list[tuple[float, float, int]], chord: int, tone: Any, rests: bool, higher: int) -> list[Note]:
    return [Note("lead", sound, beat, beats * (0.95 if rests else 0.85), tone(chord + step, 1) + (12 if higher and tone(chord + step, 1) < 66 else 0), 0.5 if beat in (0.0, 2.0) else 0.42) for beat, beats, step in bar]


def _drum(way: str, bar: int, chance: random.Random) -> list[Note]:
    ends = bar % 4 == 3
    patterns: dict[str, list[tuple[str, list[float], float]]] = {
        "light": [("kick", [0, 2, 2.5] if bar % 2 else [0, 2], 0.7), ("snare", [1, 3], 0.4), ("hat", [i / 2 for i in range(8)], 0.22)],
        "full": [("kick", [0, 0.75, 2, 2.75] if bar % 2 else [0, 1.5, 2], 0.9), ("snare", [1, 3], 0.65), ("hat", [i / 4 for i in range(16)], 0.2), ("open", [3.5], 0.25)],
        "march": [("boom", [0, 2.5], 0.6), ("snare", [1, 1.75, 2, 3, 3.5, 3.75], 0.24)],
        "ticking": [("tick", [i / 2 for i in range(8)], 0.22), ("boom", [0] if bar % 2 == 0 else [0, 3.5], 0.65)],
        "chip": [("kick", [0, 2], 0.7), ("crunch", [1, 3], 0.4), ("hat", [i / 2 for i in range(8)], 0.22)],
    }
    found = [Note("drums", sound, beat, 0.25, 0, loud * chance.uniform(0.85, 1.0)) for sound, beats, loud in patterns[way] for beat in beats]
    if ends and way in ("light", "full", "chip"):
        found += [Note("drums", "crunch" if way == "chip" else "snare", 3 + i / 4, 0.25, 0, 0.25 + i * 0.1) for i in range(4)]
    return found


def play(notes: list[Note], beats: int, tempo: int, walls: float, seed: int) -> list[list[float]]:
    """The left and the right side. What rings on after the end goes on in the beginning."""
    each = 60 / tempo
    size = round(beats * each * RATE)
    sides: list[list[float]] = [[0.0] * size, [0.0] * size]
    sent = [0.0] * size
    known: dict[tuple[str, int, float], list[float]] = {}
    for note in notes:
        key = note.sound, note.pitch, note.beats
        if key not in known:
            made: list[float] = []
            for number, layer in enumerate(_layers(note.sound, 440.0 * 2 ** ((note.pitch - 69) / 12), note.beats * each)):
                synth.add_to(made, 0, synth.render_layer(layer, 1.0, random.Random(f"{seed}/{key}/{number}"), RATE))
            known[key] = made
        at, away = round(note.beat * each * RATE), _STEREO.get(note.sound, 0.0)
        for side, gain in zip(sides, (1.0 - max(away, 0.0), 1.0 + min(away, 0.0))):
            synth.add_to(side, at, known[key], note.loud * gain)
        if walls and _ECHO.get(note.sound, 1.0):
            synth.add_to(sent, at, known[key], note.loud * _ECHO.get(note.sound, 1.0))
    done = []
    for number, side in enumerate(sides):
        if walls:
            synth.add_to(side, 0, [a - b for a, b in zip(synth.room(sent, walls, RATE, number), sent + [0.0] * RATE * 2)])
        while len(side) > size:
            rest = side[size:]
            side = side[:size]
            synth.add_to(side, 0, rest)
        done.append(side)
    return done


def finish(parts: list[list[list[float]]]) -> list[list[list[float]]]:
    """All parts as much louder as the whole needs, so that they still fit together. Quieter than most effects."""
    whole = [[sum(values) for values in zip(*(part[side] for part in parts))] for side in (0, 1)]
    gain = 10 ** ((LOUDNESS - hearing.loudness([(a + b) / 2 for a, b in zip(*whole)], RATE)) / 20)
    gain = min(gain, 0.95 / max(max(map(abs, side)) for side in whole))
    return [[[v * gain for v in side] for side in part] for part in parts]
