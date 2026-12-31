"""Looking up the classes and functions of Godot, without the internet.

The engine writes this down itself, so it always belongs to the version that is used. That takes a few seconds the first time
and is kept in .bouldercat/. The list with values and defaults (--doctool) has no explanations, and the one with
explanations (--dump-extension-api-with-docs) has no defaults and no annotations. So both are read.
"""

from __future__ import annotations

import difflib
import hashlib
import json
import os
import re
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path
from typing import Any

from . import others
from .engine import STATE, work
from .result import Result, Stop, TemporaryFolder

FORMAT = 2  # Higher when what is kept changes.
LISTS = {"constructors": "constructor", "properties": "member", "methods": "method", "signals": "signal", "constants": "constant", "annotations": "annotation", "theme_items": "theme_item"}
GLOBAL = ("@GlobalScope", "@GDScript")  # What can be used without the name of a class.
LARGE = 14000  # Characters. Above this a class shows names only,
MOST = 120  # and no more than this many of each kind.
# Names of Godot 3 that models still write, and what they are now.
OLD = {
    # Classes in 3D.
    "ARVRCamera": "XRCamera3D", "ARVRController": "XRController3D", "ARVROrigin": "XROrigin3D", "Area": "Area3D", "BakedLightmap": "LightmapGI", "BoneAttachment": "BoneAttachment3D",
    "BoxShape": "BoxShape3D", "CPUParticles": "CPUParticles3D", "Camera": "Camera3D", "CapsuleShape": "CapsuleShape3D", "CollisionObject": "CollisionObject3D",
    "CollisionPolygon": "CollisionPolygon3D", "CollisionShape": "CollisionShape3D", "ConcavePolygonShape": "ConcavePolygonShape3D", "ConeTwistJoint": "ConeTwistJoint3D",
    "ConvexPolygonShape": "ConvexPolygonShape3D", "CylinderShape": "CylinderShape3D", "DirectionalLight": "DirectionalLight3D", "GIProbe": "VoxelGI", "Generic6DOFJoint": "Generic6DOFJoint3D",
    "GeometryInstance": "GeometryInstance3D", "HeightMapShape": "HeightMapShape3D", "HingeJoint": "HingeJoint3D", "ImmediateGeometry": "ImmediateMesh", "Joint": "Joint3D",
    "KinematicBody": "CharacterBody3D", "KinematicCollision": "KinematicCollision3D", "Light": "Light3D", "Listener": "AudioListener3D", "MeshInstance": "MeshInstance3D",
    "MultiMeshInstance": "MultiMeshInstance3D", "Navigation": "NavigationServer3D", "NavigationAgent": "NavigationAgent3D", "NavigationMeshInstance": "NavigationRegion3D",
    "NavigationObstacle": "NavigationObstacle3D", "OmniLight": "OmniLight3D", "Particles": "GPUParticles3D", "Path": "Path3D", "PathFollow": "PathFollow3D", "PhysicalBone": "PhysicalBone3D",
    "PhysicsBody": "PhysicsBody3D", "PinJoint": "PinJoint3D", "PlaneShape": "WorldBoundaryShape3D", "Position3D": "Marker3D", "RayCast": "RayCast3D", "RayShape": "SeparationRayShape3D",
    "RemoteTransform": "RemoteTransform3D", "RigidBody": "RigidBody3D", "Shape": "Shape3D", "Skeleton": "Skeleton3D", "SkeletonIK": "SkeletonIK3D", "SliderJoint": "SliderJoint3D",
    "SoftBody": "SoftBody3D", "Spatial": "Node3D", "SphereShape": "SphereShape3D", "SpotLight": "SpotLight3D", "SpringArm": "SpringArm3D", "StaticBody": "StaticBody3D", "VehicleBody": "VehicleBody3D",
    "VehicleWheel": "VehicleWheel3D", "VisibilityNotifier": "VisibleOnScreenNotifier3D", "VisibilityEnabler": "VisibleOnScreenEnabler3D", "VisualInstance": "VisualInstance3D",
    # Classes in 2D.
    "AnimatedSprite": "AnimatedSprite2D", "KinematicBody2D": "CharacterBody2D", "LineShape2D": "WorldBoundaryShape2D", "Navigation2D": "NavigationServer2D",
    "NavigationPolygonInstance": "NavigationRegion2D", "Particles2D": "GPUParticles2D", "Position2D": "Marker2D", "RayShape2D": "SeparationRayShape2D", "Sprite": "Sprite2D",
    "VisibilityNotifier2D": "VisibleOnScreenNotifier2D", "VisibilityEnabler2D": "VisibleOnScreenEnabler2D",
    # Other classes.
    "AudioStreamSample": "AudioStreamWAV", "BitmapFont": "FontFile", "CubeMesh": "BoxMesh", "Directory": "DirAccess", "DynamicFont": "FontFile",
    "DynamicFontData": "FontFile", "File": "FileAccess", "Geometry": "Geometry2D", "NetworkedMultiplayerENet": "ENetMultiplayerPeer", "NetworkedMultiplayerPeer": "MultiplayerPeer",
    "OpenSimplexNoise": "FastNoiseLite", "PanoramaSky": "PanoramaSkyMaterial", "ProceduralSky": "ProceduralSkyMaterial", "Physics2DServer": "PhysicsServer2D",
    "Physics2DDirectSpaceState": "PhysicsDirectSpaceState2D", "PhysicsDirectSpaceState": "PhysicsDirectSpaceState3D", "PhysicsServer": "PhysicsServer3D", "PoolByteArray": "PackedByteArray",
    "PoolColorArray": "PackedColorArray", "PoolIntArray": "PackedInt32Array", "PoolRealArray": "PackedFloat32Array", "PoolStringArray": "PackedStringArray", "PoolVector2Array": "PackedVector2Array",
    "PoolVector3Array": "PackedVector3Array", "Quat": "Quaternion", "Reference": "RefCounted", "SpatialMaterial": "StandardMaterial3D", "StreamTexture": "CompressedTexture2D", "Tabs": "TabBar",
    "TextureProgress": "TextureProgressBar", "ToolButton": "Button", "Transform": "Transform3D", "VisualServer": "RenderingServer", "WindowDialog": "Window",
    "YSort": "CanvasItem.y_sort_enabled", "ViewportContainer": "SubViewportContainer", "World": "World3D",
    # Functions and properties.
    "add_color_override": "Control.add_theme_color_override", "add_constant_override": "Control.add_theme_constant_override", "add_font_override": "Control.add_theme_font_override",
    "add_icon_override": "Control.add_theme_icon_override", "add_stylebox_override": "Control.add_theme_stylebox_override", "bbcode_text": "RichTextLabel.text",
    "append_bbcode": "RichTextLabel.append_text", "caret_position": "LineEdit.caret_column", "cast_to": "RayCast2D.target_position", "change_scene": "SceneTree.change_scene_to_file",
    "change_scene_to": "SceneTree.change_scene_to_packed", "cursor_set_line": "TextEdit.set_caret_line", "doubleclick": "InputEventMouseButton.double_click",
    "empty": "Array.is_empty", "extents": "BoxShape3D.size", "get_cellv": "TileMapLayer.get_cell_source_id", "get_datetime": "Time.get_datetime_dict_from_system",
    "get_network_master": "Node.get_multiplayer_authority", "get_network_unique_id": "MultiplayerAPI.get_unique_id", "get_rotation_quat": "Basis.get_rotation_quaternion",
    "get_slide_count": "CharacterBody2D.get_slide_collision_count", "get_system_time_msecs": "Time.get_unix_time_from_system",
    "get_system_time_secs": "Time.get_unix_time_from_system", "get_unix_time": "Time.get_unix_time_from_system", "global_translation": "Node3D.global_position", "hint_tooltip": "Control.tooltip_text",
    "idle_frame": "SceneTree.process_frame", "instance": "PackedScene.instantiate", "interpolate_baked": "Curve2D.sample_baked",
    "interpolate_callback": "Tween.tween_callback", "interpolate_method": "Tween.tween_method", "interpolate_property": "Tween.tween_property", "is_network_master": "Node.is_multiplayer_authority",
    "is_network_server": "MultiplayerAPI.is_server", "iterations_per_second": "Engine.physics_ticks_per_second", "linear_interpolate": "Vector2.lerp",
    "network_peer": "MultiplayerAPI.multiplayer_peer",
    "margin_bottom": "Control.offset_bottom", "margin_left": "Control.offset_left", "margin_right": "Control.offset_right", "margin_top": "Control.offset_top",
    "parse_json": "JSON.parse_string", "pause_mode": "Node.process_mode", "raise": "CanvasItem.move_to_front", "rect_clip_content": "Control.clip_contents",
    "rect_global_position": "Control.global_position", "rect_min_size": "Control.custom_minimum_size", "rect_pivot_offset": "Control.pivot_offset", "rect_position": "Control.position",
    "rect_rotation": "Control.rotation", "rect_scale": "Control.scale", "rect_size": "Control.size", "scancode": "InputEventKey.keycode", "physical_scancode": "InputEventKey.physical_keycode",
    "set_as_toplevel": "Node3D.top_level", "set_cellv": "TileMapLayer.set_cell", "set_network_master": "Node.set_multiplayer_authority", "set_shader_param": "ShaderMaterial.set_shader_parameter",
    "get_shader_param": "ShaderMaterial.get_shader_parameter", "tangent": "Vector2.orthogonal", "target_fps": "Engine.max_fps", "text_entered": "LineEdit.text_submitted", "to_json": "JSON.stringify",
    "translation": "Node3D.position", "update_configuration_warning": "Node.update_configuration_warnings", "window_fullscreen": "DisplayServer.window_set_mode",
    "window_size": "DisplayServer.window_set_size", "world_to_map": "TileMapLayer.local_to_map", "map_to_world": "TileMapLayer.map_to_local",
    # Functions that belong to no class.
    "bytes2var": "bytes_to_var", "db2linear": "db_to_linear", "linear2db": "linear_to_db", "deg2rad": "deg_to_rad", "rad2deg": "rad_to_deg", "rand_range": "randf_range", "range_lerp": "remap",
    "stepify": "snapped", "str2var": "str_to_var", "var2str": "var_to_str", "var2bytes": "var_to_bytes", "decimals": "step_decimals", "funcref": "Callable",
}


def plain(text: str) -> str:
    """Without the markup of Godot, and with only the examples in GDScript."""
    text = re.sub(r"\[csharp[^\]]*\].*?\[/csharp\]", "", text, flags=re.S)
    text = re.sub(r"\[(?:method|member|signal|constant|enum|param|annotation|theme_item|constructor|operator) ([^\]]+)\]", r"`\1`", text)
    text = re.sub(r"\[url=([^\]]+)\](.*?)\[/url\]", r"\2 (\1)", text, flags=re.S)
    text = re.sub(r"\[/?(?:codeblocks?|gdscript)[^\]]*\]", "\n", text)
    text = re.sub(r"\[/?(?:code|kbd)(?: [^\]]*)?\]", "`", text)
    text = re.sub(r"\[/?(?:b|i|u|br|center)\]", "", text)
    text = re.sub(r"\[(@?[A-Z]\w+|bool|int|float)\]", r"\1", text).replace("$DOCS_URL", "https://docs.godotengine.org/en/4.8")
    return re.sub(r"\n{3,}", "\n\n", text).strip()


def _signature(owner: str, kind: str, e: ET.Element) -> str:
    name, type = e.get("name", ""), e.get("enum") or e.get("type", "")
    default = f" = {e.get('default')}" if e.get("default") else ""
    if kind == "constants":
        return f"{name} = {e.get('value')}" + (f" ({e.get('enum')})" if e.get("enum") else "")
    if kind in ("properties", "theme_items"):
        return f"{name}: {type}{default}"
    parameters = [f"{p.get('name')}: {p.get('enum') or p.get('type')}" + (f" = {p.get('default')}" if p.get("default") is not None else "") for p in e.findall("param")]
    extra = e.get("qualifiers", "").split()
    if "vararg" in extra:
        parameters.append("...")
    given = e.find("return")
    back = f" -> {given.get('enum') or given.get('type')}" if given is not None and kind in ("methods", "constructors") else ""
    before = "".join(f"{word} " for word in extra if word in ("static", "virtual"))
    return f"{before}{name}({', '.join(parameters)}){back}"


def _explanations(described: dict[str, Any]) -> dict[tuple[str, str, str], str]:
    """By class, list and name. The name "" is the class itself."""
    found: dict[tuple[str, str, str], str] = {}

    def keep(owner: str, kind: str, items: list[dict[str, Any]]) -> None:
        for item in items:
            found.setdefault((owner, kind, item["name"]), item.get("description", ""))

    for c in described["builtin_classes"] + described["classes"]:
        name = c["name"]
        found[name, "brief", ""], found[name, "text", ""] = c.get("brief_description", ""), c.get("description", "")
        for kind, source in (("properties", "properties"), ("properties", "members"), ("methods", "methods"), ("signals", "signals"), ("constants", "constants")):
            keep(name, kind, c.get(source, []))
        for enum in c.get("enums", []):
            keep(name, "constants", enum["values"])
    keep("@GlobalScope", "methods", described["utility_functions"])
    keep("@GlobalScope", "constants", described["global_constants"])
    for enum in described["global_enums"]:
        keep("@GlobalScope", "constants", enum["values"])
    keep("@GlobalScope", "properties", described["singletons"])
    return found


def _make(engine: str) -> dict[str, Any]:
    with TemporaryFolder() as folder:
        for option in (["--doctool", folder], ["--dump-extension-api-with-docs"]):
            try:
                work([engine, "--headless", *option], 120, folder)
            except subprocess.TimeoutExpired:
                raise Stop("timeout", "The engine took too long to write down its classes.") from None
        pages, described = sorted(Path(folder).rglob("*.xml")), Path(folder) / "extension_api.json"
        if not pages or not described.is_file():
            raise Stop("no_reference", "The engine didn't write down its classes.", "It has to be an editor build of Godot, such as the one of './bouldercat setup'.")
        texts = _explanations(json.loads(described.read_text(encoding="utf-8")))
        classes: dict[str, Any] = {}
        for page in pages:
            top = ET.parse(page).getroot()
            name = top.get("name", "")
            one: dict[str, Any] = {"inherits": top.get("inherits", ""), "brief": plain(texts.get((name, "brief", ""), "")), "text": plain(texts.get((name, "text", ""), "")), "items": []}
            for kind, tag in LISTS.items():
                for e in top.iter(tag):
                    item = {"kind": kind, "name": e.get("name", ""), "signature": _signature(name, kind, e), "text": plain(texts.get((name, kind, e.get("name", "")), ""))}
                    if e.get("setter") or e.get("getter"):
                        item["also"] = [x for x in (e.get("setter"), e.get("getter")) if x]
                    one["items"].append(item)
            classes[name] = one
        return classes


def place(engine: str) -> Path:
    """Where the classes of this engine are kept."""
    about = Path(engine).stat()
    mark = hashlib.sha256(f"{FORMAT} {engine} {about.st_size} {about.st_mtime_ns}".encode()).hexdigest()[:12]
    return STATE / f"api-{mark}.json"


_loaded: dict[Path, dict[str, Any]] = {}  # The MCP server asks more than once.


def load(engine: str) -> dict[str, Any]:
    kept = place(engine)
    if kept in _loaded:
        return _loaded[kept]
    try:
        _loaded[kept] = json.loads(kept.read_text(encoding="utf-8"))
        return _loaded[kept]
    except (OSError, ValueError):
        pass
    classes = _loaded[kept] = _make(engine)
    half = kept.with_name(f"{kept.name}.{os.getpid()}")  # In two steps: another command may be reading.
    try:
        STATE.mkdir(parents=True, exist_ok=True)
        half.write_text(json.dumps(classes, ensure_ascii=False), encoding="utf-8")
        os.replace(half, kept)
    except OSError:
        pass  # In a sandbox this folder may be closed. The next time then takes as long as this one.
    return classes


def names(engine: str) -> tuple[set[str], set[str]]:
    """The names of everything that can be asked of something, and of what can be called. Kept apart, because the rest is large."""
    kept = place(engine)
    kept = kept.with_name(f"names_{kept.name}")
    try:
        found = json.loads(kept.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        found = [set(), set()]
        for name, one in load(engine).items():
            found[0].add(name)
            for item in one["items"]:
                if item["kind"] != "theme_items":
                    found[item["kind"] in ("methods", "constructors")].add(item["name"])
                    found[1].update(item.get("also", []))
                    found[0].update(re.findall(r"\b[A-Z][a-z]\w*", item["signature"]))  # The names of enums.
        found = [sorted(f) for f in found]
        half = kept.with_name(f"{kept.name}.{os.getpid()}")
        try:
            half.write_text(json.dumps(found), encoding="utf-8")
            os.replace(half, kept)
        except OSError:
            pass
    return set(found[0]), set(found[1])


# --------------------------------------------------------------------------------------------------------------------------


def now(name: str) -> str:
    """What a class of Godot 3 or another engine is called here."""
    found = OLD.get(name) or (others.answer(name) or ("", "", ""))[1]
    return "" if "." in found else found


def _parents(classes: dict[str, Any], name: str) -> list[str]:
    found = []
    while name in classes:
        found.append(name)
        name = classes[name]["inherits"]
    return found


def _entry(owner: str, item: dict[str, Any], *, short: bool = False) -> dict[str, str]:
    text = item["text"]
    if short and len(text) > 200:
        text = text[:200].rsplit(" ", 1)[0] + " ..."
    return {"name": item["name"] if owner in GLOBAL else f"{owner}.{item['name']}", "kind": LISTS[item["kind"]].replace("member", "property"), "signature": item["signature"], **({"text": text[:4000]} if text else {})}


def _overview(classes: dict[str, Any], name: str) -> dict[str, Any]:
    one = classes[name]
    shown: dict[str, Any] = {"name": name, "inherits": _parents(classes, name)[1:], "text": (one["brief"] + "\n\n" + one["text"]).strip()[:3000]}
    large = sum(len(i["signature"]) for i in one["items"]) > LARGE
    for kind in LISTS:
        items = [i["name" if large else "signature"] for i in one["items"] if i["kind"] == kind]
        if items:
            items = list(dict.fromkeys(items))
            shown[kind] = [*items[:MOST], f"... and {len(items) - MOST} more"] if large and len(items) > MOST else items
    return shown


def _words(name: str) -> set[str]:
    return {w.lower() for w in re.findall(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])|\d+[A-Z]?", name)}


def _search(classes: dict[str, Any], wanted: list[str], limit: int) -> list[dict[str, str]]:
    scored = []
    for owner, one in classes.items():
        of_class = _words(owner)
        candidates = [(None, owner, one["brief"])] + [(i, i["name"], i["text"]) for i in one["items"]]
        for item, name, text in candidates:
            of_name, low, score, hits = _words(name), text.lower(), 0, 0
            for w in wanted:
                points = 6 if w in of_name else 3 if w in name.lower() else 2 if w in of_class else 1 if w in low else 0
                score, hits = score + points, hits + (points > 0)
            if hits == len(wanted) or hits > 1:
                scored.append((-hits, -score, len(name), owner, name, item))
    scored.sort(key=lambda s: s[:5])
    return [_entry(owner, item, short=True) if item else {"name": owner, "kind": "class", "signature": f"class {owner}", "text": classes[owner]["brief"]} for _, _, _, owner, _, item in scored[:limit]]


def api(result: Result, engine: str, asked: str, limit: int) -> None:
    classes = load(engine)
    asked = re.sub(r"[(<].*", "", asked.strip()).strip()
    by_case = {name.lower(): name for name in classes}
    every = {n for one in classes.values() for i in one["items"] for n in (i["name"], *i.get("also", []))}
    if not asked:
        raise Stop("usage", "Name a class, a function, or some words.", "./bouldercat api CharacterBody2D.move_and_slide", 2)
    if asked.lower() in by_case and asked not in OLD:
        result.data["class"] = _overview(classes, by_case[asked.lower()])
        result.next.append(f"./bouldercat api {by_case[asked.lower()]}.<name>")
        return

    old = next((n for n in (asked, asked.rpartition(".")[2]) if n in OLD), "")
    still = [(c, i["kind"]) for c, one in classes.items() for i in one["items"] if i["name"] == old] if old else []
    if old and all(kind == "theme_items" and "." not in asked for _, kind in still):
        result.problem("old_name", f"'{old}' is a name of Godot 3. Now it is {OLD[old]}.", severity="warning", hint=f"The theme of a {still[0][0]} still has it: ./bouldercat api {still[0][0]}.{old}" if still else "")
        asked = OLD[old]
        if asked in classes:
            result.data["class"] = _overview(classes, asked)
            return

    theirs = next((n for n in (asked, asked.rpartition(".")[2], asked.partition(".")[0]) if others.answer(n)), "")
    if theirs:
        result.problem("other_engine", others.told(theirs), severity="warning")
        asked = (others.answer(theirs) or ("", "", ""))[1]
        if asked in classes:
            result.data["class"] = _overview(classes, asked)
            return
    if asked not in every and (here := ".".join(part if part.lower() in by_case else others.snake(part) for part in asked.split("."))) != asked and here.rpartition(".")[2] in every:
        asked = here  # MoveAndSlide, as C# calls it.
    owner, _, member = asked.replace("#", ".").replace(" ", ".").partition(".")
    if owner.lower() in by_case and re.fullmatch(r"@?\w+", member):
        owner = by_case[owner.lower()]
        line = _parents(classes, owner)
        found = [_entry(c, i) for c in line for i in classes[c]["items"] if member == i["name"] or member in i.get("also", [])]
        if found:
            result.data["found"] = found[:limit]
            return
        if "." in asked:  # Asked for exactly this, so the answer is no.
            names = {n: c for c in reversed(line) for i in classes[c]["items"] for n in (i["name"], *i.get("also", []))}
            near = difflib.get_close_matches(member, names, 3, 0.6)
            hint = f"Did you mean {' or '.join(f'{names[n]}.{n}' for n in near)}?" if near else f"./bouldercat api {owner} lists what it has."
            result.problem("nothing_found", f"{owner} and the classes it inherits have no '{member}'.", severity="warning", hint=hint)
            return

    if " " not in asked:
        same = [(c not in GLOBAL, len(_parents(classes, c)), c, i) for c, one in classes.items() for i in one["items"] if asked in (i["name"], *i.get("also", []))]
        if same:
            same.sort(key=lambda s: s[:3])
            result.data["found"] = [_entry(c, i, short=len(same) > 1) for _, _, c, i in same[:limit]]
            if len(same) > limit:
                result.data["more"] = len(same) - limit
            return
    found = _search(classes, [w for w in re.findall(r"[a-z0-9]+", asked.lower()) if len(w) > 1], limit)
    if found:
        result.data["found"] = found
        return
    names = set(classes) | {i["name"] for one in classes.values() for i in one["items"]}
    near = difflib.get_close_matches(asked, names, 3, 0.7)
    result.problem("nothing_found", f"Nothing found about '{asked}'.", severity="warning", hint=f"Did you mean {' or '.join(near)}?" if near else "Try fewer words, or the name of a class.")
