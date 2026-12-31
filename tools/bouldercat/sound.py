"""Makes sounds and music for a game, and tells how the ones that it has sound."""

from __future__ import annotations

import json
import statistics
from pathlib import Path
from typing import Any

from . import effects, engine, hearing, music, project as projects, synth
from .result import Result, Stop

_LEAVE = {".godot", ".bouldercat", ".git", "addons"}


def sound(result: Result, project: Path, file: str, *, make: str, tune: str, recipe: str, seed: int, seconds: float, higher: float, count: int, tempo: int, parts: bool, given: str | None, timeout: float) -> None:
    if sum(map(bool, (make, tune, recipe))) > 1:
        raise Stop("usage", "--make, --music and --recipe each make a sound. Pass one of them.", exit_code=2)
    if not (make or tune or recipe):
        _listen(result, engine.find(given)["path"], project, file, timeout)
        return
    target = _target(project, file)
    if tune:
        _music(result, project, target, tune, seed, seconds or 40.0, tempo, parts)
    else:
        for number in range(count):
            place = target.with_name(f"{target.stem}_{number + 1}.wav") if count > 1 else target
            try:
                made, title = _recipe(make, recipe, seed + number, higher, seconds)
                samples = synth.make(made, seed + number)
            except synth.Wrong as e:
                raise Stop("bad_recipe", str(e), "'./bouldercat docs sound recipe' shows what a recipe can have.", 2) from None
            synth.write(place, [samples], synth.RATE, bool(made.get("loop")))
            _tell(result, project, place, samples, synth.RATE, bool(made.get("loop")), title=title)
            if count == 1:
                text = json.dumps(made)
                if len(text) < 4000:  # In one line, to change and give back. Rain has a layer for every drop.
                    result.data["recipe"] = text
    result.next.append("./bouldercat docs play a sound")


def _target(project: Path, file: str) -> Path:
    if not file:
        raise Stop("usage", "Which file should the sound go into?", "For example: ./bouldercat sound my_game sounds/jump.wav --make jump", 2)
    target = (project / file.removeprefix("res://")).resolve()
    if project not in target.parents:
        raise Stop("outside_project", f"{file} is outside the project.", exit_code=2)
    if target.suffix != ".wav":
        raise Stop("usage", f"Only .wav files can be made, not '{target.name}'.", "In the game it gets about five times as small by itself.", 2)
    return target


def _recipe(kind: str, given: str, seed: int, higher: float, seconds: float) -> tuple[dict[str, Any], str]:
    if given:
        text = given
        if not given.lstrip().startswith("{"):
            try:
                text = Path(given).expanduser().read_text(encoding="utf-8")
            except OSError as e:
                raise synth.Wrong(f"The recipe is neither JSON nor a file that can be read: {e}") from None
        try:
            made = json.loads(text)
        except ValueError as e:
            raise synth.Wrong(f"The recipe is no JSON: {e}") from None
        if not isinstance(made, dict):
            raise synth.Wrong("A recipe is a JSON object with 'layers'.")
        return made, "recipe"
    if kind not in effects.KINDS:
        raise Stop("sound_unknown", f"There is no sound '{kind}'.", f"There are: {', '.join(effects.KINDS)}. Or write a --recipe.", 2)
    made = effects.recipe(kind, seed, higher)
    if seconds:
        made = effects.recipe(kind, seed, higher, seconds / (made.get("seconds") or max(layer.get("after", 0.0) + synth.length(layer) for layer in made["layers"])))
    return made, kind


def _music(result: Result, project: Path, target: Path, mood: str, seed: int, seconds: float, tempo: int, parts: bool) -> None:
    if mood not in music.MOODS:
        raise Stop("sound_unknown", f"There is no music '{mood}'.", f"There is: {', '.join(music.MOODS)}.", 2)
    if not 5.0 <= seconds <= 180.0 or tempo and not 40 <= tempo <= 240:
        raise Stop("usage", "Music takes 5 to 180 seconds, with 40 to 240 beats in a minute.", exit_code=2)
    notes, beats, speed, key = music.compose(mood, seconds, seed, tempo)
    names = [name for name in ("base", "lead", "drums") if any(note.part == name for note in notes)] if parts else [""]
    sides = music.finish([music.play([n for n in notes if name in ("", n.part)], beats, speed, music.MOODS[mood].room, seed) for name in names])
    for name, made in zip(names, sides):
        place = target.with_name(f"{target.stem}_{name}.wav") if name else target
        synth.write(place, made, music.RATE, True)
        _tell(result, project, place, [(a + b) / 2 for a, b in zip(*made)], music.RATE, True, title=f"{mood}, {name}" if name else mood)
    result.data.update({"tempo": speed, "beats": beats, "key": key})


def _tell(result: Result, project: Path, file: Path, samples: list[float], rate: int, loop: bool, goes_on: list[float] | None = None, title: str = "") -> None:
    name = f"res://{file.relative_to(project).as_posix()}"
    about = hearing.describe(samples, rate, loop)
    result.data.setdefault("sounds", []).append({"file": name, **({"made": title} if title else {}), **about})
    for code, message, hint in hearing.doubts(samples, rate, about, goes_on):
        result.problem(code, message, file=name, hint=hint, severity="warning")


def _listen(result: Result, path: str, project: Path, file: str, timeout: float) -> None:
    if file:
        target = (project / file.removeprefix("res://")).resolve()
        if project not in target.parents or not target.is_file():
            raise Stop("sound_not_found", f"There is no {file} in the project.", "Without a file, all sounds of the project are listed. With --make a sound is made.", 2)
        files = [target]
    else:
        files = sorted(p for p in project.rglob("*") if p.suffix.lower() in hearing.KINDS and not _LEAVE & set(p.relative_to(project).parts))
        result.data.update({"can_make": {name: what for name, (what, _) in effects.KINDS.items()}, "can_play": {name: mood.what for name, mood in music.MOODS.items()}, "sounds": []})
    if not files:
        result.next.append(f'./bouldercat sound "{project}" sounds/jump.wav --make jump')
        return
    projects.ensure_imported(path, project, timeout)
    names = [f"res://{p.relative_to(project).as_posix()}" for p in files]
    heard = hearing.through_engine(result, path, project, names, timeout)
    for name, place in zip(names, files):
        if name in heard:
            _tell(result, project, place, *heard[name])
        else:
            result.problem("sound_not_read", "The engine can't play this file.", file=name, hint="Is it really a sound, and not an empty or damaged file?")
    short = [s["loudness"] for s in result.data["sounds"] if s["seconds"] < 5 and "loudness" in s]
    if len(short) > 2:
        middle = statistics.median(short)
        for s in result.data["sounds"]:
            if s["seconds"] < 5 and s.get("loudness", middle) > middle + 10:
                result.problem("sound_loud", f"It is {s['loudness'] - middle:.0f} dB louder than the middle one of the short sounds.", file=s["file"], hint="Is it that important? Otherwise lower volume_db of its player.", severity="warning")
    if not file:  # In a list only what counts.
        result.data["sounds"] = [{k: s[k] for k in ("file", "seconds", "sounds", "loudness", "loop") if k in s} for s in result.data["sounds"]]
