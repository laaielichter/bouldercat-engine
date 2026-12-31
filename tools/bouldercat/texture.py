"""Makes materials for a game: pictures of brick, grass, metal and more that go on without a seam, and what the engine needs to
use them. The pictures are painted by runtime/paint.gd."""

from __future__ import annotations

import colorsys
import copy
import json
import math
import re
import shutil
import subprocess
from pathlib import Path
from typing import Any

from . import engine, materials, project as projects
from .result import REPO, Result, Stop, TemporaryFolder

SIZES = (64, 128, 256, 512, 1024, 2048)
_ENDINGS = {"color": "", "normal": "_normal", "surface": "_surface", "glow": "_glow"}
_COLOR = re.compile(r"#[0-9a-fA-F]{6}")
_NUMBER, _PAIR, _CELLS, _COUNT, _YES, _COLORS, _ONE_COLOR = "a number", "a number or [least, most]", "a whole number or [across, down], from 1 to 256", "a whole number from 1 to 20000", "true or false", 'a list of colors such as "#8a4b32"', 'a color such as "#8a4b32"'
_ANY = {"shape": "", "colors": _COLORS, "contrast": _NUMBER, "vary": _NUMBER, "shade": _NUMBER, "raise": _NUMBER, "rough": _PAIR, "metal": _NUMBER, "amount": _NUMBER, "glow": _ONE_COLOR, "apart": _YES, "where": ""}
_BEND = {"bend": _NUMBER, "bend_cells": _CELLS}
SHAPES: dict[str, dict[str, str]] = {
    "plain": {},
    "noise": {"cells": _CELLS, "octaves": _COUNT, "gain": _NUMBER},
    "ridges": {"cells": _CELLS, "octaves": _COUNT, "gain": _NUMBER},
    "cells": {"cells": _CELLS, "jitter": _NUMBER, "gap": _NUMBER, "round": _NUMBER, **_BEND},
    "cracks": {"cells": _CELLS, "jitter": _NUMBER, "gap": _NUMBER, "soft": _NUMBER, **_BEND},
    "bricks": {"cells": _CELLS, "shift": _NUMBER, "uneven": _NUMBER, "gap": _NUMBER, "round": _NUMBER, "tilt": _NUMBER, "upright": _YES, **_BEND},
    "spots": {"count": _COUNT, "cells": _CELLS, "jitter": _NUMBER, "width": _PAIR, "bumpy": _NUMBER, "flat": _NUMBER},
    "blades": {"count": _COUNT, "length": _PAIR, "width": _NUMBER, "curl": _NUMBER, "angles": _PAIR},
    "waves": {"count": _COUNT, "sharp": _NUMBER, "upright": _YES, **_BEND},
    "weave": {"cells": _CELLS},
    "steps": {"count": _COUNT},
}
_WHERE = {"noise": _CELLS, "octaves": _COUNT, "from": _NUMBER, "to": _NUMBER, "low": _NUMBER, "high": _NUMBER, "soft": _NUMBER, "each": _NUMBER, "rim": _NUMBER}


class Wrong(ValueError):
    """The recipe can't be painted. The message says why."""


def texture(result: Result, project: Path, file: str, *, make: str, recipe: str, ground: str, seed: int, size: int, color: str, pixels: int, colors: int, moves: bool, given: str | None, timeout: float) -> None:
    if not make and not recipe and not ground:
        if file:
            raise Stop("usage", "What should the material be?", f"Pass --make with one of: {', '.join(materials.KINDS)}. Or write a --recipe.", 2)
        result.data["can_make"] = {name: what for name, (what, _) in materials.KINDS.items()}
        result.next.append(f'./bouldercat texture "{project}" textures/wall --make brick')
        return
    if sum(map(bool, (make, recipe, ground))) > 1:
        raise Stop("usage", "--make, --recipe and --ground each make a material. Pass one of them.", exit_code=2)
    if color and not _COLOR.fullmatch(color):
        raise Stop("usage", f"'{color}' is no color.", 'Write it as "#8a4b32".', 2)
    target = _target(project, file)
    if ground:
        _ground(result, engine.find(given)["path"], project, target, [name.strip() for name in ground.split(",")], seed, size, color or pixels or moves, timeout)
        return
    try:
        made = _recipe(make, recipe)
        if color:
            made = colored(made, color)
        if pixels:
            made = coarser(made, pixels)
        check(made)
    except Wrong as e:
        raise Stop("bad_recipe", str(e), "'./bouldercat docs material recipe' shows what a recipe can have.", 2) from None
    _paint(result, engine.find(given)["path"], project, target, made, seed, size, pixels, colors, moves, timeout)
    result.data = {"made": make or "recipe", **result.data}
    if len(text := json.dumps(made)) < 6000:
        result.data["recipe"] = text


def _target(project: Path, file: str) -> Path:
    if not file:
        raise Stop("usage", "What should the material be called?", "For example: ./bouldercat texture my_game textures/wall --make brick", 2)
    target = (project / file.removeprefix("res://")).resolve()
    if project not in target.parents:
        raise Stop("outside_project", f"{file} is outside the project.", exit_code=2)
    if target.suffix in (".png", ".tres"):
        target = target.with_suffix("")
    if target.is_dir() or not re.fullmatch(r"[^.\"\\]+", target.name):
        raise Stop("usage", f"'{file}' can't be the name of a material.", "For example: textures/wall. That gives textures/wall.tres and its pictures.", 2)
    return target


def _recipe(kind: str, given: str) -> dict[str, Any]:
    if kind:
        if kind not in materials.KINDS:
            raise Stop("texture_unknown", f"There is no material '{kind}'.", f"There are: {', '.join(materials.KINDS)}. Or write a --recipe.", 2)
        return copy.deepcopy(materials.KINDS[kind][1])
    if not given.lstrip().startswith("{"):
        try:
            given = Path(given).expanduser().read_text(encoding="utf-8")
        except OSError as e:
            raise Wrong(f"The recipe is neither JSON nor a file that can be read: {e}") from None
    try:
        made = json.loads(given)
    except ValueError as e:
        raise Wrong(f"The recipe is no JSON: {e}") from None
    if not isinstance(made, dict):
        raise Wrong("A recipe is a JSON object with 'meters' and 'layers'.")
    return made


# --------------------------------------------------------------------------------------------------------------------------
# Recipes


def _number(value: Any) -> bool:
    return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)


def _fits(value: Any, kind: str) -> bool:
    if kind == _NUMBER:
        return _number(value)
    if kind == _PAIR:
        return _number(value) or isinstance(value, list) and len(value) == 2 and all(map(_number, value))
    if kind == _CELLS:
        return all(isinstance(v, int) and not isinstance(v, bool) and 1 <= v <= 256 for v in (value if isinstance(value, list) and len(value) == 2 else [value]))
    if kind == _COUNT:
        return isinstance(value, int) and not isinstance(value, bool) and 1 <= value <= 20000
    if kind == _YES:
        return isinstance(value, bool)
    if kind == _COLORS:
        return isinstance(value, list) and 1 <= len(value) <= 16 and all(_fits(v, _ONE_COLOR) for v in value)
    return isinstance(value, str) and _COLOR.fullmatch(value) is not None


def check(recipe: dict[str, Any]) -> None:
    """Every mistake is told in words, because an agent wrote it."""
    if not _number(recipe.get("meters")) or not 0.01 <= recipe["meters"] <= 1000:
        raise Wrong("'meters' has to be how wide the picture is in the game, such as 2.0.")
    layers = recipe.get("layers")
    if not isinstance(layers, list) or not 1 <= len(layers) <= 30 or not all(isinstance(layer, dict) for layer in layers):
        raise Wrong("'layers' has to be a list of 1 to 30 objects. The first one lies at the bottom.")
    for unknown in recipe.keys() - {"meters", "layers"}:
        raise Wrong(f"A recipe has 'meters' and 'layers', and no '{unknown}'.")
    for number, layer in enumerate(layers, 1):
        shape = layer.get("shape", "noise")
        if shape not in SHAPES:
            raise Wrong(f"Layer {number} has the shape {shape!r}. There are: {', '.join(SHAPES)}.")
        _fields(f"Layer {number} ({shape})", layer, {**_ANY, **SHAPES[shape]})
        if "where" in layer:
            if not isinstance(layer["where"], dict) or len(layer["where"].keys() & {"noise", "low", "high", "each", "rim"}) != 1:
                raise Wrong(f"'where' of layer {number} has to be an object with one of: noise, low, high, each, rim.")
            _fields(f"'where' of layer {number}", layer["where"], _WHERE)
        lengths = [layer[name] for name in ("width", "length") if name in layer]
        if any(min(v if isinstance(v, list) else [v]) <= 0 or max(v if isinstance(v, list) else [v]) > recipe["meters"] / 2 for v in lengths):
            raise Wrong(f"'width' and 'length' of layer {number} are in meters: more than 0, and at most half of 'meters'.")


def _fields(name: str, given: dict[str, Any], known: dict[str, str]) -> None:
    for field, value in given.items():
        if field not in known:
            raise Wrong(f"{name} has no '{field}'. It can have: {', '.join(known)}.")
        if known[field] and not _fits(value, known[field]):
            raise Wrong(f"'{field}' of {name[0].lower() + name[1:]} has to be {known[field]}. It is {json.dumps(value)}.")


def _rgb(color: str) -> tuple[float, ...]:
    return tuple(int(color[i:i + 2], 16) / 255 for i in (1, 3, 5))


def _light(rgb: tuple[float, ...]) -> float:
    return 0.3 * rgb[0] + 0.59 * rgb[1] + 0.11 * rgb[2]


def colored(recipe: dict[str, Any], color: str) -> dict[str, Any]:
    """The same in another color: the layer with the most colors, and those that look like it. The mortar of a wall stays."""
    if not isinstance(recipe.get("layers"), list) or not (ramps := [layer["colors"] for layer in recipe["layers"] if isinstance(layer, dict) and _fits(layer.get("colors"), _COLORS)]):
        raise Wrong("The recipe has no layer with 'colors', so --color changes nothing.")

    def mean(ramp: list[str]) -> tuple[float, ...]:
        return tuple(sum(v) / len(ramp) for v in zip(*map(_rgb, ramp)))

    main = mean(max(reversed(ramps), key=len))
    hue = colorsys.rgb_to_hsv(*main)[0]
    wanted = _rgb(color)
    for ramp in ramps:
        own = colorsys.rgb_to_hsv(*mean(ramp))[0]
        is_gray = min(max(rgb) - min(rgb) for rgb in (main, mean(ramp))) < 0.1
        if mean(ramp) != main and (is_gray or min(abs(own - hue), 1 - abs(own - hue)) > 0.09):
            continue
        for i, old in enumerate(ramp):
            times = _light(_rgb(old)) / max(_light(main), 0.01)
            # Darker is less of it, lighter goes towards white, so that it doesn't end at one bright color.
            new = [v * times if times <= 1 else v + (1 - v) * (times - 1) * 0.6 for v in wanted]
            ramp[i] = "#" + "".join(f"{round(min(max(v, 0.0), 1.0) * 255):02x}" for v in new)
    return recipe


def coarser(recipe: dict[str, Any], pixels: int) -> dict[str, Any]:
    """A smaller piece of the same, in which a stone or brick is large enough for a few points."""
    layers = [layer for layer in recipe.get("layers", []) if isinstance(layer, dict)]
    pieces = [max(cells) if isinstance(cells, list) else cells for layer in layers if layer.get("shape") in ("cells", "bricks") for cells in [layer.get("cells", 4)] if _fits(cells, _CELLS)]
    wanted = max(pixels // 8, 2)
    times = 1
    while pieces and max(pieces) / (times * 2) >= wanted or not pieces and times < max(4, 128 // pixels):
        times *= 2
    if times == 1 or not _number(recipe.get("meters")):
        return recipe

    def fewer(cells: Any, shape: str) -> Any:
        if isinstance(cells, list):
            return [fewer(v, shape) for v in cells]
        less = max(round(cells / times), 1)
        return less + less % 2 if shape in ("bricks", "weave") else less  # Rows that are shifted by a half come in pairs.

    recipe["meters"] = round(recipe["meters"] / times, 4)
    for layer in layers:
        shape = layer.get("shape", "noise")
        for name in ("cells", "bend_cells"):
            if _fits(layer.get(name), _CELLS):
                layer[name] = fewer(layer[name], shape if name == "cells" else "noise")
        if _fits(layer.get("count"), _COUNT):
            layer["count"] = max(layer["count"] // (times if shape in ("waves", "steps") else times * times), 1)
        for name in ("width", "length"):
            if _fits(layer.get(name), _PAIR):
                most = recipe["meters"] / 2
                layer[name] = [min(v, most) for v in layer[name]] if isinstance(layer[name], list) else min(layer[name], most)
        if isinstance(layer.get("where"), dict) and _fits(layer["where"].get("noise"), _CELLS):
            layer["where"]["noise"] = fewer(layer["where"]["noise"], "noise")
    return recipe


# --------------------------------------------------------------------------------------------------------------------------
# Files


def _work(path: str, job: dict[str, Any], place: Path, timeout: float) -> dict[str, Any]:
    """Lets the engine paint. The pictures come into the folder."""
    (place / "jobs.json").write_text(json.dumps([job]), encoding="utf-8")
    try:
        done = engine.work([path, "--headless", "--script", str(REPO / "runtime" / "paint.gd"), "--", str(place / "jobs.json"), str(place / "answers.json")], timeout, place)
    except subprocess.TimeoutExpired:
        raise Stop("timeout", f"Painting took longer than {timeout:.0f} seconds.", "Pass a smaller --size or a longer --timeout.", 1) from None
    if not (place / "answers.json").is_file():
        raise Stop("texture_failed", f"The pictures weren't painted: {(done.stderr or done.stdout).decode('utf-8', 'replace').strip()[-600:]}", exit_code=1)
    return json.loads((place / "answers.json").read_text(encoding="utf-8"))[0]


def _paint(result: Result, path: str, project: Path, target: Path, recipe: dict[str, Any], seed: int, size: int, pixels: int, colors: int, moves: bool, timeout: float) -> None:
    preview = projects.output_folder(project) / f"{target.name}.png"
    with TemporaryFolder() as folder:
        place = Path(folder)
        names = {**{name: str(place / f"{name}.png") for name in _ENDINGS}, "preview": str(preview)}
        answer = _work(path, {"recipe": recipe, "seed": seed, "size": max(pixels * 8, 128) if pixels else size, "files": names, **({"pixels": pixels, "colors": colors} if pixels else {})}, place, timeout)
        files = _keep(place, target, None if pixels else _params)
    if not pixels:
        material = target.with_suffix(".tres")
        material.write_text(_material(project, files, recipe["meters"], moves), encoding="utf-8")
        result.data["material"] = _name(project, material)
    result.data.update({"pictures": [_name(project, file) for file in files.values()], "color": answer["color"], **({} if pixels else {"meters": recipe["meters"]}), "picture": str(preview)})
    result.next.append("Look at data.picture: it shows the picture next to itself, in light." if pixels else "Look at data.picture: it shows the material two by two times, in light.")


def _ground(result: Result, path: str, project: Path, target: Path, kinds: list[str], seed: int, size: int, more: Any, timeout: float) -> None:
    """Up to four materials for one shader: on flat ground, on steep ground, high up and in patches."""
    if more:
        raise Stop("usage", "--color, --pixels and --moves don't go with --ground.", exit_code=2)
    if not 1 <= len(kinds) <= 4:
        raise Stop("usage", "--ground takes one to four kinds: for flat ground, steep ground, high up, and patches.", "Such as grass,rock,snow,dirt.", 2)
    if size > 1024:
        raise Stop("usage", "With --ground the largest --size is 1024.", exit_code=2)
    shader = project / "addons" / "bouldercat" / "ground.gdshader"
    if not shader.is_file():
        raise Stop("no_addon", "The shader for the ground isn't in this project.", f"Copy the folder {REPO / 'addons' / 'bouldercat'} to addons/bouldercat in the project.", 1)
    recipes = [_recipe(kind, "") for kind in kinds]
    preview = projects.output_folder(project) / f"{target.name}.png"
    with TemporaryFolder() as folder:
        place = Path(folder)
        names = {**{name: str(place / f"{name}.png") for name in ("color", "normal", "surface")}, "preview": str(preview)}
        answer = _work(path, {"ground": recipes, "seed": seed, "size": size, "files": names}, place, timeout)
        files = _keep(place, target, _params_of_four)
    meters = [recipe["meters"] for recipe in recipes] + [recipes[0]["meters"]] * (4 - len(recipes))
    lines = [f'[gd_resource type="ShaderMaterial" load_steps={len(files) + 2} format=3]', "", '[ext_resource type="Shader" path="res://addons/bouldercat/ground.gdshader" id="1"]']
    lines += [f'[ext_resource type="CompressedTexture2DArray" path="{_name(project, file)}" id="{number}"]' for number, file in enumerate(files.values(), 2)]
    lines += ["", "[resource]", 'shader = ExtResource("1")', *(f'shader_parameter/{name}s = ExtResource("{number}")' for number, name in enumerate(files, 2)), f"shader_parameter/meters = Vector4({', '.join(f'{m:g}' for m in meters)})"]
    # Where each of them is. What wasn't asked for is nowhere.
    lines += [f"shader_parameter/steep_from = {32.0 if len(kinds) > 1 else 90.0}", f"shader_parameter/high_from = {25.0 if len(kinds) > 2 else 100000.0}", f"shader_parameter/patches = {0.35 if len(kinds) > 3 else 0.0}", ""]
    material = target.with_suffix(".tres")
    material.write_text("\n".join(lines), encoding="utf-8")
    result.data.update({"made": dict(zip(("flat", "steep", "high", "patches"), kinds)), "material": _name(project, material), "pictures": [_name(project, file) for file in files.values()], "colors": answer["colors"], "picture": str(preview)})
    result.next.append("./bouldercat docs textures on the ground")


def _keep(place: Path, target: Path, params: Any) -> dict[str, Path]:
    """Moves the pictures into the project. Returns which there are."""
    target.parent.mkdir(parents=True, exist_ok=True)
    files = {}
    for name, ending in _ENDINGS.items():
        if (made := place / f"{name}.png").is_file():
            files[name] = file = target.with_name(f"{target.name}{ending}.png")
            shutil.copyfile(made, file)
            if params:
                wanted, about = params(name), file.with_name(file.name + ".import")
                # What somebody changed in it stays, unless it was another kind of picture.
                if not about.is_file() or wanted.split("\n")[2] not in about.read_text(encoding="utf-8"):
                    about.write_text(wanted, encoding="utf-8")
    return files


def _name(project: Path, file: Path) -> str:
    return f"res://{file.relative_to(project).as_posix()}"


def _params(name: str) -> str:
    """Godot makes smaller copies for far away, and less memory on the graphics card, only when the editor sees a picture used
    in 3D. So this asks for it. The engine adds the rest itself."""
    return f'[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=2\ncompress/normal_map={int(name == "normal")}\nmipmaps/generate=true\n'


def _params_of_four(name: str) -> str:
    return f'[remap]\n\nimporter="2d_array_texture"\ntype="CompressedTexture2DArray"\n\n[params]\n\ncompress/mode=2\nmipmaps/generate=true\nslices/horizontal=2\nslices/vertical=2\n'


def _material(project: Path, files: dict[str, Path], meters: float, moves: bool) -> str:
    """The pictures come from three sides, so they fit on anything without a UV map: by the place in the world, or on the thing."""
    numbers = {name: number for number, name in enumerate(files, 1)}
    lines = [f'[gd_resource type="ORMMaterial3D" load_steps={len(files) + 1} format=3]', ""]
    lines += [f'[ext_resource type="Texture2D" path="{_name(project, file)}" id="{numbers[name]}"]' for name, file in files.items()]
    lines += ["", "[resource]", f'albedo_texture = ExtResource("{numbers["color"]}")', f'orm_texture = ExtResource("{numbers["surface"]}")', "normal_enabled = true", f'normal_texture = ExtResource("{numbers["normal"]}")']
    if "glow" in files:
        lines += ["emission_enabled = true", "emission_energy_multiplier = 2.0", f'emission_texture = ExtResource("{numbers["glow"]}")']
    scale = f"{1 / meters:.6g}"
    return "\n".join([*lines, f"uv1_scale = Vector3({scale}, {scale}, {scale})", "uv1_triplanar = true", "uv1_triplanar_sharpness = 8.0", f"uv1_world_triplanar = {str(not moves).lower()}", ""])
