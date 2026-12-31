"""Tests of the command line, the MCP server and the documentation, with a real engine.

They use whatever engine `./bouldercat doctor` finds and are skipped when there is none.
"""

import contextlib
import copy
import hashlib
import io
import json
import math
import os
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import unittest.mock
import wave
import zipfile
import zlib
from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from random import Random
from xml.etree import ElementTree

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "tools"))
from bouldercat import actions, android, api, browser, csharp, effects, engine, export, fix, graphics, others, hearing, hints, materials, model, models, music, scenes, tasks, texture  # noqa: E402
from bouldercat.cli import call, parser  # noqa: E402
from bouldercat.debug import Place, only_looks  # noqa: E402
from bouldercat.env import Env  # noqa: E402
from bouldercat.mcp import Server  # noqa: E402
from bouldercat.project import MARK, Game, Log, Saves, compare_with, has_screen, import_project, with_real_names, wrong_step  # noqa: E402
from bouldercat.result import Result, Stop  # noqa: E402
from bouldercat.scenes import parse  # noqa: E402
from bouldercat.train import compute  # noqa: E402
from bouldercat.unused import unused  # noqa: E402

try:
    engine.find()
    HAS_ENGINE = True
except Stop:
    HAS_ENGINE = False


HAS_DOTNET = csharp.sdk() is not None and csharp.is_there()


last: dict = {}  # The last answer.


def run(*arguments: str) -> dict:
    last.clear()
    last.update(call(list(arguments))[0].as_dict())
    return copy.copy(last)


@contextlib.contextmanager
def desktop() -> Iterator[None]:
    """A screen with a window manager, so that windows can be minimized, or be behind another one."""
    got, given = os.pipe()
    with open(got) as said, subprocess.Popen(["Xvfb", "-displayfd", str(given), "-screen", "0", "1280x800x24"], pass_fds=[given], stderr=subprocess.DEVNULL) as server:
        os.close(given)
        screen = ":" + said.readline().strip()
        with subprocess.Popen(["openbox"], env={**os.environ, "DISPLAY": screen}, stderr=subprocess.DEVNULL) as manager:
            try:
                with unittest.mock.patch.dict("os.environ", {"DISPLAY": screen}):
                    yield
            finally:
                manager.kill()
                server.kill()


def codes(answer: dict) -> list[str]:
    return [p["code"] for p in answer["problems"]]


class WithoutEngine(unittest.TestCase):
    def test_a_driver_that_draws_the_same_is_no_problem(self) -> None:
        for message, expected in (("Your video card drivers seem not to support the required OpenGL 3.3 version, switching to ANGLE.", []), ("Virtual Machine detected, switching to ANGLE.", []), ("Your video card drivers seem not to support Vulkan, switching to Direct3D 12.", []), ("Your video card drivers seem not to support Vulkan, switching to OpenGL 3.", ["no_graphics_card"])):
            result = Result("run")
            log = Log(result, REPO)
            for line in ("ERROR: Can't create an instance.", "   at: create (drivers/some/file.cpp:12)", f"WARNING: {message}", "   at: DisplayServer (platform/some/file.cpp:3)"):
                log.feed(line)
            log.close()
            self.assertEqual([p["code"] for p in result.problems], expected)

    def test_a_busy_graphics_card_is_no_mistake_of_the_game(self) -> None:
        result = Result("why")
        log = Log(result, REPO)
        for line in ("ERROR: timeout waiting for fence", "   at: fence_wait (drivers/some/file.mm:12)", "ERROR: Something else.", "   at: other (drivers/some/file.mm:13)"):
            log.feed(line)
        log.close()
        self.assertEqual([p["message"] for p in result.problems], ["Something else."])

    def test_new_games_start_with_our_logo(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            for template in ("2d", "platformer", "racing", "shooter", "multiplayer", "complete", "3d", "world", "balance"):
                game = Path(folder) / template
                self.assertTrue(run("new", str(game), "--template", template)["ok"])
                picture = re.search(r'^boot_splash/image="res://(.+)"$', (game / "project.godot").read_text(encoding="utf-8"), re.M)
                self.assertTrue(picture and (game / picture[1]).is_file(), template)

    def test_a_thread_of_the_editor_itself_is_no_problem(self) -> None:
        said = b"WARNING: A Thread object is being destroyed without its completion having been realized.\nPlease call wait_to_finish() on it to ensure correct cleanup.\n     at: ~Thread (core/os/thread.cpp:116)\n"
        with tempfile.TemporaryDirectory() as folder, unittest.mock.patch("bouldercat.project.work", return_value=subprocess.CompletedProcess([], 0, b"", said + b"ERROR: Something else.\n")):
            (Path(folder) / "project.godot").write_text("", encoding="utf-8")
            result = Result("import")
            import_project("godot", Path(folder), result, 10)
        self.assertEqual([p["message"] for p in result.problems], ["Something else."])

    def test_a_card_that_is_behind_makes_no_game_heavier(self) -> None:
        def heavier(renderer: str, more: float) -> list[str]:
            peaks = {"draw_calls": 136.0, "primitives": 13001.0, "video_memory_mb": 8.571, "memory_mb": 55.2}
            before = {"measured": {"frame_ms_median": 20.9, "frame_ms_p99": 29.4}, "peaks": peaks, "renderer": renderer, "counts_only": True}
            result = Result("bench")
            result.data.update(before, peaks={**peaks, "video_memory_mb": 8.571 + more})
            compare_with(result, before, 1.0)
            return [p["code"] for p in result.problems]
        self.assertEqual(heavier("gl_compatibility", 2.0081), [])  # What a Mac of GitHub gave: one buffer more.
        self.assertEqual(heavier("gl_compatibility", 8.1), ["heavier"])
        self.assertEqual(heavier("forward_plus", 2.0081), ["heavier"])

    def test_wrong_use_is_explained(self) -> None:
        for arguments in (["nonsense"], ["shot", "--at", "x", "."], ["run", "--seconds", "nan"], ["run", "--timeout", "0"], ["bench", "--rounds", "0"], ["train", "--frames", "0"], ["mcp", "--nonsense"], ["new"], ["new", __file__], ["features", "nonsense"], ["graphics", "--seconds", "0"]):
            result, _ = call(arguments)
            self.assertFalse(result.ok, arguments)
            self.assertIn(result.code, (2, 3), arguments)

    def test_docs_answer_a_question(self) -> None:
        questions = {  # And how the section begins that should be among the first three.
            "how do I save a game": "gameplay.md#saving-and-loading-a-game",
            "store progress on disk": "gameplay.md#saving-and-loading-a-game",
            "gamepad": "writing-games.md#an-input-action",
            "xbox controller support": "writing-games.md#an-input-action",
            "translate the menu into German": "complete-games.md#one-more-language",
            "my enemies walk into walls": "open-worlds.md#finding-the-way",
            "pathfinding around obstacles": "open-worlds.md#finding-the-way",
            "frame drops and hitches": "measuring.md#moments-that-stutter",
            "take a screenshot": "playing.md",
            "describe an image without looking at it": "playing.md#a-picture-in-words",
            "build an apk for my phone": "export.md#the-game-on-an-android-phone",
            "publish on itch.io in the browser": "export.md#playing-the-web-version",
            "make an exe": "export.md#a-finished-game",
            "rename a function everywhere": "writing-games.md#renaming-a-function-variable-or-signal",
            "which files are not used anymore": "writing-games.md#files-that-nothing-uses",
            "set a breakpoint": "debugging.md",
            "generate sound effects": "sound.md",
            "background music": "sound.md#making-music",
            "dialogue with an npc": "gameplay.md#conversations",
            "missions and objectives": "gameplay.md#quests",
            "inventory and loot": "gameplay.md#carrying-things",
            "destroy a wall into pieces": "gameplay.md#things-that-break",
            "camera shake": "gameplay.md#a-camera-that-follows",
            "endless procedural 2D map": "open-worlds.md#a-2d-world-without-an-end",
            "rain and thunder": "open-worlds.md#sky-light-and-weather",
            "toon shading": "looks.md#one-look-for-the-whole-game",
            "make a texture for the ground": "open-worlds.md#textures-on-the-ground",
            "mocap animation": "gameplay.md#recorded-movements",
            "reinforcement learning": "neural-networks.md#learn",
            "continue training after a crash": "neural-networks.md#stopping-and-going-on",
            "connect claude or cursor": "mcp.md#setting-it-up",
            "run in docker": "container.md#in-a-container",
            "play random input to find bugs": "testing.md#playing-at-random",
            "github actions for my tests": "testing.md#on-github-and-in-other-ci-programs",
            "a million trees": "engine/instance-culling.md",
            "thousands of soldiers": "open-worlds.md#thousands-of-figures",
            "I know Unity, what is a prefab here": "unity.md",
            "dlss from a script": "engine/nvidia.md#from-a-script",
            "text does not fit on the button": "playing.md#can-everything-be-read-and-clicked",
            "swim and floating objects": "open-worlds.md#water",
            "script_node_missing": "writing-games.md#mistakes-in-a-scene",
            "how do I put my game on a macbook": "export.md#the-game-on-a-mac",
            "grenade explosion breaks crates": "gameplay.md#things-that-break",
            "wind in the leaves": "engine/instance-culling.md#trees-in-the-wind",
            "dig a hole in the terrain": "open-worlds.md#caves-and-digging",
            "guards take cover": "gameplay.md#places-to-use-and-finding-a-good-one",
            "split up work over cpu threads": "every-computer.md#use-all-cores-of-the-processor",
            "shader compile stutter": "engine/shaders.md",
            "import a texture from the internet": "materials.md#pictures-from-somewhere-else",
            "which variables had what value when it crashed": "problems.md#what-the-variables-held",
            "wait until the player reaches the goal": "playing.md#until-something-happens",
            "compare claude and gpt on the same job": "tasks.md",
            "make a game without a window server": "playing.md#without-a-graphics-card",
            "accept a mission from a villager": "gameplay.md#quests",
            "laptop with integrated graphics": "every-computer.md",
            "drag and drop items": "gameplay.md#carrying-things",
            "what must always be true during the game": "testing.md#rules-that-always-hold",
            "change the title icon of the window": "export.md#name-icon-and-version",
            "poison that hurts every second": "gameplay.md#values-effects-and-abilities",
            "seated villagers on benches": "gameplay.md#places-to-use-and-finding-a-good-one",
            "why can't I see my sprite": "debugging.md#why-can-t-i-see-it",
            "my sprite is not visible": "debugging.md#why-can-t-i-see-it",
            "collision not detected": "debugging.md#why-can-t-i-see-it",
            "area2d body_entered not firing": "debugging.md#why-can-t-i-see-it",
            "which line changes my variable": "debugging.md#which-line-changes-it",
        }
        for question, wanted in questions.items():
            found = [s["id"].removeprefix("docs/") for s in run("docs", *question.split())["data"]["sections"]]
            self.assertEqual(len(found), 3, question)
            self.assertTrue(any(f.startswith(wanted) for f in found), (question, wanted, found))
        self.assertEqual(codes(run("docs", "zzzqqq")), ["nothing_found"])

    def test_docs_are_found(self) -> None:
        self.assertIn("docs/engine/instance-culling.md", run("docs", "trees", "in", "the", "wind")["data"]["sections"][0]["id"])

    def test_network(self) -> None:
        network = [{"weights": [[1.0, 2.0]], "bias": [0.5]}, {"weights": [[2.0]], "bias": [-1.0]}]
        self.assertAlmostEqual(compute(network, [0.1, -0.2])[0], 2 * 0.197375 - 1, places=5)

    def test_misspelled_steps_are_refused(self) -> None:
        for good in ({}, {"frames": 3, "actions": ["jump"], "keys": ["A"], "mouse": {"x": 1, "click": "left"}, "image": True}, {"cmd": "reset", "seed": 3}, {"cmd": "state", "nodes": False}, {"actions": {"jump": True}, "mouse": {"hold": "right"}}, {"until": {"score": 1, "player:x": {">": 1, "<": 5}}}, {"cmd": "save", "name": "a"}, {"gamepad": {"buttons": ["a"], "left": [0.5, -1], "right_trigger": 1}, "type": "Ann", "changes": True}, {"mouse": {"double": "left", "wheel": -3}}):
            self.assertEqual(wrong_step(good), "", good)
        for wrong in ({"action": ["jump"]}, {"actions": "jump"}, {"frames": 0}, {"mouse": {"click": "lefft"}}, {"cmd": "restart"}, {"cmd": "reset", "frames": 3}, {"cmd": []}, {"frames": True}, {"frames": 40000}, {"limit": None}, {"image": "yes"}, {"actions": {"jump": None}}, {"actions": {"jump": float("nan")}}, {"actions": [None]}, {"keys": [3]}, {"mouse": {"x": "3"}}, {"mouse": {"click": None}}, {"mouse": {"hold": []}}, {"until": {}}, {"expect": ["score"]}, {"expect": {"score": {"~": 1}}}, {"until": {"score": {">": "1"}}}, {"gamepad": ["a"]}, {"gamepad": {"button": ["a"]}}, {"gamepad": {"left": [1]}}, {"gamepad": {"left": 1}}, {"mouse": {"wheel": 0.5}}, {"mouse": {"double": True}}, {"type": 3}, {"changes": 1}):
            self.assertNotEqual(wrong_step(wrong), "", wrong)

    def test_a_scene_in_a_few_lines(self) -> None:
        path = str(REPO / "templates" / "2d")
        lines = run("tree", path)["data"]["tree"]
        self.assertEqual(lines[:3], ["Main (Node2D, res://main.gd)", "  Background (ColorRect)", "  Coins (Node2D)"])
        shape = run("tree", path, "main.tscn", "--node", "Main/Player/Shape")["data"]["node"]
        self.assertEqual(shape["properties"], {"shape": {"type": "CircleShape2D", "radius": "12.0"}})
        self.assertIn('Did you mean "Player/Shape"?', run("tree", path, "main.tscn", "--node", "Shape")["problems"][0]["hint"])
        for scene, code in (("nothing.tscn", "scene_not_found"), ("../3d/main.tscn", "outside_project"), ("main.gd", "scene_not_found")):
            self.assertEqual(codes(run("tree", path, scene)), [code])

    def test_templates_can_be_played_with_keys_arrows_and_a_gamepad(self) -> None:
        for template in ("2d", "platformer", "complete", "3d", "world", "balance"):
            for name, held in run("input", str(REPO / "templates" / template))["data"]["actions"].items():
                if not name.startswith("ui_"):
                    self.assertTrue(held.get("gamepad"), (template, name))
                    self.assertTrue(name in ("jump", "pause", "drift", "look") or {"Left", "Right", "Up", "Down"} & set(held["keys"]), (template, name))

    def test_reading_csharp(self) -> None:
        text = """using Godot;
#if TOOLS
#endif
namespace Game;

/* class Wrong { */
public static class Ways { public static void Shake(this Node3D node, float much) { } }

// Somebody who walks. More about that.
[GlobalClass, Icon("res://a;b{.svg")]
public partial class Walker<T> : Godot.CharacterBody2D, IHurt
{
	public enum Mood { Calm, Angry }
	const int MOST = 4;
	private readonly Dictionary<string, List<int>> _found = new() { { "}", null } };
	/// <summary>Meters in a second. Not more.</summary>
	[Export(PropertyHint.Range, "0,9")]
	public float Speed { get => _speed; set { _speed = value; Changed(); } }
	[Signal] public delegate void FellEventHandler(Node3D from, int[] where);
	event System.Action Done;
	public Walker() { }
	public override async void _Ready()
	{
		var label = GetNode<Label>("Hud/Score"); this.GetNode("%Bar"); other.GetNode("Not"); GetNode(name);
		label.Text = $"{Tr("a")} {{x}} {Speed:0.0}"; char c = '"'; // GetNode("Comment")
		if (Input.IsActionPressed("run") && Input.GetVector("a", "b", "c", "d") != Vector2.Zero) InputMap.AddAction("own");
		GD.Load<PackedScene>("res://foe.tscn").Instantiate(); string s = @"C:\\dir""x"; string raw = \"\"\"say "hi" { \"\"\";
		return Inner(3);
	}
	int Inner(int n) => n switch { 1 => 2, _ => 3 };
	class Deep { void Hidden() { } }
}
interface IHurt { void Hurt(); }
"""
        self.assertEqual(csharp.types(text), {"Ways", "Shake", "Walker", "Mood", "Deep", "IHurt", "FellEventHandler"})
        text = text.replace("public static class Ways { public static void Shake(this Node3D node, float much) { } }", "")
        self.assertEqual(csharp.of_class(text), ("Walker", "CharacterBody2D"))
        self.assertEqual([m[:2] + m[3:] for m in csharp.members(text)], [
            ("enum", "Mood", "Mood { Calm, Angry }", ""), ("const", "MOST", "int MOST = 4", ""), ("var", "_found", "Dictionary<string, List<int>> _found = new()", ""), ("export", "Speed", "float Speed", "Meters in a second."),
            ("signal", "Fell", "Fell(Node3D from, int[] where)", ""), ("var", "Done", "System.Action Done", ""), ("func", "Walker", "Walker()", ""), ("func", "_Ready", "void _Ready()", ""), ("func", "Inner", "int Inner(int n)", ""), ("class", "Deep", "class Deep", ""),
        ])
        self.assertEqual({text.split("\n")[line - 1].count(name) > 0 for _, name, line, _, _ in csharp.members(text)}, {True})
        script = csharp.read(text)
        self.assertEqual([path for path, _ in script.nodes], ["Hud/Score", "%Bar"])
        self.assertEqual(([name for name, _ in script.actions], script.adds, [path for path, _ in script.loads], script.instantiates), (["run", "a", "b", "c", "d"], {"own"}, ["res://foe.tscn"], True))
        self.assertTrue({"text", "Text"} <= script.sets)
        self.assertEqual(sorted(script.functions), ["Hidden", "Hurt", "Inner", "Walker", "_Ready"])
        self.assertEqual([csharp.pascal(name) for name in ("move_and_slide", "_physics_process", "x", "BodyEntered")], ["MoveAndSlide", "_PhysicsProcess", "X", "BodyEntered"])
        folder = Path("/game") if os.name != "nt" else Path("C:/game")
        self.assertEqual([csharp.inside(str(folder / name), folder) for name in ("a/Foe.cs", ".godot/mono/x.cs")] + [csharp.inside("/root/godot/Node.cs", folder)], ["res://a/Foe.cs", "", ""])

    @unittest.skipUnless(browser.find(), "no browser")
    def test_looking_at_a_page(self) -> None:
        """With pages that do what the one of Godot does, without a game."""
        starts = "const flat = document.getElementById('canvas').getContext('2d'); document.getElementById('status').remove();"
        pages = {
            "good": f"<script>{starts} flat.fillStyle = 'red'; flat.fillRect(0, 0, 9, 9); console.error('ERROR: It fell.'); console.error('   at: fall (res://cat.gd:3)');</script>",
            "empty": f"<script>{starts} nothing();</script><script src='gone.js'></script>",
            "stopped": "<script>document.getElementById('status-notice').textContent = 'No WebGL here'; document.getElementById('status-notice').style.display = 'block';</script>",
            "blind": "<script>document.getElementById('status-notice').innerText = 'Error\\nThe following features required to run Godot projects on the Web are missing:\\nWebGL2 - Check web browser configuration and hardware support'; document.getElementById('status-notice').style.display = 'block';</script>",
        }

        def look(name: str) -> tuple[Result, bool]:
            result = Result("export")
            with tempfile.TemporaryDirectory() as folder:
                (Path(folder) / "index.html").write_text("<!doctype html><html><head></head><body><canvas id=canvas></canvas><div id=status><div id=status-notice style='display: none'></div></div>" + pages[name], encoding="utf-8")
                tried = browser.look(result, Path(folder), Path(folder) / "web.png", Log(result, Path(folder)))
                self.assertEqual((Path(folder) / "web.png").is_file(), name in ("good", "empty"))
            return result, tried

        with ThreadPoolExecutor(3) as together:
            good, empty, stopped, blind = together.map(look, pages)
        self.assertTrue(good[1] and empty[1] and stopped[1])
        self.assertEqual([(p["message"], p["file"], p["line"]) for p in good[0].problems], [("It fell.", "res://cat.gd", 3)])
        self.assertEqual([p["code"] for p in empty[0].problems], ["export_doesnt_run", "export_doesnt_run", "plain_picture"], empty[0].problems)
        self.assertIn("gone.js", empty[0].problems[1]["message"])
        self.assertIn("No WebGL here", stopped[0].problems[0]["message"])
        self.assertEqual((blind[1], [(p["code"], p["severity"]) for p in blind[0].problems]), (False, [("browser_failed", "warning")]))  # The game can't help that.
        for given, found in (("", []), ("no-such-browser", [])):
            with unittest.mock.patch.dict(os.environ, {"BOULDERCAT_BROWSER": given}):
                self.assertEqual(browser.find(), found)
        with unittest.mock.patch.dict(os.environ, {"BOULDERCAT_BROWSER": sys.executable}):  # Opens no page.
            result = Result("export")
            self.assertFalse(browser.look(result, REPO, REPO / "never.png", Log(result, REPO)))
            self.assertEqual([(p["code"], p["severity"]) for p in result.problems], [("browser_failed", "warning")])

    @unittest.skipIf(os.name == "nt", "no head")
    def test_reading_only_the_beginning(self) -> None:
        found = subprocess.run(f"{shlex.quote(sys.executable)} {shlex.quote(str(REPO / 'bouldercat'))} docs | head -n 1", shell=True, capture_output=True, encoding="utf-8")
        self.assertEqual((found.stdout, found.stderr), ("{\n", ""))

    def test_files_that_nothing_uses(self) -> None:
        for game in [*(REPO / "templates").iterdir(), *(REPO / "examples").iterdir()]:
            if (game / "project.godot").exists():
                self.assertEqual(unused(game), {"unused": [], "maybe_unused": [], "only_in_tests": []}, game.name)
        with tempfile.TemporaryDirectory() as folder:
            game = Path(folder)
            files = {
                "project.godot": 'config_version=5\n\n[application]\n\nrun/main_scene="uid://main1"\n\n[internationalization]\n\nlocale/translations=PackedStringArray("res://words.nl.translation")\n',
                "main.tscn": '[gd_scene format=3 uid="uid://main1"]\n\n[ext_resource type="Script" uid="uid://hero1" path="res://moved_away.gd" id="1"]\n[ext_resource type="PackedScene" path="res://car.glb" id="2"]\n',
                "hero.gd": 'extends "base/base.gd"\n\nvar foe: Foe\nvar level := load("res://levels/%d.tscn" % 3)\nvar all := DirAccess.get_files_at("res://enemies/")\nvar one := "bosses/%s.tres"\n# var old := load("res://old.gd")\n',
                "hero.gd.uid": "uid://hero1\n", "base/base.gd": "extends Node\n\nconst SUN = preload(\"sun.gdshader\")\n", "base/sun.gdshader": '#include "light.gdshaderinc"\n', "base/light.gdshaderinc": "\n",
                "foe.gd": "@tool\nclass_name Foe\nextends Node\n", "words.csv": "keys,nl\n", "car.glb": "x", "car.glb.import": '"use_external/path": "res://paint.tres"', "paint.tres": "[gd_resource]\n",
                "levels/3.tscn": '[gd_scene format=3]\n\n[ext_resource type="Texture2D" path="res://sky.png" id="1"]\n', "levels/try.tscn": "[gd_scene format=3]\n", "sky.png": "x", "enemies/slime.tscn": "[gd_scene format=3]\n", "data/bosses/big.tres": "[gd_resource]\n",
                "old.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://old.gd" id="1"]\n', "old.gd": "extends Node\n", "baked/map.res": "RSCC....", "baked/a.png": "x", "main2.gd": 'extends Node\n\nvar map := load("baked/map.res")\n',
                "test_foe.gd": 'extends BouldercatTest\n\nconst DUMMY = preload("dummy.gd")\n', "dummy.gd": "extends Node\n", "addons/theirs/left.gd": "extends Node\n", "README.md": "![A picture](shown.png)\n", "shown.png": "x", "build.py": "",
            }
            for name, text in files.items():
                (game / name).parent.mkdir(parents=True, exist_ok=True)
                (game / name).write_bytes(text.encode())
            found = unused(game)
            self.assertEqual([f["file"][6:] for f in found["unused"]], ["baked/a.png", "baked/map.res", "levels/try.tscn", "main2.gd", "old.gd", "old.tscn"])
            self.assertEqual({f["file"][6:]: f["only_used_by"] for f in found["unused"] if "only_used_by" in f}, {"baked/map.res": ["res://main2.gd"], "old.gd": ["res://old.tscn"]})
            self.assertEqual({f["file"][6:]: f["because"] for f in found["maybe_unused"]}, {
                "levels/3.tscn": 'hero.gd:4 has "res://levels/%d.tscn"', "sky.png": "levels/3.tscn uses it", "enemies/slime.tscn": 'hero.gd:5 has "res://enemies/"', "data/bosses/big.tres": 'hero.gd:6 has "bosses/%s.tres"',
            })
            self.assertEqual(found["only_in_tests"], ["res://dummy.gd"])
            (game / "hero.gd").write_text('extends Node\n\nvar other := Main2.new()\n', encoding="utf-8")
            (game / "main2.gd").write_text("class_name Main2\n" + files["main2.gd"], encoding="utf-8")
            self.assertIn({"file": "res://baked/a.png", "because": "baked/map.res is compressed, and may lead to what is next to it"}, unused(game)["maybe_unused"])

    def test_understanding_a_game(self) -> None:
        whole = run("outline", str(REPO / "templates" / "shooter"))
        self.assertLess(len(json.dumps(whole["data"])), 9000)
        self.assertEqual(whole["data"]["scripts"]["res://player.gd"]["is"], "Player extends CharacterBody3D")
        self.assertIn("eyes() -> Vector3", whole["data"]["scripts"]["res://player.gd"]["functions"])
        self.assertIn("Adapt", whole["data"]["autoloads"])
        with tempfile.TemporaryDirectory() as folder:
            game = Path(folder)
            (game / "actors").mkdir()
            (game / "project.godot").write_text('config_version=5\n\n[application]\n\nconfig/name="Cats"\nrun/main_scene="res://main.tscn"\n\n[autoload]\n\nScore="*res://score.gd"\n\n[input]\n\njump={\n"deadzone": 0.2,\n"events": []\n}\n', encoding="utf-8")
            (game / "score.gd").write_text("extends Node\n\nvar points := 0\n", encoding="utf-8")
            (game / "actors" / "cat.gd").write_text(
                "class_name Cat\nextends CharacterBody2D\n## Runs and jumps. More is not needed here.\n\nsignal hurt(by: Node2D)\n\n@export var lives := 9: # As cats have.\n\tset(value):\n\t\tlives = value\n\n\n"
                "## Takes a life. The rest of this isn't shown.\nfunc hit(\n\t\tby: Node2D, much := 1) -> bool:\n\tlives -= much\n\thurt.emit(by)\n\tScore.points += 1\n\treturn lives > 0\n\n\nfunc _physics_process(_delta: float) -> void:\n\tif Input.is_action_pressed(\"jump\"):\n\t\t$Tail.hide()\n", encoding="utf-8")
            (game / "dog.gd").write_text('extends Area2D\n\n\nclass Bite:\n\tvar much := 2\n\n\nfunc hit() -> void:\n\tpass\n\n\nfunc _on_body_entered(body: Node2D) -> void:\n\tif body is Cat:\n\t\t(body as Cat).hit(self) # hit\n\tprint("hit")\n', encoding="utf-8")
            (game / "actors" / "cat.tscn").write_text('[gd_scene format=3]\n\n[ext_resource type="Script" path="res://actors/cat.gd" id="1"]\n\n[node name="Cat" type="CharacterBody2D" groups=["pets"]]\nscript = ExtResource("1")\nlives = 7\n\n[node name="Tail" type="Node2D" parent="."]\n', encoding="utf-8")
            (game / "main.tscn").write_text('[gd_scene format=3]\n\n[ext_resource type="PackedScene" path="res://actors/cat.tscn" id="1"]\n[ext_resource type="Script" path="res://dog.gd" id="2"]\n\n[node name="Main" type="Node2D"]\n\n[node name="Tom" parent="." instance=ExtResource("1")]\n\n[node name="Dog" type="Area2D" parent="."]\nscript = ExtResource("2")\n\n[connection signal="hurt" from="Tom" to="Dog" method="hit"]\n', encoding="utf-8")
            whole = run("outline", str(game))["data"]
            self.assertEqual((whole["main_scene"], whole["autoloads"], whole["input"]), ("res://main.tscn", {"Score": "res://score.gd"}, ["jump"]))
            self.assertEqual(whole["scripts"]["res://actors/cat.gd"], {"is": "Cat extends CharacterBody2D", "about": "Runs and jumps.", "signals": ["hurt(by: Node2D)"], "exports": ["lives := 9"], "functions": ["hit(by: Node2D, much := 1) -> bool"], "lines": 24})
            self.assertEqual(whole["scenes"]["res://main.tscn"], "Node2D, 3 nodes; scripts dog.gd; uses actors/cat.tscn")
            for given in ("actors/cat.gd", "res://actors/cat.gd", "Cat"):
                one = run("outline", str(game), given)["data"]
                self.assertEqual(one["functions"], ["13: hit(by: Node2D, much := 1) -> bool  # Takes a life.", "21: _physics_process(_delta: float) -> void"])
                self.assertEqual((one["on_nodes"], one["used_by"]), (["actors/cat.tscn: the root", "main.tscn: Tom"], ["res://actors/cat.tscn", "res://dog.gd"]))
            self.assertEqual(run("outline", str(game), "actors/dog.gd")["problems"][0]["hint"], 'Did you mean "dog.gd"?')

            def places(name: str, kind: str) -> list[tuple[object, ...]]:
                return [(p["file"][6:], p.get("line"), p.get("what", p.get("in")), p.get("sure", True)) for p in run("find", str(game), name)["data"][kind]]

            self.assertEqual(places("hit", "made"), [("actors/cat.gd", 13, "function", True), ("dog.gd", 8, "function", True)])
            self.assertEqual(places("hit", "used"), [("main.tscn", 13, None, True), ("dog.gd", 14, "_on_body_entered", False), ("dog.gd", 15, "_on_body_entered", False)])
            self.assertEqual(places("lives", "used"), [("actors/cat.gd", 9, None, True), ("actors/cat.gd", 15, "hit", True), ("actors/cat.gd", 18, "hit", True), ("actors/cat.tscn", 7, None, True)])
            self.assertEqual(places("Cat", "made"), [("actors/cat.gd", 1, "class", True), ("actors/cat.tscn", 5, "node", True)])
            self.assertEqual(places("Tail", "used"), [("actors/cat.gd", 23, "_physics_process", True)])
            self.assertEqual(places("cat.tscn", "used"), [("main.tscn", 8, None, True)])
            self.assertEqual((places("jump", "made"), places("jump", "used")), ([("project.godot", None, "input action", True)], [("actors/cat.gd", 22, "_physics_process", True)]))
            self.assertEqual((places("Score", "made"), places("pets", "made")), ([("project.godot", None, "autoload", True)], [("actors/cat.tscn", 5, "group", True)]))
            self.assertEqual(run("find", str(game), "Cat.lifes")["problems"][0]["hint"], 'Did you mean "lives"?')

    def test_moving_files(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            game = Path(folder) / "game"
            files = {
                "project.godot": 'config_version=5\n\n[application]\n\nrun/main_scene="res://main.tscn"\n\n[autoload]\n\nGame="*res://game.gd"\n',
                "main.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" uid="uid://abc" path="res://player.gd" id="1"]\n\n[node name="Main" type="Node"]\nscript = ExtResource("1")\n',
                "player.gd": 'extends "base/base.gd"\n\nconst COIN = preload("things/coin.tscn")\nvar a := "res://player.gd.txt"\nvar b := load("base/base.gd")\n# See res://player.gd.\n',
                "player.gd.uid": "uid://abc\n",
                "base/base.gd": 'extends Node\n\nconst OTHER = preload("../player.gd")\n\nfunc level(n: int) -> String:\n\treturn "res://levels/%d.tscn" % n\n\nfunc own() -> String:\n\treturn "res://levels/" + name\n',
                "game.gd": "extends Node\n", "things/coin.tscn": "[gd_scene format=3]\r\n", "levels/1.tscn": "[gd_scene format=3]\n", "levels/list.txt": "res://levels/1.tscn\n",
                "levels/sky.png.import": 'source_file="res://levels/sky.png"\n', "levels/sky.png": "x", "old.mesh": "RSRC res://game.gd", "sun.gdshader": '#include "light.gdshaderinc"\n', "light.gdshaderinc": "\n",
                "cat/cat.gltf": '{"buffers": [{"uri": "cat.bin"}, {"uri": "data:x;base64,AA=="}], "images": [{"uri": "big%20eyes.png"}]}', "cat/cat.bin": "x", "cat/big eyes.png": "x",
                "cat/box.obj": "mtllib box.mtl\r\nv 1 2 3\r\n", "cat/box.mtl": "newmtl a\nmap_Kd -s 1 1 big eyes.png\n",
            }
            for name, text in files.items():
                (game / name).parent.mkdir(parents=True, exist_ok=True)
                (game / name).write_bytes(text.encode())

            def read(name: str) -> str:
                return (game / name).read_bytes().decode()

            answer = run("move", str(game), "player.gd", "res://actors/hero.gd", "--dry-run")
            self.assertEqual([c["file"] for c in answer["data"]["changed"]], ["res://base/base.gd", "res://main.tscn", "res://actors/hero.gd"])
            self.assertEqual({n: read(n) for n in files}, files)
            self.assertTrue(run("move", str(game), "player.gd", "actors/hero.gd")["ok"])
            self.assertEqual(read("actors/hero.gd"), 'extends "../base/base.gd"\n\nconst COIN = preload("../things/coin.tscn")\nvar a := "res://player.gd.txt"\nvar b := load("base/base.gd")\n# See res://actors/hero.gd.\n')
            self.assertEqual(read("actors/hero.gd.uid"), "uid://abc\n")
            self.assertIn('uid="uid://abc" path="res://actors/hero.gd"', read("main.tscn"))
            self.assertIn('preload("../actors/hero.gd")', read("base/base.gd"))
            self.assertFalse((game / "player.gd").exists() or (game / "player.gd.uid").exists())
            # A file out of a folder whose name a script uses, and then that folder itself.
            answer = run("move", str(game), "levels/1.tscn", "first.tscn")
            self.assertEqual([(p["code"], p["line"]) for p in answer["problems"]], [("path_built", 6), ("path_built", 9)])
            self.assertEqual(read("levels/list.txt"), "res://first.tscn\n")
            answer = run("move", str(game), "levels", "worlds/")
            self.assertEqual((answer["problems"], answer["data"]["to"]), ([], "res://worlds/levels"))
            self.assertIn('"res://worlds/levels/%d.tscn" % n', read("base/base.gd"))
            self.assertIn('"res://worlds/levels/" + name', read("base/base.gd"))
            self.assertEqual(read("worlds/levels/sky.png.import"), 'source_file="res://worlds/levels/sky.png"\n')
            (game / "small.res").write_bytes(b"RSCC x")
            answer = run("move", str(game), "game.gd", "state.gd")
            self.assertEqual([(p["code"], p.get("file")) for p in answer["problems"]], [("path_in_binary", "res://old.mesh"), ("path_not_seen", None)])
            self.assertIn("res://small.res", answer["problems"][1]["message"])
            (game / "small.res").unlink()
            self.assertIn('Game="*res://state.gd"', read("project.godot"))
            # What models say about their pictures.
            run("move", str(game), "cat/big eyes.png", "pictures/two eyes.png")
            self.assertIn('{"uri": "cat.bin"}, {"uri": "data:x;base64,AA=="}], "images": [{"uri": "../pictures/two%20eyes.png"}]', read("cat/cat.gltf"))
            self.assertEqual(read("cat/box.mtl"), "newmtl a\nmap_Kd -s 1 1 ../pictures/two eyes.png\n")
            run("move", str(game), "cat/box.obj", "boxes/")
            self.assertEqual(read("boxes/box.obj"), "mtllib ../cat/box.mtl\r\nv 1 2 3\r\n")
            run("move", str(game), "sun.gdshader", "shaders/")
            self.assertEqual(read("shaders/sun.gdshader"), '#include "../light.gdshaderinc"\n')
            for given, code in ((("nothing.gd", "a.gd"), "file_not_found"), (("state.gd", "actors/hero.gd"), "file_exists"), (("state.gd", "../state.gd"), "outside_project"), (("../x.gd", "x.gd"), "outside_project"),
                                (("state.gd", "state.tscn"), "usage"), (("actors", "actors/more"), "usage"), (("project.godot", "a.godot"), "usage"), (("state.gd", "state.gd"), "usage"), ((".", "a"), "outside_project")):
                before = sorted(p for p in game.rglob("*"))
                self.assertEqual(codes(run("move", str(game), *given)), [code], given)
                self.assertEqual(sorted(p for p in game.rglob("*")), before)

    def test_choices_for_the_graphics_card(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "project.godot"
            for before in ('config_version=5\n', 'config_version=5\n\n[rendering]\n\nrenderer/rendering_method="mobile"\n\n[zzz]\n\na=1\n', "config_version=5\r\n\r\n[rendering]\r\n"):
                path.write_bytes(before.encode())
                graphics.write_choices(path.parent, graphics.read_choices("rays=on, upscaler=quality,extra_frames=3"))
                text = path.read_bytes().decode()
                self.assertEqual("\r\n" in before, "\r\n" in text)
                section = next(s for s in parse(text.replace("\r\n", "\n")) if s.kind == "rendering")
                values = {n: v for n, v, _ in section.properties}
                self.assertEqual((values["ray_tracing/enabled"], values["upscaling/mode"], values["upscaling/extra_frames"]), ("true", "2", "3"))
                graphics.write_choices(path.parent, graphics.read_choices("upscaler=off"))
                self.assertIn("upscaling/mode=0", path.read_text())
                graphics.write_choices(path.parent, graphics.read_choices("rays=off,upscaler=auto,extra_frames=auto"))
                self.assertNotIn("upscaling", path.read_text())
                self.assertNotIn("ray_tracing", path.read_text())
                self.assertEqual("mobile" in before, "mobile" in path.read_text())
        for wrong in ("rays", "rays=maybe", "nonsense=on"):
            with self.assertRaises(Stop):
                graphics.read_choices(wrong)

    def test_input_actions(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            game = Path(folder) / "game"
            run("new", str(game))
            before = (game / "project.godot").read_text(encoding="utf-8")
            made = run("input", str(game), "jump", "--keys", "space,W,arrow up", "--mouse", "left", "--gamepad", "a,left_stick_up")
            self.assertEqual(made["data"]["actions"], {"jump": {"keys": ["Space", "W", "Up"], "mouse": ["left"], "gamepad": ["a", "left_stick_up"]}})
            run("input", str(game), "jump", "--keys", "J")
            self.assertEqual(run("input", str(game))["data"]["actions"]["jump"], {"keys": ["J"]})
            self.assertTrue(run("input", str(game), "jump", "--remove")["ok"])
            self.assertEqual((game / "project.godot").read_text(encoding="utf-8"), before)
            self.assertIn('"Escape"', run("input", str(game), "stop", "--keys", "Escpe")["problems"][0]["hint"])
            self.assertIn('"move_left"', run("input", str(game), "move_lft")["problems"][0]["hint"])

    def test_no_network_is_explained(self) -> None:
        with tempfile.TemporaryDirectory() as folder, unittest.mock.patch.object(engine, "STATE", Path(folder)), unittest.mock.patch("urllib.request.urlopen", side_effect=OSError("no route")), \
                unittest.mock.patch.object(engine, "host", return_value="linux"), unittest.mock.patch("platform.machine", return_value="x86_64"):  # Not every computer has a pinned download.
            self.assertEqual(codes(run("setup", "--official")), ["download_failed"])
            self.assertEqual([p for p in Path(folder).rglob("*") if p.is_file()], [])

    def test_setup_takes_the_download_for_this_computer(self) -> None:
        for system, machine, program in (("Linux", "aarch64", "linux.arm64"), ("Windows", "AMD64", "win64.exe"), ("Darwin", "arm64", "Godot.app/Contents/MacOS/Godot"), ("Darwin", "x86_64", "Godot.app/Contents/MacOS/Godot")):
            packed = io.BytesIO()
            with zipfile.ZipFile(packed, "w") as archive:
                entry = zipfile.ZipInfo(program if system == "Darwin" else f"Godot_v4.8-stable_{program}")
                entry.create_system, entry.external_attr = 3, 0o100755 << 16
                archive.writestr(entry, "engine")
            pins = {name: {**pin, "sha512": hashlib.sha512(packed.getvalue()).hexdigest()} for name, pin in engine.UPSTREAM["godot"]["downloads"].items()}
            with self.subTest(system=system, machine=machine), tempfile.TemporaryDirectory() as folder, unittest.mock.patch.object(engine, "STATE", Path(folder)), \
                    unittest.mock.patch.dict(engine.UPSTREAM["godot"], {"downloads": pins}), unittest.mock.patch("platform.system", return_value=system), \
                    unittest.mock.patch("platform.machine", return_value=machine), unittest.mock.patch.object(engine, "version", return_value="4.8"), \
                    unittest.mock.patch("urllib.request.urlopen", return_value=io.BytesIO(packed.getvalue())) as asked:
                answer = run("setup", "--official")
                self.assertTrue(answer["ok"], answer)
                made = Path(answer["data"]["engine"]["path"])
                self.assertTrue(made.as_posix().endswith(program), made)
                self.assertIn({"Linux": "linux.arm64", "Windows": "win64", "Darwin": f"macos.{machine}"}[system], asked.call_args[0][0])
                self.assertTrue(os.name == "nt" or os.access(made, os.X_OK))
                self.assertEqual([p.name for p in (Path(folder) / "godot").iterdir()], [made.relative_to(Path(folder) / "godot").parts[0]])

    def test_our_own_engine_goes_first(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            place, listed = Path(folder), {"tag": "engine-1", "editor": {}, "template": {}}
            for part, system in (("editor", "linux-x86_64"), ("template", "windows-x86_64")):
                with zipfile.ZipFile(place / f"{part}.zip", "w") as archive:
                    archive.writestr(part, "engine")
                    archive.writestr("licenses/godot.txt", "MIT")
                listed[part][system] = {"url": (place / f"{part}.zip").as_uri(), "sha512": hashlib.sha512((place / f"{part}.zip").read_bytes()).hexdigest(), "executable": part}
            with unittest.mock.patch.object(engine, "STATE", place / "state"), unittest.mock.patch.object(engine, "OURS", listed), \
                    unittest.mock.patch.object(engine, "version", return_value="4.8"), \
                    unittest.mock.patch("platform.system", return_value="Linux"), unittest.mock.patch("platform.machine", return_value="x86_64"):
                answer = run("setup")["data"]["engine"]
                self.assertEqual((answer["kind"], Path(answer["path"]).read_text()), ("bouldercat", "engine"))
                self.assertTrue((Path(answer["path"]).parent / "licenses/godot.txt").is_file())
                self.assertEqual(export.template("windows", "bouldercat").read_text(), "engine")
                with unittest.mock.patch.object(export, "Remote", side_effect=OSError("asked Godot")):
                    for platform_name, kind in (("windows", "godot"), ("linux", "bouldercat"), ("web", "bouldercat")):
                        with self.assertRaisesRegex(Stop, "asked Godot"):
                            export.template(platform_name, kind)
                with unittest.mock.patch.object(engine, "fetch", return_value=place) as asked:
                    self.assertEqual(run("setup", "--official")["data"]["engine"]["kind"], "godot")
                    self.assertIn("godotengine", asked.call_args[0][0]["url"])
                listed["editor"]["linux-x86_64"]["sha512"] = "wrong"
                shutil.rmtree(place / "state")
                self.assertEqual(codes(run("setup")), ["checksum_wrong"])

    def test_an_engine_that_does_not_start_is_explained(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            wrong = Path(folder) / "engine"
            wrong.write_text("nothing", encoding="utf-8")
            self.assertEqual(codes(run("doctor", "--engine", str(wrong)))[0], "engine_not_working")

    def test_an_engine_that_ends_while_it_starts_gets_another_try(self) -> None:
        bad = subprocess.CompletedProcess([], engine.BAD_START, "", "")
        good = subprocess.CompletedProcess([], 0, "4.8.stable.official\n", "")
        with unittest.mock.patch("bouldercat.engine.run", side_effect=[bad, good]):
            self.assertEqual(engine.version("godot"), "4.8.stable.official")
        with unittest.mock.patch("bouldercat.engine.run", return_value=bad) as tried, self.assertRaises(Stop):
            engine.version("godot")
        self.assertEqual(tried.call_count, 3)

    def test_a_game_that_ends_while_it_starts_gets_another_try(self) -> None:
        begin = subprocess.Popen
        for good, starts in ((3, 3), (4, 3)):  # At which start it goes well, and how many there are.
            with tempfile.TemporaryDirectory() as folder:
                (Path(folder) / "project.godot").write_text("", encoding="utf-8")
                count = Path(folder) / "count"
                code = f"import json, sys\nopen({str(count)!r}, 'a').write('x')\nif len(open({str(count)!r}).read()) < {good}: sys.exit(77)\nprint({MARK!r} + json.dumps({{'event': 'result', 'frames': 5}}))"
                result = Result("run")
                with unittest.mock.patch("bouldercat.project.BAD_START", 77), unittest.mock.patch("bouldercat.project.subprocess.Popen", side_effect=lambda command, **options: begin([sys.executable, "-c", code], **options)):
                    answer = Game("godot", Path(folder), {"mode": "run"}, result).finish(60)
                self.assertEqual(len(count.read_text(encoding="utf-8")), starts)
                self.assertEqual((answer, codes(result.as_dict())), ({"frames": 5}, []) if good == 3 else ({}, ["engine_stopped"]))

    def test_a_file_with_other_capitals(self) -> None:
        scene = '[gd_scene format=3]\n\n[ext_resource type="Script" uid="uid://a" path="res://Main.gd" id="1"]\n[ext_resource type="Script" path="res://other.gd" id="2"]\n\n[node name="Main" type="Node"]\nscript = ExtResource("1")\n'
        with tempfile.TemporaryDirectory() as folder:
            for name, text in (("main.gd", "extends Node\n"), ("other.gd", "extends Node\n"), ("main.tscn", scene), ("project.godot", "")):
                (Path(folder) / name).write_text(text, encoding="utf-8")
            with unittest.mock.patch.object(Path, "is_file", return_value=True):  # As on Windows and a Mac.
                problems = [p for p in scenes.Scenes(Path(folder)).compare({}) if p["code"] != "scene_unknown_type"]  # Without the engine no type is known.
                told = with_real_names([{"code": "a", "message": "a", "file": file} for file in ("res://Main.gd", "res://main.gd", "res://other.gd", "")], Path(folder), ["res://main.gd", "res://other.gd"])
            self.assertEqual([(p["code"], p["line"], p["hint"]) for p in problems], [("scene_file_capitals", 3, 'Did you mean "res://main.gd"?')])
            self.assertEqual([p["file"] for p in told], ["res://main.gd", "res://other.gd", ""])
            changes = fix._Repairs("godot", Path(folder)).of("res://main.tscn", problems)
            self.assertEqual([(c.line, c.new) for c in changes], [(3, ['[ext_resource type="Script" path="res://main.gd" id="1"]'])])

    def test_a_mistake_of_our_own_keeps_the_shape(self) -> None:
        with unittest.mock.patch("bouldercat.docs.docs", side_effect=KeyError("x")):
            answer = run("docs", "x")
        self.assertEqual((answer["ok"], codes(answer)), (False, ["internal_error"]))

    def test_mcp_without_its_folder(self) -> None:
        for arguments in (["--nonsense"], ["--root", str(REPO / "nothing")]):
            done = subprocess.run([sys.executable, str(REPO / "bouldercat"), "mcp", *arguments], stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
            self.assertEqual((done.returncode, done.stdout), (2, ""))
            self.assertNotIn("Traceback", done.stderr)

    def test_a_game_is_made_known_to_programs(self) -> None:
        with tempfile.TemporaryDirectory(prefix="bouldercat ") as folder:
            game = (Path(folder) / "game").resolve()
            run("new", str(game))
            page = (game / "AGENTS.md").read_text(encoding="utf-8")
            self.assertTrue(page.startswith("# game\n") and (game / "CLAUDE.md").is_file())
            for line in re.findall(r"(?m)^\S*bouldercat\"? .*$", page):
                parser().parse_args([w if w != "<class" else "Node" for w in shlex.split(line, comments=True)[1:]])  # Fails when an option doesn't exist.
            listed = run("connect", str(game))["data"]
            self.assertEqual({p["connected"] for p in listed["programs"].values()}, {False})
            # What somebody else wrote stays, and what we wrote before is replaced.
            (game / "AGENTS.md").write_text("# Mine\n\nThe cat is blue.\n\n" + page.partition("\n\n")[2].replace("api", "old") + "\nLast.\n", encoding="utf-8")
            (game / "CLAUDE.md").write_text("Mine.\n", encoding="utf-8")
            (game / ".codex").mkdir()
            (game / ".codex" / "config.toml").write_text('model = "x"\n\n[mcp_servers.bouldercat]\ncommand = "old"\nargs = []\n\n[mcp_servers.other]\ncommand = "y"\n', encoding="utf-8")
            (game / ".mcp.json").write_text('{"mcpServers": {"other": {"command": "y"}}}', encoding="utf-8")
            (game / ".zed").mkdir()
            (game / ".zed" / "settings.json").write_text("// Mine.\n{}", encoding="utf-8")
            answer = run("connect", str(game), "claude", "codex", "vscode", "opencode")
            self.assertEqual((answer["problems"], answer["data"]["written"]), ([], ["AGENTS.md", ".mcp.json", ".codex/config.toml", ".vscode/mcp.json", "opencode.json"]))
            self.assertGreater(answer["data"]["tools"], 15)
            page = (game / "AGENTS.md").read_text(encoding="utf-8")
            self.assertTrue(page.startswith("# Mine\n\nThe cat is blue.\n") and page.endswith("\nLast.\n") and " api " in page and " old " not in page)
            self.assertEqual((game / "CLAUDE.md").read_text(encoding="utf-8"), "Mine.\n")
            servers = json.loads((game / ".mcp.json").read_text(encoding="utf-8"))["mcpServers"]
            command = [servers["bouldercat"]["command"], *servers["bouldercat"]["args"]]
            self.assertEqual((command[-2:], servers["other"]), (["--root", str(game)], {"command": "y"}))
            self.assertEqual(json.loads((game / "opencode.json").read_text(encoding="utf-8"))["mcp"]["bouldercat"]["command"], command)
            toml = (game / ".codex" / "config.toml").read_text(encoding="utf-8")
            self.assertTrue(toml.startswith('model = "x"\n\n[mcp_servers.bouldercat]\n') and toml.endswith('\n\n[mcp_servers.other]\ncommand = "y"\n') and '"old"' not in toml, toml)
            if sys.version_info >= (3, 11):
                import tomllib

                known = tomllib.loads(toml)["mcp_servers"]["bouldercat"]
                self.assertEqual([known["command"], *known["args"]], command)
            self.assertEqual(run("connect", str(game), "claude", "codex", "vscode", "opencode")["data"]["written"], [])
            self.assertTrue(run("connect", str(game))["data"]["programs"]["codex"]["connected"])
            answer = run("connect", str(game), "zed")
            self.assertEqual(codes(answer), ["config_unreadable"])
            self.assertIn("context_servers", answer["problems"][0]["hint"])
            self.assertEqual((game / ".zed" / "settings.json").read_text(encoding="utf-8"), "// Mine.\n{}")
            self.assertEqual(codes(run("connect", str(game), "nonsense")), ["program_unknown"])

    def test_places_and_conditions_of_debug(self) -> None:
        for good in ("health", "health < 1", "velocity.x", "target.position.y > 3.5", 'state == "run" and not (a or b)', "items[0].name", "-x * 2 != y"):
            self.assertTrue(only_looks(good), good)
        for wrong in ("", "queue_free()", "a.free ()", "a[0]()", "(a)(b)", "x = 3 ; y", "a\nq", "$Player", '"\n"', "f(1)"):
            self.assertFalse(only_looks(wrong), wrong)
        with tempfile.TemporaryDirectory() as folder:
            script = Path(folder).resolve() / "a.gd"
            script.write_text("extends Node\n\nvar a := 1\n\n\nfunc one(\n\t\tb := \"(\",\n) -> void:\n\t# A remark.\n\n\ta = 2\n\tif a:\n\t\ta = 3\n\telse:\n\t\ta = 4\n\n\nstatic func two() -> int: return 2\n", encoding="utf-8")
            found = {where: Place(script.parent, f"a.gd:{where}") for where in ("one", "two", "6", "9", "13", "14", "18")}
            self.assertEqual({w: (p.line, p.function, p.begin) for w, p in found.items()}, {"one": (11, "one", 11), "two": (18, "two", 18), "6": (11, "one", 11), "9": (11, "one", 11), "13": (13, "one", 11), "14": (15, "one", 11), "18": (18, "two", 18)})
            for where in ("3", "99", "0", "three"):
                with self.assertRaises(Stop):
                    Place(script.parent, f"a.gd:{where}")

    def test_mcp_versions(self) -> None:
        server = Server(REPO, None)
        old = server.answer({"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}})
        self.assertEqual(old["result"]["protocolVersion"], "2025-06-18")
        new = server.answer({"id": 2, "method": "tools/list", "params": {"_meta": {"io.modelcontextprotocol/protocolVersion": "2026-07-28"}}})
        self.assertEqual(new["result"]["resultType"], "complete")
        self.assertEqual(server.answer({"id": 3, "method": "nonsense"})["error"]["code"], -32601)
        self.assertIsNone(server.answer({"method": "notifications/initialized"}))

    def test_mcp_says_what_a_value_should_be(self) -> None:
        server = Server(REPO, None)
        wrong = [
            ("shot", {"at": 3}, "at is a list, not 3."), ("shot", {"at": [1, "2"]}, 'at[1] is a number, not "2".'), ("shot", {"at": [1] * 9}, "at has at most 8 items, not 9."),
            ("shot", {"at": [-1]}, "at[0] is at least 0, not -1."), ("shot", {"strip": "yes"}, 'strip is true or false, not "yes".'), ("run", {"seconds": 0}, "seconds is more than 0, not 0."),
            ("run", {"seconds": 601}, "seconds is at most 600, not 601."), ("run", {"seed": True}, "seed is a whole number, not true."), ("api", {"words": ["Node"]}, 'words is a text, not ["Node"].'),
            ("new", {"folder": "x", "template": "4d"}, "template is one of: 2d, platformer, racing, shooter, multiplayer, complete, 3d, world, balance."), ("play_step", {"session": "game1", "actions": "jump"}, 'actions is a list or an object, not "jump".'),
            ("play_step", {"session": "game1", "actions": {"jump": "hard"}}, 'actions.jump is a number, not "hard".'), ("play_step", {"session": "game1", "mouse": {"click": "up"}}, "mouse.click is one of: left, right, middle."),
        ]
        for tool, arguments, message in wrong:
            answer = server.answer({"id": 1, "method": "tools/call", "params": {"name": tool, "arguments": arguments}})
            problem = answer["result"]["structuredContent"]["problems"][0]
            self.assertEqual((problem["code"], problem["message"]), ("usage", message))
        right = {"session": "game1", "frames": 2, "actions": {"left": 0.4}, "mouse": {"x": 1.5, "hold": "left"}, "until": {"score": {">": 1}}}
        answer = server.answer({"id": 1, "method": "tools/call", "params": {"name": "play_step", "arguments": right}})
        self.assertEqual(answer["result"]["structuredContent"]["problems"][0]["code"], "no_session")

    def test_mcp_stays_inside_its_folder(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder) / "root"
            root.mkdir()
            server = Server(root, None)
            outside = ["..", "../other", str(Path(folder).resolve()), "a/../../b"]
            try:
                (root / "link").symlink_to(folder)
                outside.append("link")
            except OSError:
                pass  # Windows without the right to make links.
            for path in outside:
                for tool, name in (("check", "project"), ("same", "project"), ("tune", "project"), ("ready", "project"), ("new", "folder"), ("play_start", "project"), ("train", "project"), ("task", "folder")):
                    more = {"train": {"axes": "jump"}, "tune": {"set": ["a.gd:A=1"]}, "task": {"action": "start", "name": "inventory"}}.get(tool, {})
                    answer = server.answer({"id": 1, "method": "tools/call", "params": {"name": tool, "arguments": {**more, name: path}}})
                    self.assertEqual(answer["result"]["structuredContent"]["problems"][0]["code"], "outside_root", (tool, path))
            for value in ("--output=/tmp/x", "; ls", "$(ls)"):
                answer = server.answer({"id": 1, "method": "tools/call", "params": {"name": "docs", "arguments": {"words": value}}})
                self.assertEqual(answer["result"]["structuredContent"]["command"], "docs")
            for command, arguments, code in (
                ("sound", ["../a.wav", "--make", "jump"], "outside_root"), ("sound", ["a.wav", "--recipe", "/etc/passwd"], "outside_root"), ("model", ["a", "--make=house", "--use=roof=../../b.tres"], "outside_root"),
                ("sound", ["a.wav", "--engine=/bin/sh"], "usage"), ("sound", ["a.wav", "--eng", "/bin/sh"], "usage"), ("rename", ["-x"], "usage"), ("export", [], "usage"),
            ):
                answer = server.answer({"id": 1, "method": "tools/call", "params": {"name": "more", "arguments": {"command": command, "arguments": arguments}}})
                self.assertEqual(answer["result"]["structuredContent"]["problems"][0]["code"], code, (command, arguments))

    def test_mcp_has_the_rest_of_the_commands_and_the_documentation(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            project = Path(folder) / "game"
            project.mkdir()
            (project / "project.godot").write_text("config_version=5\n", encoding="utf-8")
            (project / "a.gd").write_text("extends Node\nfunc _ready():\n\tvar x=1\n", encoding="utf-8")
            (project / "own.json").write_text('{"layers": [{"wave": "sine", "pitch": 440, "loud": [[0, 1], [0.2, 0]]}]}', encoding="utf-8")
            server = Server(Path(folder), None)

            def more(command: str, *arguments: str) -> dict:
                return server.answer({"id": 1, "method": "tools/call", "params": {"name": "more", "arguments": {"project": "game", "command": command, "arguments": list(arguments)}}})["result"]["structuredContent"]

            self.assertIn("jump", more("sound")["data"]["can_make"])
            self.assertTrue(more("sound", "sounds/jump.wav", "--make", "jump", "--seed=2")["ok"])
            self.assertTrue(more("sound", "sounds/own.wav", "--recipe", "own.json")["ok"])  # Seen from the project, not from where the server runs.
            self.assertTrue((project / "sounds" / "jump.wav").is_file() and (project / "sounds" / "own.wav").is_file())
            self.assertEqual(more("format")["data"]["changed"][0]["file"], "res://a.gd")
        pages = server.answer({"id": 1, "method": "resources/list"})["result"]["resources"]
        self.assertEqual((pages[0]["uri"], len(pages)), ("bouldercat://AGENTS.md", 1 + len(list((REPO / "docs").rglob("*.md")))))
        read = server.answer({"id": 1, "method": "resources/read", "params": {"uri": "bouldercat://docs/mcp.md"}})["result"]["contents"][0]
        self.assertEqual(read["text"], (REPO / "docs/mcp.md").read_text(encoding="utf-8"))
        for wrong in ("bouldercat://README.md", "bouldercat://docs/../README.md", "file:///etc/passwd", ""):
            self.assertIn("error", server.answer({"id": 1, "method": "resources/read", "params": {"uri": wrong}}), wrong)

    def test_a_signature_for_android(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            pem, apk = Path(folder) / "own" / "key.pem", Path(folder) / "game.apk"
            android.write_key(android.new_key("Tester", bits=1024), pem)
            key = android.read_key(pem)
            with zipfile.ZipFile(apk, "w") as archive:
                archive.writestr("one", b"1" * 3000000)
                archive.writestr("two", b"2")
            before = apk.read_bytes()
            android.sign(apk, key)
            after = apk.read_bytes()
            with zipfile.ZipFile(apk) as archive:  # What is in it can still be found.
                self.assertEqual((archive.testzip(), archive.read("two")), (None, b"2"))
            magic = after.index(b"APK Sig Block 42")
            self.assertEqual(after[magic + 16:magic + 20], b"PK\1\2")  # The list of files comes right after it.
            self.assertEqual(after[:3000000], before[:3000000])
            size = int.from_bytes(after[magic - 8:magic], "little")
            block = after[magic + 16 - size:magic]
            wrong = bytearray(before)
            wrong[2000000] ^= 1
            apk.write_bytes(wrong)
            android.sign(apk, key)
            self.assertNotIn(block, apk.read_bytes())  # One other bit gives another signature.

            text = pem.read_text(encoding="ascii")
            pem.write_text(text.partition("-----BEGIN CERTIFICATE")[0], encoding="ascii")
            with self.assertRaises(Stop):
                android.read_key(pem)
            with self.assertRaises(FileExistsError):  # A key is never written over.
                android.write_key(key, pem)

    def test_what_a_game_tells_about_itself(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            def about(text: str) -> dict:
                (Path(folder) / "project.godot").write_text(f"[application]\n\n{text}\n", encoding="utf-8")
                return export._about(Path(folder))

            found = about('config/name="Cats \\"and\\" Dogs"\nconfig/description="Two\nlines"\nconfig/version="1.2.3"')
            self.assertEqual((found["name"], found["title"], found["description"], found["version"], found["id"]), ('Cats "and" Dogs', "Cats_and_Dogs", "Two\nlines", "1.2.3", "org.bouldercat.catsanddogs"))
            self.assertEqual(about('config/name="2048"')["id"], "org.bouldercat.game2048")
            self.assertEqual(about('config/name="A"\nconfig/id="com.me.a"')["id"], "com.me.a")
            first, second = about('config/name="\u732b"')["id"], about('config/name="\u72ac"')["id"]
            self.assertNotEqual(first, second)  # Otherwise one would replace the other on a phone.
            self.assertRegex(first, r"^org\.bouldercat\.[a-z][0-9a-z]{7,}$")


    def test_trying_a_game_on_a_phone(self) -> None:
        started = "Godot Engine v4.8.stable\nVulkan 1.3.0 - Forward Mobile - Using Device #0: Phone\n"
        ends = "SCRIPT ERROR: Invalid call.\n   at: _ready (res://main.gd:7)\n"

        def play(log: str, *, alive: bool = True, said: str = "Success") -> tuple[Result, bool]:
            def answer(adb: str, *words: str, seconds: float = 60) -> tuple[str, bytes]:
                text = {"install": said, "logcat": log}.get(words[0], "123\n" if "date" in words or "pidof" in words and alive else "")
                return text, b"\x89PNG..." if "screencap" in words else text.encode()

            result = Result("export")
            with tempfile.TemporaryDirectory() as folder, unittest.mock.patch.object(android, "_call", answer), unittest.mock.patch("time.sleep"), unittest.mock.patch("time.monotonic", side_effect=range(0, 9999, 5)):
                tried = android.look(result, "adb", Path("game.apk"), "org.test", Path(folder) / "phone.png", Log(result, Path(folder)))
            return result, tried

        result, tried = play(started)
        self.assertEqual((tried, result.problems, result.data["drawn_with"][:10]), (True, [], "Vulkan 1.3"))
        self.assertIn("picture", result.data)
        result, tried = play(started + ends)
        self.assertEqual([(p["code"], p["file"], p["line"]) for p in result.problems], [("script_error", "res://main.gd", 7)])
        self.assertEqual([p["code"] for p in play(started, alive=False)[0].problems], ["export_doesnt_run"])
        self.assertEqual([p["code"] for p in play("")[0].problems], ["export_doesnt_run"])
        result, tried = play("", said="adb: failed to install game.apk: Failure [INSTALL_FAILED_UPDATE_INCOMPATIBLE: signatures do not match]")
        self.assertEqual((tried, result.problems[0]["code"]), (False, "phone_refused"))
        self.assertIn("--key", result.problems[0]["hint"])

        def connected(text: str) -> str:
            with tempfile.TemporaryDirectory() as folder, unittest.mock.patch.dict(os.environ, {"ANDROID_HOME": folder, "ANDROID_SERIAL": ""}), unittest.mock.patch.object(android, "_call", lambda *_: (text, b"")):
                program = Path(folder) / "platform-tools" / ("adb.exe" if os.name == "nt" else "adb")
                program.parent.mkdir()
                program.touch()
                return android.phone()

        self.assertIn("platform-tools", connected("List of devices attached\nemulator-5554\tdevice\n"))
        for text in ("List of devices attached\n", "x\nabc\tunauthorized\n", "x\none\tdevice\ntwo\tdevice\n"):
            with self.assertRaises(Stop) as caught:
                connected(text)
            self.assertEqual(caught.exception.code, "no_phone")

    def test_recipes_of_materials(self) -> None:
        for kind, (_, recipe) in materials.KINDS.items():
            texture.check(recipe)
            for pixels in (8, 16, 32, 64):
                small = texture.coarser(copy.deepcopy(recipe), pixels)
                texture.check(small)
                for layer in small["layers"]:
                    if layer.get("shape") == "bricks" and layer.get("shift") == 0.5:
                        self.assertEqual(layer["cells"][1] % 2, 0, (kind, pixels))
        wall = texture.colored(copy.deepcopy(materials.KINDS["brick"][1]), "#3050c0")
        self.assertEqual(wall["layers"][0], materials.KINDS["brick"][1]["layers"][0])  # The mortar.
        self.assertTrue(all(int(color[5:], 16) > int(color[1:3], 16) for color in wall["layers"][1]["colors"]))
        for recipe, word in (({"layers": []}, "meters"), ({"meters": 1, "layers": []}, "layers"), ({"meters": 1, "layers": [{"shape": "brik"}]}, "bricks"), ({"meters": 1, "layers": [{"color": "#ffffff"}]}, "colors"), ({"meters": 1, "layers": [{"colors": ["red"]}]}, "#8a4b32"),
                             ({"meters": 1, "layers": [{"shape": "spots", "width": 3}]}, "half"), ({"meters": 1, "layers": [{"where": {"from": 1}}]}, "rim"), ({"meters": 1, "layers": [{"cells": 0}]}, "256"), ({"meters": 1, "layers": [{"raise": float("nan")}]}, "number"), ({"meters": 1, "seed": 2, "layers": [{}]}, "seed")):
            with self.assertRaises(texture.Wrong) as caught:
                texture.check(recipe)
            self.assertIn(word, str(caught.exception))

    def test_recipes_of_models(self) -> None:
        for kind, (_, make) in model.KINDS.items():
            for seed in range(6):
                recipe = make(Random(seed), "#3366cc" if seed % 2 else "")
                model.check(json.loads(json.dumps(recipe)))
                self.assertEqual(json.loads(model._lines(recipe)), json.loads(json.dumps(recipe)))
            self.assertEqual(make(Random(1), ""), make(Random(1), ""), kind)
        box = {"shape": "box", "size": 1}
        for recipe, word in (({}, "parts"), ({"parts": []}, "1 to 500"), ({"parts": [{}]}, "no shape"), ({"parts": [{"shape": "cube"}]}, "box"), ({"parts": [{"shape": "box"}]}, "size"), ({"parts": [{**box, "size": [1, 0, 1]}]}, "more than 0"), ({"parts": [{**box, "radius": 1}]}, "taper"),
                             ({"parts": [{**box, "material": "glass"}]}, "materials"), ({"parts": [{**box, "color": "red"}]}, "#8a4b32"), ({"parts": [{**box, "repeat": 4}]}, "step"), ({"parts": [{**box, "mirror": "y"}]}, "xz"), ({"parts": [box, {"parts": [box, {**box, "at": 1}]}]}, "part 2.2 (box)"),
                             ({"parts": [{"shape": "plate", "depth": 1, "line": [[0, 0], [1, 1], [1, 0], [0, 1]]}]}, "cross"), ({"parts": [{"shape": "turned", "line": [[-1, 0], [1, 1]]}]}, "below 0"), ({"parts": [{"shape": "tube", "radius": 0.1, "line": [[0, 0, 0], [0, 0, 0]]}]}, "twice"), ({"parts": [box], "materials": {"a": {"shiny": 1}}}, "rough"),
                             ({"parts": [box], "bones": {"A": {"at": [0, 0, 0]}, "B": {"at": [0, 1, 0]}}}, "parent"), ({"parts": [{**box, "bone": "Arm"}], "bones": {"Body": {"at": [0, 0, 0]}}}, "Body"), ({"parts": [box], "clips": {"walk": {"seconds": 1}}}, "bones"),
                             ({"parts": [box], "bones": {"A": {"at": [0, 0, 0]}}, "clips": {"walk": {"seconds": 1, "turn": {"Leg": [0]}}}}, "no bone"), ({"parts": [box], "bones": {"A": {"at": [0, 0, 0]}}, "clips": {"walk": {"seconds": 1, "turn": [0]}}}, "by bone"), ({"parts": [box], "bones": {"A": {"at": [0, 0, 0]}}, "clips": {"walk": {"seconds": 1, "move": {"A": [1]}}}}, "in meters")):
            with self.assertRaises(model.Wrong) as caught:
                model.check(recipe)
            self.assertIn(word, str(caught.exception))

    def test_a_recipe_that_adds_to_a_kind(self) -> None:
        hat = {"shape": "cylinder", "radius": 0.2, "height": 0.1, "at": [0, 1.8, 0], "bone": "Head"}
        plain, more = model._kind("person", 3, ""), model._whole({"make": "person", "seed": 3, "parts": [hat], "clips": {"nod": {"seconds": 1, "turn": {"Head": [0, 20]}}}}, 1)
        model.check(more)
        self.assertEqual((more["parts"], more["bones"], more["clips"].keys() - plain["clips"].keys()), ([*plain["parts"], hat], plain["bones"], {"nod"}))
        for recipe, word in (({"make": "person", "seed": "x"}, "seed"), ({"make": "person", "parts": {}}, "a list"), ({"make": "person", "clips": []}, "an object")):
            with self.assertRaises(model.Wrong) as caught:
                model._whole(recipe, 1)
            self.assertIn(word, str(caught.exception))

    def test_making_sounds(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "project.godot").write_text("config_version=5\n", encoding="utf-8")

            def make(file: str, *more: str) -> dict:
                return run("sound", folder, file, *more)

            for kind, (what, _) in effects.KINDS.items():
                answer = make(f"{kind}.wav", "--make", kind)
                self.assertEqual((answer["ok"], answer["problems"]), (True, []), answer)
                about = answer["data"]["sounds"][0]
                self.assertEqual((about["loop"], about["loop"]), (what.startswith("a loop"), "goes round" in about["sounds"]), kind)
                self.assertTrue(-32 < about["loudness"] < -8 and about["seconds"] < 10, about)
            jump = make("sounds/jump.wav", "--make", "jump")["data"]
            self.assertIn("a tone that rises", jump["sounds"][0]["sounds"])
            first = (Path(folder) / "sounds" / "jump.wav").read_bytes()
            make("again.wav", "--recipe", jump["recipe"])
            self.assertEqual((Path(folder) / "again.wav").read_bytes(), first)  # The recipe is really what it was made of.
            make("other.wav", "--make", "jump", "--seed", "2")
            self.assertNotEqual((Path(folder) / "other.wav").read_bytes(), first)
            self.assertAlmostEqual(make("long.wav", "--make", "jump", "--seconds", "0.6")["data"]["sounds"][0]["seconds"], 0.6, delta=0.02)
            self.assertEqual(len({(Path(folder) / s["file"][6:]).read_bytes() for s in make("step.wav", "--make", "step", "--count", "3")["data"]["sounds"]}), 3)
            for recipe, word in (('{"layers": [{"wave": "sin"}]}', "sine"), ('{"layers": []}', "layers"), ('{"layers": [{"pich": 3}]}', "pitch"), ('{"layers": [{"pitch": "high"}]}', "number"), ('{"layers": [{"loud": 0}]}', "silent"), ("nothing.json", "file"), ('{"layers": [{"loud": [[1, 0], [0, 1]]}]}', "go up")):
                answer = make("wrong.wav", "--recipe", recipe)
                self.assertEqual((codes(answer), word in answer["problems"][0]["message"]), (["bad_recipe"], True), answer)
            self.assertEqual(codes(make("cut.wav", "--recipe", '{"layers": [{"wave": "noise", "loud": 1}], "seconds": 0.2, "loop": true}')), [])
            for arguments, code in ((("a.wav", "--make", "nothing"), "sound_unknown"), (("a.wav", "--music", "nothing"), "sound_unknown"), (("a.ogg", "--make", "jump"), "usage"), (("../a.wav", "--make", "jump"), "outside_project"), (("", "--make", "jump"), "usage")):
                self.assertEqual(codes(make(*arguments)), [code], arguments)

    def test_making_music(self) -> None:
        for mood, m in music.MOODS.items():  # Every note belongs to the scale, except where a bass leans on the next one.
            for seed in range(20):
                notes, beats, tempo, _ = music.compose(mood, 40, seed)
                self.assertEqual((beats % 16, m.tempo[0] <= tempo <= m.tempo[1]), (0, True))
                pitches = [n.pitch for n in notes if n.pitch and n.sound not in ("bass", "round", "growl")]
                self.assertTrue(any({(p - root) % 12 for p in pitches} <= set(music.SCALES[m.scale]) | {(s + 7) % 12 for s in music.SCALES[m.scale]} for root in range(12)), (mood, seed))
                self.assertTrue(all(0 <= n.beat < beats and 20 < (n.pitch or 60) < 110 for n in notes), (mood, seed))
        with tempfile.TemporaryDirectory() as folder:
            (Path(folder) / "project.godot").write_text("config_version=5\n", encoding="utf-8")
            whole = run("sound", folder, "theme.wav", "--music", "retro", "--seconds", "6")
            self.assertEqual((whole["ok"], whole["problems"]), (True, []), whole)
            about = whole["data"]["sounds"][0]
            self.assertAlmostEqual(about["seconds"], whole["data"]["beats"] * 60 / whole["data"]["tempo"], delta=0.01)
            self.assertAlmostEqual(about["loudness"], -20, delta=0.5)
            parts = run("sound", folder, "theme.wav", "--music", "retro", "--seconds", "6", "--parts")["data"]["sounds"]
            self.assertEqual(([s["file"] for s in parts], len({s["seconds"] for s in parts})), (["res://theme_base.wav", "res://theme_lead.wav", "res://theme_drums.wav"], 1))
            self.assertIn(b"smpl", (Path(folder) / "theme.wav").read_bytes()[-80:])  # That it is a loop is in the file.

    def test_hearing(self) -> None:
        def tone(hz: float, seconds: float = 1.0, rate: int = 48000) -> list[float]:
            return [math.sin(math.tau * hz * i / rate) for i in range(int(seconds * rate))]

        self.assertAlmostEqual(hearing.loudness(tone(997), 48000), -3.01, delta=0.05)  # The example in ITU-R BS.1770.
        for hz, name in ((110, "A2"), (440, "A4"), (1760, "A6")):
            self.assertIn(f"about {hz} Hz ({name})", hearing.describe([v / 2 for v in tone(hz)], 48000)["sounds"])
        found = lambda samples, loop=False: [code for code, *_ in hearing.doubts(samples, 48000, hearing.describe(samples, 48000, loop))]
        fades = [v * (1 - i / 48000) * 0.8 for i, v in enumerate(tone(441))]
        self.assertEqual(found(fades), [])
        self.assertEqual(found([0.0] * 5000 + fades), ["sound_late"])
        self.assertEqual(found([0.0] * 5000), ["sound_silent"])
        self.assertEqual(found([v / 2 for v in tone(441.25)][:40000]), ["sound_cut_off"])
        self.assertEqual(found([max(-1.0, min(1.0, v * 3)) for v in fades]), ["sound_clipped"])
        self.assertEqual((found([v / 2 for v in tone(441)], True), found([v / 2 for v in tone(441.25)], True)), ([], ["sound_seam"]))


@unittest.skipUnless(HAS_DOTNET, "no .NET: run ./bouldercat setup --dotnet")
class InCSharp(unittest.TestCase):
    PLAYER = """using Godot;

[GlobalClass]
public partial class Player : CharacterBody2D
{
	[Export] public float Speed { get; set; } = 200f;
	/// <summary>How often it can fall. Then it is over.</summary>
	[Export] public int Lives = 3;
	[Signal] public delegate void HitEventHandler(int damage);
	private int _jumps;

	public override void _PhysicsProcess(double delta)
	{
		Velocity = new Vector2(Input.GetAxis("ui_left", "ui_right") * Speed, 0);
		if (Input.IsActionJustPressed("jump")) _jumps++;
		MoveAndSlide();
	}

	public void Hurt(int damage)
	{
		Lives -= damage;
		EmitSignal(SignalName.Hit, damage);
	}

	public Godot.Collections.Dictionary agent_state() => new() { { "x", Position.X }, { "lives", Lives }, { "jumps", _jumps } };

	public Godot.Collections.Dictionary agent_rules() => new() { { "it has lives", Lives >= 0 } };
}
"""
    MAIN = """using Godot;

public partial class Main : Node2D
{
	private Player _player;

	public override void _Ready() => _player = GetNode<Player>("Player");

	private void OnHit(int damage) => GD.Print($"hit {damage}, luck {Rules.Luck()}");
}
"""
    SCENE = """[gd_scene format=3]

[ext_resource type="Script" path="res://Main.cs" id="1"]
[ext_resource type="Script" path="res://Player.cs" id="2"]

[node name="Main" type="Node2D"]
script = ExtResource("1")

[node name="Player" type="CharacterBody2D" parent="." groups=["agent"]]
position = Vector2(100, 100)
script = ExtResource("2")
Speed = 300.0
Lives = 5

[connection signal="Hit" from="Player" to="." method="OnHit"]
"""

    def setUp(self) -> None:
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.path = Path(folder.name).resolve() / "game"
        files = {
            "project.godot": 'config_version=5\n\n[application]\n\nconfig/name="Two: coins"\nrun/main_scene="res://main.tscn"\n', "Player.cs": self.PLAYER, "Main.cs": self.MAIN, "main.tscn": self.SCENE,
            "Rules.cs": "public static class Rules\n{\n\tpublic static int Luck() => 7;\n}\n",
            "tests/test_player.gd": 'extends RefCounted\n\n\nfunc test_hurt(t) -> void:\n\tvar main: Node = await t.scene("res://main.tscn")\n\tmain.get_node("Player").Hurt(2)\n\tt.eq(main.get_node("Player").Lives, 3)\n',
        }
        for name, text in files.items():
            (self.path / name).parent.mkdir(parents=True, exist_ok=True)
            (self.path / name).write_text(text, encoding="utf-8")
        run("input", str(self.path), "jump", "--keys", "Space")

    def change(self, file: str, *pairs: tuple[str, str]) -> None:
        text = (self.path / file).read_text(encoding="utf-8")
        for old, new in pairs:
            self.assertIn(old, text)
            text = text.replace(old, new)
        (self.path / file).write_text(text, encoding="utf-8")

    def test_a_game_in_csharp(self) -> None:
        path = str(self.path)
        answer = run("check", path, "--unused")
        self.assertEqual((answer["problems"], answer["data"]["made"], answer["data"]["files"]["cs"]), ([], ["Two- coins.csproj", "Two- coins.sln"], 3))
        self.assertEqual(answer["data"]["unused"], [])
        self.assertNotIn("made", run("check", path)["data"])
        answer = run("test", path)
        self.assertEqual((answer["ok"], answer["data"]["passed"]), (True, 1), answer)
        self.assertEqual(codes(run("test", path, "--coverage")), ["coverage_without_csharp"])
        answer = run("play", path, "--steps", '[{"frames": 10, "actions": ["ui_right"]}, {"frames": 2, "actions": ["jump"]}]')
        self.assertEqual((answer["problems"], answer["data"]["observations"][-1]["state"]), ([], {"x": 150.0, "lives": 5.0, "jumps": 1.0}))
        # What the game does wrong while it runs.
        self.change("Player.cs", ("_jumps++;", "_jumps++;\n\t\tif (Position.X > 120) Fall(new int[2]);"), ("\tpublic void Hurt", "\tprivate void Fall(int[] list)\n\t{\n\t\tLives = -1;\n\t\tGD.PushWarning(\"it falls\");\n\t\tlist[4] = 1;\n\t}\n\n\tpublic void Hurt"))
        answer = run("play", path, "--steps", '[{"frames": 20, "actions": ["ui_right"]}]')
        found = {p["code"]: p for p in answer["problems"]}
        self.assertEqual(sorted(found), ["push_warning", "rule_broken", "script_error"], answer["problems"])
        self.assertEqual((found["push_warning"]["file"], found["push_warning"]["line"]), ("res://Player.cs", 23))
        self.assertIn("IndexOutOfRangeException", found["script_error"]["message"])
        self.assertEqual((found["script_error"]["file"], found["script_error"]["line"], found["script_error"]["called_from"]), ("res://Player.cs", 24, ["Player._PhysicsProcess (res://Player.cs:16)"]))
        self.assertEqual(found["rule_broken"]["file"], "res://Player.cs")
        # What the compiler finds stops every command, and isn't followed by what comes of it.
        self.change("Player.cs", ("MoveAndSlide()", "move_and_slide()"), ("Lives -= damage", "Lives -= damge"), ("public partial class", "public class"))
        for command in ("check", "run"):
            answer = run(command, path)
            told = {p["line"]: (p["code"], p["file"], p.get("hint", "")) for p in answer["problems"]}
            self.assertEqual(set(told.values()), {("csharp_error", "res://Player.cs", hint) for hint in ("Did you mean MoveAndSlide?", "Did you mean damage?", "Write 'public partial class': the engine adds a part of its own.") if hint in {t[2] for t in told.values()}}, answer["problems"])
            self.assertIn("csharp_error", codes(answer))
        self.assertIn("damge", json.dumps(answer))

    def test_a_scene_and_its_script_in_csharp(self) -> None:
        self.change("main.tscn", ("Speed = 300.0", "Sped = 300.0"), ("Lives = 5", 'Lives = "five"'), ('signal="Hit"', 'signal="Hitt"'), ('method="OnHit"', 'method="OnHitt"'))
        self.change("Main.cs", ('GetNode<Player>("Player")', 'GetNode<Player>("Playr")'), ("\tprivate void", "\tvoid Start() { int nothing; if (Input.IsActionPressed(\"jmp\")) GetTree().ChangeSceneToFile(\"res://mian.tscn\"); } // GetNode(\"No\")\n\n\tprivate void"))
        answer = run("check", str(self.path))
        self.assertEqual({p["code"]: p.get("hint", "") for p in answer["problems"]}, {
            "scene_unknown_property": 'Did you mean "Speed"?', "scene_wrong_value": "", "scene_unknown_signal": 'Did you mean "Hit"?', "scene_unknown_method": 'Did you mean "OnHit"?', "script_node_missing": 'Did you mean "Player"?',
            "script_never_called": "The engine calls Node._Ready() by itself.", "script_file_missing": 'Did you mean "res://main.tscn"?', "script_action_missing": 'Did you mean "jump"?', "csharp_warning": "",
        }, answer["problems"])
        self.assertEqual(len(answer["problems"]), 9, answer["problems"])
        # Only what a person wrote in the .csproj decides which file the engine takes.
        (self.path / "Two- coins.csproj").rename(self.path / "Other.csproj")
        self.change("project.godot", ('project/assembly_name="Two- coins"\n', ""))
        self.assertEqual([(p["code"], p["hint"]) for p in run("run", str(self.path))["problems"]], [("csharp_other_name", 'In project.godot, below [dotnet]: project/assembly_name="Other"')])

    def test_csharp_in_the_documentation(self) -> None:
        """What stands in docs/csharp.md compiles, and its scene fits."""
        page = (REPO / "docs" / "csharp.md").read_text(encoding="utf-8")
        code, scene = (re.search(rf"```{kind}\n(.*?)```", page, re.S)[1] for kind in ("csharp", "text"))
        (self.path / "Player.cs").write_text(code, encoding="utf-8")
        (self.path / "main.tscn").write_text(self.SCENE[:self.SCENE.index("[node name=\"Player\"")] + scene.replace('ExtResource("1")', 'ExtResource("2")'), encoding="utf-8")
        self.assertEqual(run("check", str(self.path))["problems"], [])
        self.assertEqual(run("play", str(self.path), "--steps", "[]")["data"]["observations"][0]["state"], {"x": 0.0, "lives": 5.0})
        page_tests = re.search(r"```gdscript\n(.*?)```", page, re.S)[1]
        self.assertIn(page_tests.strip(), (self.path / "tests" / "test_player.gd").read_text(encoding="utf-8"))

    def test_export_in_csharp(self) -> None:
        host = engine.host()
        answer = run("export", str(self.path), "--platform", host)
        self.assertTrue(answer["ok"], answer)
        self.assertEqual(answer["data"]["tried"], host != "linux" or engine.machine() == "x86_64", answer)
        self.assertLess(len(answer["data"]["files"]), 10)
        self.assertEqual(codes(run("export", str(self.path), "--platform", "web")), ["no_dotnet_export"])


@unittest.skipUnless(shutil.which("npm"), "no npm")
class NpmPackage(unittest.TestCase):
    """Packs the package, installs it in an empty folder, and uses it from there."""

    @classmethod
    def setUpClass(cls) -> None:
        cls.folder = Path(tempfile.mkdtemp(prefix="bouldercat npm "))
        cls.addClassCleanup(shutil.rmtree, cls.folder, ignore_errors=True)
        npm = shutil.which("npm")
        packed = subprocess.run([npm, "pack", "--json", "--pack-destination", str(cls.folder)], cwd=REPO, capture_output=True, encoding="utf-8", check=True)
        package = json.loads(packed.stdout)
        package = package[0] if isinstance(package, list) else next(iter(package.values()))  # npm 12 made it an object.
        cls.names = {f["path"] for f in package["files"]}
        (cls.folder / "package.json").write_text("{}", encoding="utf-8")
        subprocess.run([npm, "install", "--offline", "--no-audit", "--no-fund", str(cls.folder / package["filename"])], cwd=cls.folder, capture_output=True, check=True)

    def use(self, *arguments: str, **environment: str) -> subprocess.CompletedProcess:
        script = self.folder / "node_modules" / "bouldercat" / "npm" / "bouldercat.js"
        kept = {k: v for k, v in os.environ.items() if k != "npm_command"}
        return subprocess.run([shutil.which("node"), str(script), *arguments], cwd=self.folder, env={**kept, "BOULDERCAT_HOME": str(self.folder / "home"), **environment}, stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8", timeout=120)

    def test_everything_needed_is_in_it(self) -> None:
        listed = subprocess.run(["git", "ls-files", "-z"], cwd=REPO, capture_output=True, encoding="utf-8", check=True).stdout.split("\0")
        wanted = {n for n in listed if n.startswith(("addons/", "docs/", "engine/", "licenses/", "runtime/", "schemas/", "tasks/", "templates/", "tools/bouldercat/")) and (REPO / n).is_file()}
        self.assertEqual(wanted - self.names, set())
        self.assertEqual([n for n in self.names if n.startswith(("site/", "tests/", ".")) or "__pycache__" in n], [])

    def test_commands_work_and_name_themselves(self) -> None:
        made = self.use("new", "game")
        self.assertEqual(made.returncode, 0, made.stdout + made.stderr)
        self.assertTrue(json.loads(made.stdout)["next"][0].startswith("bouldercat check "))
        self.assertTrue((self.folder / "game" / "project.godot").is_file())
        self.assertIn('"npx bouldercat setup"', self.use("doctor", npm_command="exec", BOULDERCAT_ENGINE="").stdout)
        self.assertNotIn("./bouldercat", self.use("docs", "check").stdout)
        self.assertEqual(self.use("nonsense").returncode, 2)
        self.assertEqual(json.loads(self.use("engine-save").stdout)["problems"][0]["code"], "needs_clone")

    def test_no_python_is_explained(self) -> None:
        done = self.use("doctor", BOULDERCAT_PYTHON="no_such_python")
        self.assertEqual((done.returncode, json.loads(done.stdout)["problems"][0]["code"]), (3, "python_missing"))


@unittest.skipUnless(HAS_ENGINE, "no engine: run ./bouldercat setup")
class WithEngine(unittest.TestCase):
    def setUp(self) -> None:
        self.folder = Path(tempfile.mkdtemp(prefix="bouldercat test "))  # With a space, on purpose.
        self.addCleanup(shutil.rmtree, self.folder, ignore_errors=True)

    def _formatMessage(self, msg: object, standardMsg: str) -> str:
        """Some tests only fail now and then on a computer far away. Then "script_error" alone doesn't tell what went wrong."""
        return f"{super()._formatMessage(msg, standardMsg)}\nProblems in the last answer: {json.dumps(last.get('problems', []), ensure_ascii=False)[:5000]}"

    def new(self, template: str) -> str:
        path = str(self.folder / template)
        answer = run("new", path, "--template", template)
        self.assertTrue(answer["ok"], answer)
        return path

    def test_templates(self) -> None:
        for template in ("2d", "platformer", "racing", "shooter", "multiplayer", "complete", "3d", "world", "balance"):
            path = self.new(template)
            for command in ("check", "run", "test"):
                answer = run(command, path)
                self.assertEqual(answer["problems"], [], (template, command))
            self.assertGreater(answer["data"]["passed"], 0)

    def test_example(self) -> None:
        path = self.folder / "downhill"
        shutil.copytree(REPO / "examples" / "downhill", path, ignore=shutil.ignore_patterns(".godot", ".bouldercat"))
        for command in ("check", "run", "test"):
            self.assertEqual(run(command, str(path))["problems"], [], command)

    def test_errors_have_a_place(self) -> None:
        path = Path(self.new("2d"))
        (path / "broken.gd").write_text("extends Node\n\n\nfunc _ready() -> void:\n\tprint(nothing_here)\n", encoding="utf-8")
        answer = run("check", str(path))
        self.assertFalse(answer["ok"])
        self.assertTrue(any(p.get("file") == "res://broken.gd" and p.get("line") == 5 for p in answer["problems"]), answer)
        (path / "broken.gd").unlink()
        main = path / "main.gd"
        main.write_text(main.read_text(encoding="utf-8").replace('add_to_group("agent")', 'get_node("Nobody").queue_free()'), encoding="utf-8")
        answer = run("run", str(path))
        self.assertIn("script_error", codes(answer))
        (path / "tests" / "test_wrong.gd").write_text('extends RefCounted\n\n\nfunc test_wrong(t) -> void:\n\tt.eq(1, 2, "one")\n', encoding="utf-8")
        answer = run("test", str(path), "--filter", "test_wrong")
        self.assertIn({"severity": "error", "code": "test_failed", "message": "test_wrong: one: expected 2, got 1", "file": "res://tests/test_wrong.gd", "line": 5, "test": "res://tests/test_wrong.gd:test_wrong"}, answer["problems"])

    def test_moving_in_a_game(self) -> None:
        path = Path(self.new("2d"))
        for name, old, new in (("main.tscn", "[gd_scene ", '[gd_scene uid="uid://bbbbbbbbbbbb1" '), ("project.godot", '"res://main.tscn"', '"uid://bbbbbbbbbbbb1"')):
            text = (path / name).read_text(encoding="utf-8")
            self.assertIn(old, text)
            (path / name).write_text(text.replace(old, new, 1), encoding="utf-8")
        (path / "left.gd").write_text("extends Node\n", encoding="utf-8")
        answer = run("check", str(path), "--unused")
        self.assertEqual((answer["problems"], answer["data"]["unused"]), ([], [{"file": "res://left.gd", "kb": 0.0}]))
        self.assertIn("data.unused", answer["next"][-1])
        for old, new in (("main.tscn", "levels/first.tscn"), ("player.gd", "actors/"), ("coin.tscn", "things/gold.tscn")):
            self.assertEqual(run("move", str(path), old, new)["problems"], [])
        for command in ("check", "run"):
            self.assertEqual(run(command, str(path))["problems"], [], command)

    def test_changing_a_scene(self) -> None:
        path = Path(self.new("2d"))
        main = path / "main.tscn"
        old = main.read_text(encoding="utf-8")
        (path / "foe.gd").write_text("class_name Foe\nextends Node2D\n\nsignal died\n\n@export var target: Node2D\n@export var speed := 3.0\n", encoding="utf-8")

        def edit(*changes: dict, scene: str = "main.tscn") -> dict:
            return run("scene", str(path), scene, "--edit", json.dumps(changes))

        wrong = [
            ({"add": "Sprit2D"}, "unknown_type", "Sprite2D"), ({"node": "Player", "set": {"positoin": [1, 2]}}, "unknown_property", "position"), ({"node": "Player", "set": {"position": 3}}, "wrong_value", ""),
            ({"add": "Sprite2D", "set": {"texture": "res://splsh.png"}}, "file_not_found", "splash.png"), ({"node": "Shape", "set": {}}, "node_not_found", "Player/Shape"), ({"add": "Node", "name": "Player"}, "name_taken", ""),
            ({"connect": "nothing", "from": "Player", "method": "queue_redraw"}, "scene_unknown_signal", ""), ({"move": "Player", "to": "Player/Shape"}, "wrong_parent", ""), ({"remove": "."}, "no_root", ""),
            ({"node": "Player", "set": {"position": "Vector2(1, 2)\n[node name=\"x\"]"}}, "wrong_value", ""), ({"add": "CircleShape2D"}, "unknown_type", "value of a property"), ({"ad": "Node"}, "usage", ""),
            ({"add": "Foe", "set": {"target": "Player"}}, "node_not_found", "../Player"),
        ]
        for change, code, hint in wrong:
            answer = edit({"add": "Node", "name": "Fine"}, change)
            self.assertEqual(codes(answer), [code], (change, answer))
            self.assertIn(hint, answer["problems"][0].get("hint", ""), change)
            self.assertEqual(main.read_text(encoding="utf-8"), old, change)

        answer = edit({"add": "Node2D", "name": "Box"}, {"add": "Foe", "name": "Bob", "before": "Player", "groups": ["foes"], "set": {"target": "../Player", "speed": 4}}, {"connect": "died", "from": "Bob", "method": "queue_redraw"},
                      {"node": "Player/Shape", "set": {"shape": {"type": "RectangleShape2D", "size": [20, 30]}}}, {"node": "Player/Shape", "set": {"shape:size": [21, 31]}},
                      {"add": "res://coin.tscn", "name": "Coin", "parent": "Box"}, {"node": "Box/Coin/Body", "set": {"color": "#00ff00"}}, {"move": "Player", "to": "Box", "name": "Hero"})
        self.assertEqual([(p["code"], p["file"], p["line"]) for p in answer["problems"]], [("script_node_missing", "res://main.gd", 12)])
        script = path / "main.gd"
        script.write_text(script.read_text(encoding="utf-8").replace("$Player", "$Box/Hero"), encoding="utf-8")
        self.assertNotIn("CircleShape2D", main.read_text(encoding="utf-8"))
        self.assertEqual(run("check", str(path))["problems"], [])
        (path / "tests" / "test_scene.gd").write_text("""extends RefCounted


func test_scene(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var hero: Node = main.get_node("Box/Hero")
	t.eq(main.get_node("Bob").target, hero)
	t.eq(main.get_node("Bob").speed, 4.0)
	t.ok(main.get_node("Bob").is_in_group("foes"))
	t.ok(main.get_node("Bob").died.is_connected(main.queue_redraw))
	t.eq(hero.get_node("Shape").shape.size, Vector2(21, 31))
	t.eq(main.get_node("Box/Coin/Body").color, Color(0, 1, 0))
	t.eq(main.get_node("Bob").get_index(), 2)
""", encoding="utf-8")
        self.assertEqual(run("test", str(path), "--filter", "test_scene")["problems"], [])

        self.assertEqual(codes(edit({"remove": "Box/Hero"})), ["script_node_missing", "path_broken"])
        self.assertEqual(edit({"add": "Node3D", "name": "World"}, {"add": "MeshInstance3D", "set": {"mesh": {"type": "BoxMesh", "size": [1, 2, 3]}}}, scene="levels/new.tscn")["problems"], [])
        self.assertEqual(run("tree", str(path), "levels/new.tscn")["data"]["tree"], ["World (Node3D)", "  MeshInstance3D (MeshInstance3D)"])

    def test_copying_a_node(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n", "main.tscn": """[gd_scene format=3]

[ext_resource type="Script" path="res://main.gd" id="1"]

[sub_resource type="Gradient" id="Gradient_ab12c"]
colors = PackedColorArray(1, 0, 0, 1, 0, 1, 0, 1)

[sub_resource type="GradientTexture1D" id="GradientTexture1D_x1"]
gradient = SubResource("Gradient_ab12c")

[node name="Main" type="Node2D"]
script = ExtResource("1")

[node name="Enemy" type="Node2D" parent="." unique_id=1234]
position = Vector2(10, 10)

[node name="Look" type="Sprite2D" parent="Enemy" unique_id=1236]
unique_name_in_owner = true
texture = SubResource("GradientTexture1D_x1")

[node name="Clock" type="Timer" parent="Enemy"]

[node name="Near" type="RemoteTransform2D" parent="Enemy"]
remote_path = NodePath("../Look")

[node name="Far" type="RemoteTransform2D" parent="Enemy"]
remote_path = NodePath("../../Box")

[node name="Box" type="Node2D" parent="."]

[connection signal="timeout" from="Enemy/Clock" to="Enemy/Look" method="queue_redraw"]
[connection signal="timeout" from="Enemy/Clock" to="." method="queue_redraw" flags=3]
[connection signal="draw" from="." to="Enemy" method="queue_redraw"]
""", "tests/test_copies.gd": """extends RefCounted


func test_copies(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var first: Node = main.get_node("Enemy")
	var second: Node = main.get_node("Enemy2")
	var boss: Node = main.get_node("Box/Boss")
	t.eq(second.get_index(), first.get_index() + 1)
	t.eq(second.position, Vector2(300, 0))
	t.eq(boss.position, Vector2(10, 10))
	t.eq(boss.get_node("Near").get_node(boss.get_node("Near").remote_path), boss.get_node("Look"))
	for enemy: Node in [first, second, boss]:
		t.eq(enemy.get_node("Far").get_node(enemy.get_node("Far").remote_path), main.get_node("Box"))
		t.ok(enemy.get_node("Clock").timeout.is_connected(enemy.get_node("Look").queue_redraw))
		t.ok(enemy.get_node("Clock").timeout.is_connected(main.queue_redraw))
	t.eq(main.draw.get_connections().size(), 1)
	t.eq(second.get_node("Look").texture, first.get_node("Look").texture)
	t.ok(boss.get_node("Look").texture != first.get_node("Look").texture)
	t.ok(boss.get_node("Look").texture.gradient != first.get_node("Look").texture.gradient)
	t.eq(boss.get_node("Look").texture.width, 64)
	t.eq(first.get_node("Look").texture.width, 256)
"""})

        def edit(*changes: dict) -> dict:
            return run("scene", path, "main.tscn", "--edit", json.dumps(changes))

        for change, code in (({"copy": "."}, "no_root"), ({"copy": "Enemy", "to": "Enemy/Look"}, "wrong_parent"), ({"copy": "Enemy", "name": "Box"}, "name_taken"), ({"copy": "Enemmy"}, "node_not_found")):
            self.assertEqual(codes(edit(change)), [code], change)
        answer = edit({"copy": "Enemy", "set": {"position": [300, 0]}}, {"copy": "Enemy", "to": "Box", "name": "Boss", "own": True}, {"node": "Box/Boss/Look", "set": {"texture:width": 64}})
        self.assertEqual(codes(answer), ["path_broken", "path_broken"])  # Only one node can have the unique name.
        self.assertEqual(run("check", path)["problems"], [])
        self.assertEqual(run("test", path)["problems"], [])
        self.assertEqual((Path(path) / "main.tscn").read_text(encoding="utf-8").count("unique_id="), 2)

    def test_the_engine_reads_our_input_actions(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n", "test_a.gd": """extends RefCounted


func test_names(t) -> void:
	var names: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://keys.json"))
	for name: String in names:
		var called := OS.get_keycode_string(int(names[name])).replace(" ", "").to_lower()
		t.eq({"windows": "meta", "command": "meta", "option": "alt"}.get(called, called), name.to_lower()) # Windows and macOS have their own names.
	var events := InputMap.action_get_events("go")
	t.eq(events.size(), 4)
	t.eq([events[0].physical_keycode, events[1].button_index, events[2].button_index, events[3].axis, events[3].axis_value], [KEY_F5, MOUSE_BUTTON_WHEEL_UP, JOY_BUTTON_DPAD_RIGHT, JOY_AXIS_TRIGGER_RIGHT, 1.0])
""", "keys.json": json.dumps(actions.KEYS)})
        run("input", path, "go", "--keys", "F5", "--mouse", "wheel_up", "--gamepad", "dpad_right,right_trigger")
        self.assertEqual(run("test", path)["problems"], [])

    CONTROLS = {
        "main.tscn": """[gd_scene format=3]

[ext_resource type="Script" path="res://main.gd" id="1"]

[node name="Main" type="Node2D"]
script = ExtResource("1")

[node name="Name" type="LineEdit" parent="."]
offset_left = 10.0
offset_top = 10.0
offset_right = 200.0
offset_bottom = 50.0

[node name="Story" type="TextEdit" parent="."]
offset_left = 10.0
offset_top = 60.0
offset_right = 200.0
offset_bottom = 160.0

[node name="List" type="ScrollContainer" parent="."]
offset_left = 300.0
offset_top = 10.0
offset_right = 500.0
offset_bottom = 110.0

[node name="Long" type="ColorRect" parent="List"]
custom_minimum_size = Vector2(180, 2000)

[node name="Start" type="Button" parent="."]
offset_left = 300.0
offset_top = 200.0
offset_right = 400.0
offset_bottom = 240.0
text = "Start"

[node name="Beep" type="AudioStreamPlayer" parent="."]
volume_db = -6.0

[node name="Music" type="AudioStreamPlayer" parent="."]
""",
        "main.gd": """extends Node2D

var seen: Array[String] = []
var started := 0


func _ready() -> void:
	add_to_group("agent")
	$Start.pressed.connect(func() -> void: started += 1)
	for data: Array in [[$Beep, 0.05], [$Music, 1.0]]:
		var stream := AudioStreamWAV.new()
		var bytes := PackedByteArray()
		stream.mix_rate = 8000
		bytes.resize(int(data[1] * 8000))
		stream.data = bytes
		if data[1] == 1.0:
			stream.loop_mode = AudioStreamWAV.LOOP_FORWARD
			stream.loop_end = bytes.size()
		data[0].stream = stream


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton:
		seen.append("%s%d" % ["+" if event.pressed else "-", event.button_index])
		if event.pressed and event.button_index == JOY_BUTTON_X:
			$Beep.play()
		if event.pressed and event.button_index == JOY_BUTTON_Y:
			$Music.play()
	elif event is InputEventMouseButton and event.double_click:
		seen.append("double")


func agent_state() -> Dictionary:
	return {"events": " ".join(seen), "stick": Input.get_joy_axis(0, JOY_AXIS_LEFT_X), "trigger": Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT), "a": Input.is_joy_button_pressed(0, JOY_BUTTON_A), "name": $Name.text, "story": $Story.text, "scroll": $List.scroll_vertical}
""",
    }

    def test_gamepad_wheel_and_typing(self) -> None:
        path = self.write(self.CONTROLS)
        steps = [
            {"gamepad": {"buttons": ["a", "x"], "left": [0.75, 0], "right_trigger": 1}, "expect": {"sounds": {"has": "AudioStreamWAV"}}}, {"frames": 3, "gamepad": {"buttons": ["a"]}, "expect": {"sounds": []}}, {"frames": 2},
            {"gamepad": {"buttons": ["y"]}}, {"frames": 200}, {"mouse": {"x": 50, "y": 30, "click": "left"}, "type": "Ann \u00c9 1"}, {"mouse": {"x": 50, "y": 100, "click": "left"}, "type": "Two\nlines\t\u00df"},
            {"frames": 5, "mouse": {"x": 350, "y": 50, "wheel": 3}}, {"frames": 5, "mouse": {"wheel": -1}}, {"mouse": {"double": "left"}},
        ]
        answer = run("play", path, "--steps", json.dumps([*steps, {"cmd": "save", "name": "controls"}]))
        self.assertEqual(answer["problems"], [])
        self.assertEqual(answer["data"]["observations"][-1]["event"], "saved")
        seen = answer["data"]["observations"][1:-1]
        self.assertEqual([(o["state"]["events"], o["state"]["a"], o["state"]["stick"], o["state"]["trigger"]) for o in seen[:3]], [("+0 +2", True, 0.75, 1), ("+0 +2 -2", True, 0, 0), ("+0 +2 -2 -0", False, 0, 0)])
        self.assertEqual([o.get("sounds") for o in seen], [[{"node": "Main/Beep", "file": "AudioStreamWAV", "volume_db": -6, "bus": "Master"}], None, None, [{"node": "Main/Music", "file": "AudioStreamWAV", "volume_db": 0, "bus": "Master"}], *[None] * 6])
        self.assertEqual((seen[-1]["state"]["name"], seen[-1]["state"]["story"], seen[-1]["state"]["events"]), ("Ann \u00c9 1", "Two\nlines\t\u00df", "+0 +2 -2 -0 +3 -3 double"))
        self.assertGreater(seen[7]["state"]["scroll"], seen[8]["state"]["scroll"])
        self.assertGreater(seen[8]["state"]["scroll"], 0)
        self.assertEqual(run("test", path)["problems"], [])
        self.assertEqual(codes(run("play", path, "--steps", '[{"type": "x"}, {"gamepad": {"buttons": ["q"]}}]')), ["no_focus", "unknown_button"])

    def test_only_what_changed(self) -> None:
        path = Path(self.new("2d"))
        steps = [{"frames": 8, "actions": [a]} for a in ("move_right", "move_up", "move_left", "move_down") for _ in range(12)]

        def play(steps: list[dict]) -> list[dict]:
            answer = run("play", str(path), "--steps", json.dumps(steps))
            self.assertEqual(answer["problems"], [])
            return answer["data"]["observations"]

        full = play([*steps, {"cmd": "reset", "seed": 1}])
        short = play([*[{**s, "changes": True} for s in steps], {"cmd": "reset", "seed": 1, "changes": True}])
        self.assertTrue(any("gone" in o for o in short))
        self.assertLess(len(json.dumps(short)), 0.6 * len(json.dumps(full)))
        self.assertEqual((full[0], full[-1]), (short[0], short[-1]))
        known = {"state": dict(short[0]["state"]), **{part: {i["path"]: i for i in short[0][part]} for part in ("nodes", "texts")}}
        for whole, change in zip(full[1:-1], short[1:-1]):
            known["state"].update(change.get("state", {}))
            for part in ("nodes", "texts"):
                for item in change.get(part, []):
                    known[part][item["path"]] = item if "type" in item else {**known[part].get(item["path"], {}), **item}
            for part, names in change.get("gone", {}).items():
                for name in names:
                    del known[part][name]
            self.assertEqual(known, {"state": whole["state"], **{part: {i["path"]: i for i in whole[part]} for part in ("nodes", "texts")}})

    def test_waiting_and_input_in_tests(self) -> None:
        path = self.write({**self.CONTROLS, "tests/test_good.gd": """extends RefCounted

var main: Node


func before_each(t) -> void:
	main = await t.scene("res://main.tscn")


func test_steps(t) -> void:
	await t.step({"mouse": {"x": 350, "y": 220, "click": "left"}})
	t.eq(main.started, 1)
	await t.step({"mouse": {"x": 50, "y": 30, "click": "left"}, "type": "Ann"})
	t.eq(main.get_node("Name").text, "Ann")
	await t.step({"frames": 5, "gamepad": {"buttons": ["x"], "left": [0.5, 0]}, "expect": {"stick": 0.5, "sounds": {"has": "WAV"}}})
	await t.step({"frames": 2, "expect": {"stick": 0, "sounds": []}})
	t.ok(await t.until(func() -> bool: return Input.is_action_pressed("ui_left"), 10, ["ui_left"]))
	t.ok(not Input.is_action_pressed("ui_left"))


func test_near(t) -> void:
	t.near(Vector2(1.0000001, 1), Vector2(1, 1))
	t.near([1, 2.0], PackedFloat32Array([1.0, 2.0]))
	t.near(Vector2i(1, 2), Vector2(1, 2))
	t.near(Color(1, 0.5, 0), Color(1, 0.5004, 0))
	t.near(100.0, 110.0, 12.0)
	var picture := Sprite2D.new()
	t.eq(picture.texture, null)
	picture.free()
""", "tests/test_bad.gd": """extends RefCounted


func before_each(t) -> void:
	t.near(3, 3)


func after_each(t) -> void:
	t.fail("after")


func test_all(t) -> void:
	await t.until(func() -> bool: return false, 12)
	await t.step({"mouse": {"clik": "left"}})
	await t.frames(1, ["jmp"])
	t.near(Vector2(1, 1), Vector2(1, 1.5), 0.1)
	t.near(Vector2(1, 1), "a")
	t.eq(0.1 + 0.2, 0.3)
""", "tests/test_skipped.gd": """extends RefCounted


func before_each(_t) -> void:
	var nothing: Variant = null
	nothing.call_it()


func test_not_run(t) -> void:
	t.ok(true)
"""})
        answer = run("test", path)
        found = [(p["code"], Path(p["file"]).name, p.get("line", 0)) for p in answer["problems"]]
        self.assertEqual(found, [*[("test_failed", "test_bad.gd", line) for line in (13, 14, 15, 16, 17, 18, 9)], ("script_error", "test_skipped.gd", 6), ("test_skipped", "test_skipped.gd", 0)], answer)
        for text, problem in zip(("in 12 frames", "mouse.clik", "'jmp'", "0.5 apart", "can't be compared", "t.near()"), answer["problems"]):
            self.assertIn(text, problem["message"])
        self.assertEqual([t["ok"] for t in answer["data"]["tests"]], [False, True, True, False])

    def test_a_name_in_two_states_is_told_once(self) -> None:
        state = 'extends Node2D\n\n\nfunc _ready() -> void:\n\tadd_to_group("agent")%s\n\n\nfunc agent_state() -> Dictionary:\n\treturn {"score": %d, "%s": 3}\n'
        path = self.write({"main.gd": state % ('\n\tvar other: Node = load("res://other.gd").new()\n\tother.name = "Other"\n\tadd_child(other)', 1, "mine"), "other.gd": state % ("", 2, "yours")})
        answer = run("play", path, "--steps", '[{"frames": 3, "until": {"score": 1}}, {"frames": 3}]')
        self.assertTrue(answer["ok"], answer)
        self.assertEqual(answer["data"]["observations"][-1]["state"], {"score": 1, "mine": 3, "yours": 3})
        self.assertEqual([p["message"] for p in answer["problems"] if p["code"] == "state_twice"], ["Both Main and Main/Other give 'score' in agent_state(). Only that of the first is used."])

    def test_mcp_sends_the_strength_of_an_action(self) -> None:
        script = 'extends Node2D\n\n\nfunc _ready() -> void:\n\tadd_to_group("agent")\n\n\nfunc agent_state() -> Dictionary:\n\treturn {"strength": Input.get_action_strength("ui_left")}\n'
        path = self.write({"main.gd": script})
        server = Server(Path(path), None)
        self.addCleanup(server.close)

        def tool(name: str, **arguments: object) -> dict:
            return server.answer({"id": 1, "method": "tools/call", "params": {"name": name, "arguments": arguments}})["result"]["structuredContent"]

        game = tool("play_start")["data"]["session"]
        answer = tool("play_step", session=game, frames=2, actions={"ui_left": 0.4})
        self.assertEqual((answer["problems"], answer["data"]["state"]), ([], {"strength": 0.4}))

    def test_endless_loop_is_stopped(self) -> None:
        path = Path(self.new("2d"))
        (path / "main.gd").write_text("extends Node2D\n\n\nfunc _ready() -> void:\n\twhile true:\n\t\tpass\n", encoding="utf-8")
        answer = run("run", str(path), "--timeout", "8")
        self.assertIn("timeout", codes(answer))

    def write(self, files: dict[str, str]) -> str:
        """A project from nothing. Without a renderer in project.godot, as somebody writes it by hand."""
        path = self.folder / "written"
        settings = 'config_version=5\n\n[application]\n\nconfig/name="Written by hand"\nrun/main_scene="res://main.tscn"\n\n[display]\n\nwindow/size/viewport_width=640\nwindow/size/viewport_height=360\nwindow/stretch/mode="canvas_items"\n'
        scene = '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://main.gd" id="1"]\n\n[node name="Main" type="Node2D"]\nscript = ExtResource("1")\n'
        for name, text in {"project.godot": settings, "main.tscn": scene, **files}.items():
            (path / name).parent.mkdir(parents=True, exist_ok=True)
            (path / name).write_text(text, encoding="utf-8")
        return str(path)

    BUTTON = {
        "main.gd": """extends Node2D

var pressed := 0
var moved := Vector2.ZERO


func _ready() -> void:
	add_to_group("agent")
	var camera := Camera2D.new() # The button is in the world, so it isn't where its own position says.
	camera.position = Vector2(500, 300)
	add_child(camera)
	var button := Button.new()
	button.text = "Start"
	button.position = Vector2(600, 350)
	button.pressed.connect(func() -> void: pressed += 1)
	add_child(button)


func agent_state() -> Dictionary:
	return {"pressed": pressed, "mouse": get_viewport().get_mouse_position().round(), "moved": moved}


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion:
		moved += event.relative


func agent_reset(_seed: int) -> void:
	pressed = -10
"""
    }

    def click(self, path: str, *options: str) -> dict:
        place = run("play", path, *options)["data"]["observations"][0]["texts"][0]["click"]
        answer = run("play", path, *options, "--steps", json.dumps([{"frames": 2, "mouse": {**place, "click": "left"}}, {"frames": 20}]))
        first, _, last = answer["data"]["observations"]
        self.assertEqual(first["size"], [640, 360])
        self.assertEqual(first["state"]["pressed"], 0)  # The start of the game, not of a reset.
        self.assertEqual((last["state"]["pressed"], [round(v, 2) for v in last["state"]["moved"]]), (1, [place["x"], place["y"]]))  # A Mac says 442.9999.
        if "--window" not in options or not has_screen():  # On a real screen the engine asks the real mouse, see docs/playing.md.
            self.assertEqual(last["state"]["mouse"], [place["x"], place["y"]])
        return answer

    def test_click_on_a_button(self) -> None:
        path = self.write(self.BUTTON)
        self.click(path)
        self.click(path, "--size", "1280x720")

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_click_in_a_window_without_graphics_card(self) -> None:
        path = self.write(self.BUTTON)
        with unittest.mock.patch.dict("os.environ", {"VK_DRIVER_FILES": "/nothing", "VK_ICD_FILENAMES": "/nothing"} if sys.platform == "linux" else {}):
            answer = self.click(path, "--size", "1280x720", "--window")
        self.assertTrue(answer["ok"], answer["problems"])
        if sys.platform == "linux":
            self.assertEqual(codes(answer), ["no_graphics_card"])

    def test_every_run_has_its_own_saves(self) -> None:
        path = self.write({"main.gd": """extends Node2D


func _ready() -> void:
	if FileAccess.file_exists("user://best.txt"):
		push_error("There is a saved game: %s" % OS.get_user_data_dir())
	FileAccess.open("user://best.txt", FileAccess.WRITE).store_string("25")
	if not FileAccess.file_exists("user://best.txt"):
		push_error("Saving doesn't work")
"""})
        for _ in range(2):
            self.assertEqual(run("run", path)["problems"], [])

    def test_shader_errors_have_a_place(self) -> None:
        path = self.write({
            "main.gd": "extends Node2D\n",
            "z.gdshader": "shader_type canvas_item;\n\nvoid fragment() {\n\tCOLOR.r = mix(1.0);\n}\n",
            "a.tscn": '[gd_scene format=3]\n\n[ext_resource type="Shader" path="res://z.gdshader" id="1"]\n\n[sub_resource type="ShaderMaterial" id="m"]\nshader = ExtResource("1")\n\n[node name="A" type="ColorRect"]\nmaterial = SubResource("m")\n',
        })
        problems = run("check", path)["problems"]
        self.assertEqual([(p["code"], p.get("file"), p.get("line")) for p in problems], [("shader_error", "res://z.gdshader", 4)], problems)

    def test_missing_files_have_a_place(self) -> None:
        problems = run("check", self.write({}))["problems"]
        self.assertEqual((problems[0].get("file"), problems[0].get("line")), ("res://main.tscn", 6), problems)
        self.assertEqual(len(problems), 1, problems)

    def test_a_script_error_fails_the_test(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n", "test_a.gd": "extends RefCounted\n\n\nfunc test_good(t) -> void:\n\tt.ok(true)\n\n\nfunc test_ends(t) -> void:\n\tt.ok(true)\n\tvar nothing: Variant = null\n\tnothing.call_it()\n\tt.ok(false)\n"})
        data = run("test", path)["data"]
        self.assertEqual(([t["ok"] for t in data["tests"]], data["passed"], data["failed"]), ([True, False], 1, 1))

    def test_an_error_tells_what_the_variables_held(self) -> None:
        path = self.write({"main.gd": """extends Node2D

var health := 3
var unused := "not in the function"
var target: Node2D
var long := range(100)


func _ready() -> void:
	if not OS.has_feature("never"):
		hit(2, "slime")


func hit(amount: int, who: String) -> void:
	var left := health - amount
	var none := 0.0 / 0.0
	var gone := Node.new()
	gone.free()
	for i in long.size():
		if i == 5:
			target.position = Vector2(left, 0.5)


func _process(_delta: float) -> void:
	breakpoint
	target.position.x += 1
""", "tests/test_a.gd": """extends RefCounted


func test_sum(t) -> void:
	var sum := 0
	for i in 4:
		sum += i
	t.eq(sum, 5)
"""})
        first, second = [p for p in run("run", path)["problems"] if p["code"] == "script_error"]
        self.assertEqual((first["line"], first["called_from"]), (21, ["_ready (res://main.gd:11)"]))
        self.assertEqual(first["values"], {"amount": 2, "who": "slime", "left": 1, "none": "nan", "gone": "freed", "i": 5, "health": 3, "target": None, "long": [*range(8), "... 92 more"]})
        self.assertEqual((second["line"], second["values"], second["count"] > 10, "called_from" in second), (26, {"_delta": 0.0167, "target": None}, True, False))
        self.assertEqual([(p["code"], p["values"]) for p in run("test", path)["problems"]], [("test_failed", {"sum": 6})])
        found = run("play", path, "--steps", '[{"frames": 1}, {"frames": 1}]')["problems"]  # Told again in each step.
        self.assertEqual([p["step"] for p in found if p["line"] == 26 and p.get("values")], [0, 1, 2], found)
        self.assertIn('"left": 1', call(["run", path])[0].as_text())

    def test_what_takes_the_time(self) -> None:
        path = self.write({"main.gd": """extends Node2D


func _process(_delta: float) -> void:
	for i in 4:
		slow()
	quick()


func slow() -> float:
	var sum := 0.0
	for i in 20000:
		sum += sqrt(i)
	return sum


func quick() -> void:
	pass
"""})
        answer = run("bench", path, "--headless", "--seconds", "1", "--warmup", "0.3", "--profile")
        self.assertTrue(answer["ok"], answer)
        found = answer["data"]["profile"]
        slow, by_name = found["functions"][0], {f["function"]: f for f in found["functions"]}
        self.assertEqual((slow["function"], slow["file"], slow["line"], round(slow["calls"])), ("slow", "res://main.gd", 10, 4))
        self.assertGreater(by_name["_process"]["ms_with_calls"], by_name["_process"]["ms"] + 0.9 * slow["ms"])
        self.assertLess(slow["ms"], found["frame_ms_average"] + 1)
        self.assertEqual(codes(run("bench", path, "--profile", "--counts")), ["usage"])
        if has_screen() or shutil.which("xvfb-run"):
            found = run("bench", path, "--size", "160x90", "--seconds", "3", "--warmup", "1", "--profile")["data"]
            self.assertEqual(found["profile"]["functions"][0]["function"], "slow")
            self.assertGreater(found["cpu_parts_ms"]["process"], found["cpu_parts_ms"]["physics"])
            self.assertTrue(all(p["gpu_ms"] >= 0 and not p["pass"].startswith("vp_") for p in found["profile"]["passes"]), found)

    def test_a_game_in_csharp_without_dotnet(self) -> None:
        path = self.write({"Main.cs": "using Godot;\n"})
        with unittest.mock.patch.object(csharp, "_FOLDER", self.folder / "nothing"):
            self.assertEqual([(p["code"], p["hint"]) for p in run("check", path)["problems"]], [("dotnet_engine_missing", "./bouldercat setup --dotnet")])
            # An add-on for both languages asks for nothing.
            (Path(path) / "addons" / "both").mkdir(parents=True)
            shutil.move(Path(path) / "Main.cs", Path(path) / "addons" / "both" / "Main.cs")
            (Path(path) / "main.gd").write_text("extends Node2D\n", encoding="utf-8")
            self.assertEqual(run("check", path)["problems"], [])

    def test_the_first_game_in_the_documentation(self) -> None:
        """Does what docs/first-game.md tells, in that order, and compares what it says about the answers."""
        path, said = self.folder / "my_game", ""
        page = (REPO / "docs" / "first-game.md").read_text(encoding="utf-8")
        for before, kind, code in re.findall(r"(?ms)([^\n]*)\n\n```(\w+)\n(.*?)^```", page):
            if kind == "sh":
                for line in code.split("./bouldercat ")[1:]:
                    words = [str(path) if word == "my_game" else str(self.folder / "web") if word == "my_game_web" else word for word in shlex.split(line, comments=True)]
                    if words[0] == "setup":
                        continue
                    answer, _ = call([word for word in words if word != "--text"])
                    said = answer.as_text()
                    errors = [p["code"] for p in answer.problems if p["severity"] == "error"]
                    self.assertEqual(errors, ["engine_error"] if words[0] == "test" else [], said)
            elif kind == "text":
                for line in code.splitlines():
                    self.assertIn(line.strip(), said)
            elif name := re.search(r"`my_game/(.+?)`", before):
                (path / name[1]).write_text(code, encoding="utf-8")
            else:
                file, at = ("main.gd", "\tplayer.velocity = Vector2.ZERO\n") if "typing error" in before else ("ghost.gd", "\t\tcaught.emit()\n")
                text = (path / file).read_text(encoding="utf-8")
                self.assertEqual(text.count(at), 1)
                (path / file).write_text(text.replace(at, at + code if file == "main.gd" else code), encoding="utf-8")
        answer = run("test", str(path))
        self.assertEqual((answer["problems"], answer["data"]["passed"]), ([], 4))
        self.assertIn("$Ghost.position", (path / "main.gd").read_text(encoding="utf-8"))
        self.assertTrue((self.folder / "web" / "index.html").is_file())

    def test_texts_that_a_language_lacks(self) -> None:
        head = 'msgid ""\nmsgstr ""\n"Language: %s\\n"\n'
        texts = {
            "nl": '\nmsgid "Start"\nmsgstr "Begin"\n\nmsgid "Score: %d"\nmsgstr "Punten"\n\nmsgid ""\n"Two "\n"lines\\n"\nmsgstr "Twee\\n"\n\nmsgid "Hello, {name}!"\nmsgstr "Dag {name}!"\n\nmsgid "Quit"\nmsgstr "Stop"\n',
            "de": '\nmsgid "Start"\nmsgstr "Los"\n\nmsgid "Score: %d"\nmsgstr "Punkte: %d"\n\n#, fuzzy\nmsgid "Two lines\\n"\nmsgstr "Zwei\\n"\n\nmsgid "Hello, {name}!"\nmsgstr ""\n',
            "fr": '\nmsgid "Start"\nmsgstr "Allez"\n',
        }
        nodes = """
Main Node2D - script=ExtResource("1"); lives=NodePath("Lives")
Start Button . text="Start"; tooltip_text="Begin the game"
Quit Button . text="Quit"
Score Label . text="999 points"
Mark Label . text="v1.0"
Title Label . text="My own game"
Name LineEdit . text="Anna"; placeholder_text="Your name"
Raw VBoxContainer . auto_translate_mode=2
Coin Label Raw text="Bouldercat"
Choice OptionButton . popup/item_0/text="Easy"; popup/item_0/id=0
Lives Label . text="Three lives"
Clock Label . script=ExtResource("2"); text="Noon"
"""
        script = """extends Node2D

@export var lives: Label


func _ready() -> void:
	$Score.text = tr("Score: %d") % 3
	$Score.text = "Lives: %d" % 3 # "No text"
	$Score.text = "%d / %d" % [3, 4]
	$Score.tooltip_text = "Well done"
	$Score.text = "Level " + str(4)
	print("Only for us")
"""
        path = Path(self.write({
            **{f"{name}.gd": "extends Node\n" for name in ("bullet", "child")}, "main.gd": script, "player.gd": 'extends Label\n\n\nfunc _ready() -> void:\n\ttext = "%d:%d" % [12, 30]\n',
            "main.tscn": self.scene(nodes, "").replace('type="Node2D"]', 'type="Node2D" node_paths=PackedStringArray("lives")]'), "a.talk": "", "numbers.csv": "name,speed\ncar,3\n",
            **{f"texts/{name}.po": head % name + text for name, text in texts.items()},
        }))
        project = path / "project.godot"
        before = project.read_text(encoding="utf-8")

        def told(listed: str) -> dict[str, list[dict]]:
            project.write_text(re.sub('config/name="[^"]*"', 'config/name="My own game"', before) + f"\n[internationalization]\n\nlocale/translations=PackedStringArray({listed})\n", encoding="utf-8")
            found: dict[str, list[dict]] = {}
            for problem in run("check", str(path))["problems"]:
                self.assertEqual(problem["severity"], "warning", problem)
                found.setdefault(problem["code"], []).append(problem)
            return found

        found = told('"res://texts/nl.po", "res://texts/de.po"')
        self.assertEqual(sorted(found), ["text_not_translated", "translation_filled_in_wrongly", "translation_missing", "translation_never_found", "translation_not_used"])
        self.assertIn("never uses res://texts/fr.po for fr", found["translation_not_used"][0]["message"])
        self.assertIn('PackedStringArray("res://texts/nl.po", "res://texts/de.po", "res://texts/fr.po")', found["translation_not_used"][0]["hint"])
        self.assertEqual([(p["file"], p["message"]) for p in found["translation_missing"]], [("res://texts/de.po", '3 texts have no translation in de: "Two lines\\n", "Hello, {name}!", "Quit".')])
        self.assertEqual([(p["file"], p["line"], p["message"]) for p in found["text_not_translated"]], [
            ("res://main.tscn", 14, '3 texts have no translation in any language: "Begin the game", "Your name", "Easy".'), ("res://main.gd", 10, '1 text has no translation in any language: "Well done".'),
        ])
        self.assertEqual([(p["line"], p["hint"]) for p in found["translation_never_found"]], [(8, 'First translate, then fill in: tr("Lives: %d") % ...'), (11, 'First translate, then add: tr("Level ") + ...')])
        self.assertEqual([(p["line"], p["message"]) for p in found["translation_filled_in_wrongly"]], [(8, 'In nl "Score: %d" has nothing to fill in, and elsewhere %d.')])
        # With a table, and with a conversation.
        for name in texts:
            (path / "texts" / f"{name}.po").unlink()
        (path / "texts" / "all.csv").write_text('keys,en,nl,_remark\nStart,Start,Begin,\n"Score: %d",Score: %d,Punten: %s,x\nQuit,Quit,,\n', encoding="utf-8")
        found = told('"res://texts/all.en.translation"')
        self.assertIn("for nl", found["translation_not_used"][0]["message"])
        self.assertNotIn("translation_missing", found)
        shutil.copytree(REPO / "addons" / "bouldercat", path / "addons" / "bouldercat")
        (path / "a.talk").write_text("== begin\nAnna: Good day!\n", encoding="utf-8")
        found = told('"res://texts/all.en.translation", "res://texts/all.nl.translation"')
        self.assertEqual([(p["file"], p["line"], p["message"]) for p in found["translation_missing"]], [("res://texts/all.csv", 4, '1 text has no translation in nl: "Quit".')])
        self.assertEqual([p["line"] for p in found["translation_filled_in_wrongly"]], [3])
        self.assertIn('"Anna", "Good day!"', next(p["message"] for p in found["text_not_translated"] if p["file"] == "res://a.talk"))

    def test_what_no_test_ever_runs(self) -> None:
        # Every way in which a line can begin. The engine itself says which of them it reaches.
        main = """extends Node2D

var plain := 4
var health := 5:
	set(value):
		health = value
		plain += 1
	get:
		return health
var other: int:
	get = _other


class Inner:
	var a := 1

	func inside() -> int:
		return a

	func forgotten() -> void: a = 2


static func _twice(x: int) -> int: return x * 2


func _other() -> int:
	return 1


func _ready() -> void:
	const LOCAL = 5
	@warning_ignore("unused_variable")
	var something := 5
	if plain == 100: # Never.
		print("no")
		print("no")
	elif (plain == 4 and
			LOCAL == 5):
		plain += (
			1 +
			2
		)
	else:
		print("no")
	for i in [
		1,
		2,
	]:
		if i == 1:
			continue
		plain += _twice(i)
	while plain < 20:
		plain += 1
	match plain:
		1, 2:
			print("no")
		20:
			plain = 16
		_:
			print("no")
	var dict := {
		"a": 1,
		"b": func() -> int:
			var y := 5
			return y,
		"c": [func(): return 3, func():
			print("no")
			return 4],
	}
	dict.b.call()
	dict.c[0].call()
	[1, 2].map(func(z: int) -> int:
		z += 1
		return z)
	health = 3
	var text := \"\"\"
	if a: # No line of the script.
	b\"\"\"
	print(text, health, other, Inner.new().inside())
	var thread := Thread.new()
	thread.start(_work)
	thread.wait_to_finish()
	await get_tree().process_frame
	if plain == 17:
		return
	print("never")
	print("never")


func _work() -> void:
	for i in 500:
		plain += 0


func _process(_delta: float) -> void:
	if Input.is_action_pressed("ui_accept"):
		plain = 77


func agent_state() -> Dictionary:
	return {"plain": plain}
"""
        kept = '{"steps": [{"frames": 3, "actions": ["ui_accept"], "expect": {"plain": 77}}]}'
        other = "extends Node\n\n\nfunc _init() -> void:\n\tprint(1)\n\n\nstatic func never() -> void:\n\tpass\n"
        path = self.write({
            "main.gd": main, "my things/a b.gd": other, "main.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://main.gd" id="1"]\n\n[node name="Main" type="Node2D" groups=["agent"]]\nscript = ExtResource("1")\n',
            "tests/test_a.gd": 'extends RefCounted\n\n\nfunc test_a(t) -> void:\n\tvar main: Node = await t.scene("res://main.tscn")\n\tawait t.frames(3)\n\tt.eq(main.plain, 17)\n\tvar other: Node = load("res://my things/a b.gd").new()\n\tother.free()\n',
        })
        answer = run("test", path, "--coverage")
        self.assertEqual(answer["problems"], [])
        found = answer["data"]["coverage"]
        lines = main.splitlines()
        self.assertEqual([(f["function"], f["lines"]) for f in found["never_called"]], [("Inner.forgotten", 1), ("agent_state", 1), ("never", 1)])
        self.assertEqual([(p["function"], lines[p["line"] - 1].strip(), p["lines"], p.get("behind", p.get("after"))) for p in found["not_reached"]], [
            ("_ready", 'print("no")', 2, "if plain == 100:"), ("_ready", 'print("no")', 2, '"c": [func(): return 3, func():'), ("_ready", 'print("never")', 2, "if plain == 17:"),
            ("_ready", 'print("no")', 1, "else: after elif (plain == 4 and"), ("_ready", 'print("no")', 1, "1, 2:"), ("_ready", 'print("no")', 1, "_:"), ("_process", "plain = 77", 1, 'if Input.is_action_pressed("ui_accept"):'),
        ])
        self.assertEqual(found["lines"] - found["reached"], 13)
        Path(path, "tests", "kept.play.json").write_text(kept, encoding="utf-8")
        again = run("test", path, "--coverage")
        self.assertEqual((again["problems"], again["data"]["coverage"]["reached"]), ([], found["reached"] + 2))  # Also agent_state().
        self.assertEqual(codes(run("test", path, "--coverage", "--seeds", "2")), ["usage"])
        whole = Server(Path(path), None).answer({"id": 1, "method": "tools/call", "params": {"name": "test", "arguments": {"coverage": True, "filter": "test_a"}}})
        self.assertEqual(whole["result"]["structuredContent"]["data"]["coverage"], found)

    def test_many_seeds_and_a_report(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n", "tests/test_a.gd": """extends RefCounted


func test_good(t) -> void:
	t.eq(randi_range(1, 4) * 0, 0)


func test_luck(t) -> void:
	var number := randi_range(1, 4)
	t.ok(number != 2, "a two after %d µs" % Time.get_ticks_usec())


func test_always_wrong(t) -> void:
	t.fail("a bell \\u0007, <b> & \\"quote\\"")


func test_ends(t) -> void:
	t.ok(true)
	var nothing: Variant = null
	nothing.call_it()
""", "tests/test_b.gd": "extends RefCounted\n\n\nfunc test_b(t) -> void:\n\tt.ok(nothing)\n", "tests/kept.play.json": '{"steps": [{"frames": 2, "expect": {"score": 1}}]}'})
        report = Path(path) / "out" / "report.xml"
        answer = run("test", path, "--seeds", "6", "--junit", str(report))
        tests = {t["name"]: t for t in answer["data"]["tests"]}
        self.assertEqual({n: t["ok"] for n, t in tests.items()}, {"test_good": True, "test_luck": False, "test_always_wrong": False, "test_ends": False, "kept": False}, answer)
        self.assertEqual((answer["data"]["seeds"], answer["data"]["passed"], answer["data"]["failed"]), ([1, 6], 1, 4))
        self.assertEqual((tests["test_luck"]["failed_with"], tests["test_always_wrong"]["failed_with"]), ([1, 4, 5], [1, 2, 3, 4, 5, 6]))
        luck = [p for p in answer["problems"] if p.get("test") == "res://tests/test_a.gd:test_luck"]
        self.assertEqual(len(luck), 1, luck)
        self.assertIn("(with seed 1, 4, 5, not with the others)", luck[0]["message"])
        # The seed is for each test, so one that runs alone goes the same way.
        for seed, ok in (("4", False), ("2", True)):
            self.assertEqual(run("test", path, "--seed", seed, "--filter", "test_a.gd:test_luck")["data"]["tests"][0]["ok"], ok)
        self.assertIn("--seed 1 --filter test_a.gd:test_luck", answer["next"][0])
        top = ElementTree.parse(report).getroot()
        self.assertEqual((top.get("failures"), top.get("tests")), ("4", str(5 + int(top.get("errors")))))
        cases = {c.get("name"): c for c in top.iter("testcase")}
        self.assertEqual(len(cases["test_good"]), 0)
        self.assertEqual((cases["test_luck"].get("file"), cases["test_luck"].get("line")), ("tests/test_a.gd", "10"))
        self.assertEqual(cases["test_always_wrong"][0].get("message"), 'test_always_wrong: a bell \ufffd, <b> & "quote"')
        self.assertIn("call_it", cases["test_ends"][0].get("message"))
        self.assertIn("score", cases["kept"][0].get("message"))
        self.assertIn("tests/test_b.gd", {c.get("file") for c in top.iter("testcase") if c.find("error") is not None})

    def test_check_without_the_folder_of_the_user(self) -> None:
        """The sandbox of an agent on Windows closes it."""
        path = self.new("2d")
        (self.folder / "closed").write_text("", encoding="utf-8")
        with unittest.mock.patch.dict(os.environ, {Saves.VARIABLE: str(self.folder / "closed" / "inside")}):
            answer = run("check", path)
        self.assertEqual(answer["problems"], [])

    def test_actions_are_held_for_all_frames(self) -> None:
        path = self.write({"main.gd": """extends Node2D
var held := 0
var frames := 0
var first := 0


func _physics_process(_delta: float) -> void:
	frames += 1
	held += int(Input.is_action_pressed("ui_right"))
	first += int(Input.is_action_just_pressed("ui_right"))
""", "test_a.gd": """extends RefCounted


func test_held(t) -> void:
	var main = await t.scene("res://main.tscn")
	var before: int = main.frames
	await t.frames(5, ["ui_right"])
	t.eq([main.held, main.first, main.frames - before], [5, 1, 5])
	await t.frames(3)
	await t.frames(1, ["ui_right"])
	t.eq([main.held, main.first, main.frames - before], [6, 2, 9])
"""})
        answer = run("test", path)
        self.assertTrue(answer["ok"], answer)

    def test_tasks_can_be_done_and_not_by_doing_nothing(self) -> None:
        def both(name: str) -> tuple[dict, dict]:
            path = self.folder / name
            run("task", "start", name, str(path))
            before = run("task", "score", name, str(path))["data"]
            shutil.copytree(REPO / "tasks" / name / "solution", path, dirs_exist_ok=True)
            return before, run("task", "score", name, str(path))

        with ThreadPoolExecutor(3) as pool:
            for name, (before, after) in zip(tasks.names(), pool.map(both, tasks.names())):
                self.assertFalse(before["solved"], name)
                self.assertLess(before["passed"], before["tests"] / 2, name)
                self.assertTrue(after["data"]["solved"], (name, after))

    def test_an_agent_does_a_task(self) -> None:
        agent = self.folder / "agent.py"
        # The first try solves it, the second does nothing, and the third is stopped as when a subscription is used up.
        agent.write_text(f"""import json, os, pathlib, subprocess, sys
here, tries = pathlib.Path(), pathlib.Path({str(self.folder / 'tries')!r})
tries.write_text((tries.read_text() if tries.exists() else '') + 'x')
number = len(tries.read_text())
assert 'TASK.md' in sys.argv[-1] and (here / 'TASK.md').is_file()
assert [p.name for p in here.resolve().parent.iterdir() if p.name not in ('tools', 'inventory')] == [], 'something of an earlier try'
engine = pathlib.Path(os.environ['BOULDERCAT_ENGINE'])
assert not os.environ['BOULDERCAT_ENGINE'].startswith({str(REPO)!r}), 'the way to the tests'
tools = here.resolve().parent / 'tools'
assert not (tools / 'tasks').exists() and not (tools / 'results').exists()
assert list((tools / '.bouldercat').glob('api-*.json')) or engine.parents[1] != tools / '.bouldercat'
if number == 3:
    sys.exit('no more tokens today')
if number == 1:
    (here / 'inventory.gd').write_text(pathlib.Path({str(REPO / 'tasks/inventory/solution/inventory.gd')!r}).read_text())
    subprocess.run([sys.executable, tools / 'bouldercat', 'docs'], stdout=subprocess.DEVNULL, check=True)
print(json.dumps({{'type': 'result', 'usage': {{'input_tokens': 10 * number, 'cache_read_input_tokens': 5, 'output_tokens': 1}}}}))
""", encoding="utf-8")
        # On Windows most agents are a .cmd, that is called without saying so.
        name = self.folder / "bin" / ("my_agent.cmd" if os.name == "nt" else "my_agent")
        name.parent.mkdir()
        name.write_text(f'@"{sys.executable}" "{agent}" %*\n' if os.name == "nt" else f'#!/bin/sh\nexec "{sys.executable}" "{agent}" "$@"\n', encoding="utf-8")
        name.chmod(0o755)
        output = self.folder / "out"
        with unittest.mock.patch.dict(os.environ, {"PATH": str(name.parent) + os.pathsep + os.environ["PATH"]}):
            def go(*more: str) -> dict:
                return run("task", "run", "inventory", "--agent", "my_agent", "--output", str(output), *more)

            answer = go("--model", "none")
            self.assertEqual((answer["data"]["solved"], answer["data"]["of"]), (1, 1), answer)
            one = answer["data"]["results"][0]
            self.assertEqual((one["ended"], one["commands"], one["tokens"]), ("by itself", {"docs": 1}, {"input": 15, "output": 1}))
            self.assertEqual(codes(go("--model", "another")), ["other_run"])
            # Going on where it was, until the agent can't any more, and then once more.
            stopped = go("--model", "none", "--tries", "3")
            self.assertEqual(codes(stopped), ["agent_failed"], stopped)
            self.assertEqual(json.loads((output / "result.json").read_text(encoding="utf-8"))["of"], 2)
            answer = go("--model", "none", "--tries", "3")["data"]
        self.assertEqual((answer["solved"], answer["of"], answer["always_solved"], answer["tasks_done"]), (1, 3, 0, 1), answer)
        self.assertEqual(answer["tasks"]["inventory"]["tokens"], {"mean": 29.3, "least": 16, "most": 46})
        self.assertEqual((self.folder / "tries").read_text(encoding="utf-8"), "xxxx")
        self.assertNotIn(str(self.folder), (output / "result.json").read_text(encoding="utf-8"))
        self.assertEqual(sorted(p.name for p in output.iterdir()), ["inventory", "inventory-2", "inventory-2.log", "inventory-3", "inventory-3.log", "inventory.log", "result.json"])
        self.assertEqual(run("task", "results", str(output))["data"]["results"][0]["tasks"], answer["tasks"])
        self.assertEqual(codes(run("task", "run", "--agent", "no_such_program")), ["agent_not_found"])

    def test_results_of_before_can_be_read(self) -> None:
        found = {r["file"]: r for r in run("task", "results")["data"]["results"]}
        first = found["gpt-6-astra-2026-12-28-harder.json"]
        self.assertEqual((first["solved"], first["of"], first["always_solved"]), (2, 2, 2))
        self.assertEqual(first["tasks"]["conveyor_belts"], {"tries": 1, "solved": 1, "seconds": {"mean": 232.3, "least": 232.3, "most": 232.3}})
        self.assertEqual(codes(run("task", "results", str(self.folder))), ["result_not_found"])

    def test_export(self) -> None:
        path = Path(self.new("balance"))
        (path / "policy.json").write_text('{"layers": [{"weights": [[1, 1, 1, 1]], "bias": [0]}]}', encoding="utf-8")

        def files() -> set[Path]:
            return {p.relative_to(path) for p in path.rglob("*") if not {".godot", ".bouldercat"} & set(p.parts)}

        run("check", str(path))  # This makes the .import files.
        before = files()
        answer = run("export", str(path))
        starts_here = engine.host() != "linux" or engine.machine() == "x86_64"
        self.assertEqual((answer["problems"], answer["data"].get("tried")), ([], starts_here), answer)
        made = Path(answer["data"]["game"])
        if made.suffix == ".zip":  # On a Mac a game is a folder.
            with zipfile.ZipFile(made) as archive:
                self.assertIn(b"policy.json", archive.read(next(name for name in archive.namelist() if name.endswith(".pck"))))
        else:
            self.assertIn(b"policy.json", made.read_bytes())
        self.assertEqual(files(), before)
        project = path / "project.godot"
        project.write_text(project.read_text(encoding="utf-8").replace("[application]\n", '[application]\n\nconfig/description="Keep a \\"pole\\"\nupright"', 1), encoding="utf-8")
        answer = run("export", str(path), "--platform", "web", "--output", str(self.folder / "web"))
        self.assertTrue(answer["ok"], answer)
        page = (self.folder / "web" / "index.html").read_text(encoding="utf-8")
        self.assertIn('<meta name="description" content="Keep a &quot;pole&quot; upright">', page)
        self.assertRegex(page, "<title>\\w+</title>")
        self.assertTrue({"index.html", "index.pck", "index.wasm"} <= set(answer["data"]["files"]))
        self.assertTrue({"res://main.gd", "res://addons/bouldercat/"} <= {one["file"] for one in answer["data"]["sizes"]["largest"]}, answer["data"]["sizes"])
        self.assertEqual(answer["data"]["tried"], bool(browser.find()), answer)
        if browser.find():
            self.assertEqual((answer["problems"], Path(answer["data"]["picture"]).read_bytes()[:4]), ([], b"\x89PNG"))
        self.assertNotIn(b"127.0.0.1", (self.folder / "web" / "index.html").read_bytes())
        self.assertEqual(codes(run("export", str(path), "--output", str(self.folder / "web"))), ["folder_not_empty"])
        self.assertEqual(codes(run("export", str(path), "--output", str(path / "made"))), ["usage"])
        # Only wrong in the finished game, so only starting it finds this.
        main = path / "main.gd"
        text = main.read_text(encoding="utf-8")
        main.write_text(text + '\n\nfunc _enter_tree() -> void:\n\tif not OS.has_feature("editor"):\n\t\tget_node("Nobody")\n', encoding="utf-8")
        self.assertEqual(run("export", str(path))["ok"], not starts_here)
        main.write_text(text + "\nvar wrong: int = nothing_here\n", encoding="utf-8")
        answer = run("export", str(path))
        self.assertIn("script_error", codes(answer))
        self.assertNotIn("game", answer["data"])

    def test_what_takes_the_room_in_a_finished_game(self) -> None:
        def picture(wide: int, high: int) -> bytes:
            chance = Random(wide)
            parts = ((b"IHDR", struct.pack(">IIBBBBB", wide, high, 8, 2, 0, 0, 0)), (b"IDAT", zlib.compress(b"".join(b"\0" + chance.randbytes(wide * 3) for _ in range(high)))), (b"IEND", b""))
            return b"\x89PNG\r\n\x1a\n" + b"".join(struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data)) for kind, data in parts)

        nodes = """
Main Node2D - script=ExtResource("1")
Small Node2D . scale=Vector2(0.5, 0.5)
A Sprite2D Small scale=Vector2(0.2, 0.2); texture=ExtResource("rock")
B Sprite2D . scale=Vector2(0.8, 0.8); texture=ExtResource("large")
C Sprite2D . scale=Vector2(0.1, 0.1); texture=ExtResource("loaded")
"""
        links = "".join(f'[ext_resource type="Texture2D" path="res://art/{name}.png" id="{name}"]\n' for name in ("rock", "large", "loaded"))
        path = Path(self.write({**{f"{name}.gd": "extends Node\n" for name in ("player", "bullet", "child")}, "main.gd": 'extends Node2D\n\n\nfunc _ready() -> void:\n\t$C.texture = load("res://art/loaded.png")\n', "main.tscn": self.scene(nodes, links)}))
        (path / "art").mkdir()
        for name, wide in (("rock", 800), ("large", 820), ("loaded", 700)):
            (path / "art" / f"{name}.png").write_bytes(picture(wide, 600))
        with wave.open(str(path / "art" / "music.wav"), "wb") as sound:
            sound.setparams((2, 2, 44100, 0, "NONE", ""))
            sound.writeframes(Random(1).randbytes(44100 * 4 * 50))
        answer = run("export", str(path))
        self.assertEqual({p["code"]: (p["severity"], p["file"]) for p in answer["problems"]}, {"picture_larger_than_drawn": ("warning", "res://main.tscn"), "sound_takes_much_room": ("warning", "res://art/music.wav")}, answer)
        self.assertIn("nothing draws it larger than 80x60", next(p["message"] for p in answer["problems"] if p["code"] == "picture_larger_than_drawn"))
        sizes = answer["data"]["sizes"]
        self.assertEqual([(one["file"], one.get("size")) for one in sizes["largest"][:4]], [("res://art/music.wav", None), ("res://art/large.png", "820x600"), ("res://art/rock.png", "800x600"), ("res://art/loaded.png", "700x600")])
        self.assertAlmostEqual(sizes["engine"] + sizes["game"], answer["data"]["megabytes"], delta=0.2)
        self.assertGreater(sizes["engine"], 20)
        self.assertEqual(list(sizes["kinds"])[:2], ["pictures", "sounds"])
        self.assertAlmostEqual(sum(sizes["kinds"].values()), sizes["game"], delta=0.01)
        self.assertGreater(sizes["largest"][0]["before_import"], 2 * sizes["largest"][0]["megabytes"])

    def test_export_for_android(self) -> None:
        path, key = Path(self.new("2d")), self.folder / "keys" / "own.pem"
        project = path / "project.godot"
        text = project.read_text(encoding="utf-8").replace("[application]\n", '[application]\n\nconfig/version="1.2.3"\nconfig/id="com.example.tested"')
        project.write_text(re.sub(r"viewport_width=\d+", "viewport_width=300", text), encoding="utf-8")
        (path / "online.gd").write_text("extends HTTPRequest\n", encoding="utf-8")
        before = project.read_bytes()
        answer = run("export", str(path), "--platform", "android", "--key", str(key))
        self.assertEqual((answer["ok"], answer["data"].get("tried"), sorted(codes(answer))), (True, False, ["no_icon", "phone_no_touch", "phone_orientation"]), answer)
        self.assertEqual((answer["data"]["id"], answer["data"]["key"], project.read_bytes()), ("com.example.tested", str(key.resolve()), before))
        made = Path(answer["data"]["game"])
        self.assertGreater(answer["data"]["sizes"]["kinds"]["scripts"], 0)
        with zipfile.ZipFile(made) as archive:
            names, manifest = archive.namelist(), archive.read("AndroidManifest.xml")
            self.assertIsNone(archive.testzip())
        self.assertIn("assets/project.binary", names)
        self.assertEqual(sorted(name for name in names if name.endswith("libgodot_android.so")), [f"lib/{kind}/libgodot_android.so" for kind in ("arm64-v8a", "armeabi-v7a", "x86_64")])
        for word, there in (("com.example.tested", True), ("1.2.3", True), ("android.permission.INTERNET", True), ("android.permission.VIBRATE", False)):
            self.assertEqual(word.encode("utf-16-le") in manifest, there, word)
        self.assertIn((1002003).to_bytes(4, "little"), manifest)
        # The program of Google that checks this is there on the computers of GitHub, and on those of people who make apps.
        tools = sorted(Path(os.environ.get("ANDROID_HOME") or os.devnull).glob("build-tools/*/apksigner*"))
        checker = shutil.which("apksigner") or (str(tools[-1]) if tools else None)
        if checker:
            done = subprocess.run([checker, "verify", "-v", str(made)], stdin=subprocess.DEVNULL, capture_output=True, encoding="utf-8", timeout=120)
            self.assertIn("(APK Signature Scheme v2): true", done.stdout, done.stderr)
        self.assertEqual(codes(run("export", str(path), "--platform", "android", "--key", str(path / "my.pem"))), ["usage"])
        self.assertEqual(codes(run("export", str(path), "--platform", "web", "--install")), ["usage"])

    def test_models(self) -> None:
        # Every kind twice, on four engines at once.
        jobs = [{"recipe": make(Random(seed), ""), "materials": {}, "seed": seed, "moves": False, "leaves": "", "file": ""} for _, make in models.KINDS.values() for seed in (1, 2)]
        with tempfile.TemporaryDirectory() as folder:
            def build(number: int) -> list[dict]:
                (place := Path(folder) / str(number)).mkdir()
                return model._build(engine.find(None)["path"], [{**job, "file": str(place / f"{i}.res")} for i, job in enumerate(jobs[number::4])], place, 200)

            with ThreadPoolExecutor(4) as together:
                for number, answers in enumerate(together.map(build, range(4))):
                    for answer, kind in zip(answers, [kind for kind in models.KINDS for _ in range(2)][number::4]):
                        self.assertNotIn("wrong", answer, kind)
                        self.assertEqual(answer["floats"], [], kind)
                        self.assertTrue(-1.5 < answer["lowest"] < 0.05 and 0 < answer["triangles"] < 13000 and max(answer["size"]) < 12, (kind, answer["lowest"], answer["triangles"], answer["size"]))
                        self.assertTrue(answer["solids"] or kind in ("bush", "grass", "fern", "flower"), kind)

    def test_people_and_animals(self) -> None:
        """They stand on the ground in every clip that says so, and in a game they do what their CharacterBody3D does."""
        path = Path(self.new("3d"))
        hero = run("model", str(path), "models/hero", "--make", "person", "--clip", "walk")
        self.assertEqual((hero["ok"], hero["problems"], Path(hero["data"]["picture"]).is_file(), "RightHand" in hero["data"]["bones"]), (True, [], True, True), hero)
        self.assertTrue(1.0 < hero["data"]["clips"]["walk"]["speed"] < 2.0 < 3.0 < hero["data"]["clips"]["run"]["speed"] < 6.0, hero)
        again = run("model", str(path), "models/again", "--recipe", hero["data"]["recipe"])
        self.assertEqual((again["data"]["clips"], again["data"]["triangles"]), (hero["data"]["clips"], hero["data"]["triangles"]), again)
        recipe = path / "dancer.json"
        recipe.write_text('{"make": "slime", "clips": {"nod": {"seconds": 1, "turn": {"Top": [0, 20]}}}}', encoding="utf-8")
        self.assertIn("nod", run("model", str(path), "models/slime", "--recipe", str(recipe))["data"]["clips"])
        run("model", str(path), "models/fish", "--make", "fish")
        for arguments, code in ((("models/a", "--make", "dog", "--moves"), "usage"), (("models/a", "--make", "dog", "--clip", "fly"), "usage"), (("models/a", "--make", "rock", "--clip", "walk"), "usage"), (("models/a", "--make", "dog", "--clip", "walk", "--count", "2"), "usage")):
            self.assertEqual(codes(run("model", str(path), *arguments)), [code], arguments)
        put = run("scene", str(path), "main.tscn", "--edit", '[{"remove": "Player/Mesh"}, {"add": "res://models/hero.tscn", "name": "Hero", "parent": "Player", "set": {"position": [0, -0.9, 0]}}]')
        self.assertTrue(put["ok"], put)
        (path / "tests" / "test_bodies.gd").write_text("""extends RefCounted


func test_the_player_has_a_body(t) -> void:
	var game: Node3D = await t.scene("res://main.tscn")
	var hero: BcBody = game.get_node("Player/Hero")
	await t.frames(30)
	t.eq(hero.player.current_animation, "idle")
	await t.frames(30, ["move_right"])
	t.eq(hero.player.current_animation, "run")
	t.near(hero.global_basis.z.dot(Vector3.RIGHT), 1.0, 0.02)
	await t.frames(8, ["move_right", "jump"])
	t.eq(hero.player.current_animation, "jump")
	await t.frames(30, ["move_right"])
	t.eq(hero.player.current_animation, "fall")
	await t.frames(60)
	hero.act("wave")
	t.ok(hero.is_acting())
	await t.frames(5)
	t.eq(hero.player.current_animation, "wave")
	await t.frames(110)
	t.ok(not hero.is_acting())
	t.eq(hero.player.current_animation, "idle")
	hero.act("die", true)
	await t.frames(120)
	t.ok(hero.is_acting(), "it stays down")


func test_the_feet_stand_on_the_ground(t) -> void:
	var hero: Node3D = await t.scene("res://models/hero.tscn")
	var skeleton: Skeleton3D = hero.get_node("Skeleton")
	hero.set_script(null)
	var player: AnimationPlayer = hero.get_node("Clips")
	for clip: String in ["idle", "walk", "run", "attack"]:
		player.play(clip, 0.0)
		for i in 10:
			player.seek(player.get_animation(clip).length * i / 10.0, true)
			await t.frames(1)
			var lowest := INF
			for name: String in ["LeftFoot", "RightFoot"]:
				var foot := skeleton.find_bone(name)
				var pose := skeleton.get_bone_global_pose(foot)
				var high := skeleton.get_bone_global_rest(foot).origin.y
				for along: float in [-0.07, 0.16]:
					lowest = minf(lowest, (pose * Vector3(0, -high, along)).y)
			t.ok(lowest > -0.02 and lowest < 0.1, "%s at %d: %.3f" % [clip, i, lowest])


func test_moved_by_another_node(t) -> void:
	var fish: BcBody = await t.scene("res://models/fish.tscn")
	await t.frames(20)
	t.eq(fish.player.current_animation, "idle")
	for i in 40:
		fish.position.x -= 0.02
		await t.frames(1)
	t.eq(fish.player.current_animation, "swim")
	t.ok(fish.basis.z.x < -0.9, "it looks where it goes")
""", encoding="utf-8")
        answer = run("test", str(path))
        self.assertEqual((answer["ok"], answer["problems"]), (True, []), answer)

    def test_models_in_a_game(self) -> None:
        path = Path(self.new("3d"))
        made = run("model", str(path), "models/crate", "--make", "crate", "--moves")
        self.assertEqual((made["problems"], made["data"]["scene"], made["data"]["size"]), ([], "res://models/crate.tscn", [1.0, 1.0, 1.0]), made)
        self.assertTrue(Path(made["data"]["picture"]).is_file())
        again = run("model", str(path), "models/again", "--recipe", made["data"]["recipe"])
        self.assertEqual(again["data"]["triangles"], made["data"]["triangles"], again)
        run("texture", str(path), "textures/wall", "--make", "plaster", "--size", "64")
        house = run("model", str(path), "models/house", "--make", "house", "--use", "wall=textures/wall")
        self.assertEqual((house["ok"], house["problems"]), (True, []), house)
        trees = run("model", str(path), "models/tree", "--make", "tree", "--count", "2")
        self.assertEqual([m["scene"] for m in trees["data"]["models"]], ["res://models/tree_1.tscn", "res://models/tree_2.tscn"], trees)
        self.assertFalse((path / ".bouldercat" / "row.tscn").exists())
        high = run("model", str(path), "models/high", "--recipe", '{"parts": [{"shape": "box", "size": 1, "at": [0, 0.5, 0]}, {"shape": "ball", "radius": 0.2, "at": [0, 3, 0]}]}')
        self.assertEqual(([p["code"] for p in high["problems"]], "2 (ball)" in high["problems"][0]["message"]), (["part_floats"], True), high)
        for arguments, code in ((("models/a", "--make", "nothing"), "model_unknown"), (("../a", "--make", "rock"), "outside_project"), (("models/a",), "usage"), (("models/a", "--recipe", '{"parts": 1}'), "bad_recipe"), (("models/a", "--make", "rock", "--use", "wall=textures/wall"), "usage")):
            self.assertEqual(codes(run("model", str(path), *arguments)), [code], arguments)
        (path / "yard.tscn").write_text('[gd_scene load_steps=3 format=3]\n\n[ext_resource type="PackedScene" path="res://models/crate.tscn" id="1"]\n\n[sub_resource type="WorldBoundaryShape3D" id="1"]\n\n[node name="Yard" type="StaticBody3D"]\n\n[node name="Ground" type="CollisionShape3D" parent="."]\nshape = SubResource("1")\n\n[node name="Crate" parent="." instance=ExtResource("1")]\ntransform = Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 2, 0)\n', encoding="utf-8")
        (path / "tests" / "test_models.gd").write_text("""extends RefCounted


func test_crate_lands(t) -> void:
	var yard: Node3D = await t.scene("res://yard.tscn")
	await t.frames(120)
	t.near(yard.get_node("Crate").position.y, 0.0, 0.05)


func test_through_the_door_and_not_through_the_wall(t) -> void:
	var house: Node3D = await t.scene("res://models/house.tscn")
	await t.frames(3)
	var person := PhysicsShapeQueryParameters3D.new()
	person.shape = CapsuleShape3D.new()
	person.shape.radius = 0.3
	person.shape.height = 1.7
	person.motion = Vector3(0, 0, -4)
	var ways := []
	for i in 37:
		person.transform.origin = Vector3(-1.8 + i * 0.1, 1.2, 5.0)
		ways.append(house.get_world_3d().direct_space_state.cast_motion(person)[0])
	t.ok(ways.max() == 1.0, "the door is open")
	t.ok(ways.count(1.0) < 8 and ways.min() < 0.6, "and the wall is closed")


func test_leaves(t) -> void:
	var mesh: ArrayMesh = load("res://models/tree_1.res")
	var names := range(mesh.get_surface_count()).map(func(i: int) -> String: return mesh.surface_get_name(i))
	t.eq(mesh.surface_get_material(names.find("leaves")).shader.resource_path, "res://addons/bouldercat/leaves.gdshader")
	t.ok(mesh.surface_get_array_len(names.find("leaves")) > 1000)
""", encoding="utf-8")
        answer = run("test", str(path))
        self.assertEqual((answer["ok"], answer["problems"]), (True, []), answer)
        self.assertEqual(run("check", str(path))["problems"], [])

    def test_a_scene_without_a_camera(self) -> None:
        path = Path(self.new("2d"))
        (path / "enemy.tscn").write_text('[gd_scene format=3]\n\n[node name="Enemy" type="Node2D"]\n\n[node name="Body" type="Polygon2D" parent="."]\ncolor = Color(1, 0, 0, 1)\npolygon = PackedVector2Array(-20, -20, 20, -20, 20, 20, -20, 20)\n', encoding="utf-8")
        (path / "thing.tscn").write_text('[gd_scene load_steps=2 format=3]\n\n[sub_resource type="BoxMesh" id="1"]\n\n[node name="Thing" type="MeshInstance3D"]\nmesh = SubResource("1")\n', encoding="utf-8")
        seen = run("shot", str(path), "--scene", "res://enemy.tscn", "--describe", "--at", "0.1")
        self.assertIn("a camera of the tool", seen["data"]["seen_with"])
        body = seen["data"]["pictures"][0]["seen"][0]
        self.assertEqual((body["path"], body["x"] + body["width"] // 2), ("Enemy/Body", 320), seen)  # The game is 640 wide.
        seen = run("shot", str(path), "--scene", "res://thing.tscn", "--at", "0.1,0.2")
        self.assertEqual((seen["problems"], "light" in seen["data"]["seen_with"]), ([], True), seen)
        self.assertNotEqual(*(Path(p["path"]).read_bytes() for p in seen["data"]["pictures"]))
        self.assertNotIn("seen_with", run("shot", str(path), "--at", "0.1")["data"])

    def test_materials(self) -> None:
        path = Path(self.new("3d"))

        def make(name: str, *more: str) -> dict:
            return run("texture", str(path), f"textures/{name}", *more)

        with ThreadPoolExecutor(3) as together:
            made = dict(zip(materials.KINDS, together.map(lambda kind: make(kind, "--make", kind, "--size", "64"), materials.KINDS)))
        for kind, answer in made.items():
            self.assertEqual((answer["problems"], answer["data"]["material"]), ([], f"res://textures/{kind}.tres"), answer)
            self.assertEqual((path / "textures" / f"{kind}_glow.png").is_file(), kind == "lava")
        first = (path / "textures" / "brick.png").read_bytes()
        make("again", "--recipe", made["brick"]["data"]["recipe"], "--size", "64")
        self.assertEqual((path / "textures" / "again.png").read_bytes(), first)
        make("other", "--make", "brick", "--size", "64", "--seed", "2")
        self.assertNotEqual((path / "textures" / "other.png").read_bytes(), first)
        blue = make("blue", "--make", "brick", "--size", "64", "--color", "#3050c0")["data"]["color"]
        self.assertGreater(int(blue[5:], 16), int(blue[1:3], 16) * 1.5, blue)
        tile = make("tile", "--make", "dirt", "--pixels", "16", "--colors", "5")
        self.assertEqual((tile["data"]["pictures"], "material" in tile["data"]), (["res://textures/tile.png"], False))
        (path / "textures" / "own.png").write_bytes(first)
        (path / "own.tres").write_text('[gd_resource type="StandardMaterial3D" load_steps=2 format=3]\n\n[ext_resource type="Texture2D" path="res://textures/own.png" id="1"]\n\n[resource]\nalbedo_texture = ExtResource("1")\n', encoding="utf-8")
        answer = run("check", str(path))
        self.assertEqual([(p["code"], p["file"], p["line"], p["severity"]) for p in answer["problems"]], [("texture_flickers", "res://own.tres", 6, "warning")])
        (path / "tests" / "test_textures.gd").write_text("""extends RefCounted


func test_no_seam(t) -> void:
	for file in DirAccess.get_files_at("res://textures"):
		if not file.ends_with(".png"):
			continue
		var image := Image.load_from_file(ProjectSettings.globalize_path("res://textures/" + file))
		var last := image.get_width() - 1
		var most := 0.0
		for x in last:
			most = maxf(most, maxf(step(image, x, x + 1, false), step(image, x, x + 1, true)))
		t.ok(step(image, last, 0, false) <= most * 1.2 + 0.01 and step(image, last, 0, true) <= most * 1.2 + 0.01, file)


## How much two columns or rows differ.
func step(image: Image, a: int, b: int, is_row: bool) -> float:
	var sum := 0.0
	for k in image.get_width():
		var one := image.get_pixel(k, a) if is_row else image.get_pixel(a, k)
		var two := image.get_pixel(k, b) if is_row else image.get_pixel(b, k)
		sum += absf(one.r - two.r) + absf(one.g - two.g) + absf(one.b - two.b)
	return sum / image.get_width()


func test_as_the_engine_reads_them(t) -> void:
	var material: ORMMaterial3D = load("res://textures/lava.tres")
	t.ok(material.emission_enabled and material.emission_texture and material.normal_texture.get_image().has_mipmaps())
	var colors := {}
	var tile := Image.load_from_file(ProjectSettings.globalize_path("res://textures/tile.png"))
	for y in tile.get_height():
		for x in tile.get_width():
			colors[tile.get_pixel(x, y)] = true
	t.eq([tile.get_size(), colors.size()], [Vector2i(16, 16), 5])
""", encoding="utf-8")
        answer = run("test", str(path), "--filter", "test_textures")
        self.assertEqual((answer["data"]["passed"], answer["problems"]), (2, []))

    def test_textures_on_the_ground(self) -> None:
        path = Path(self.new("world"))
        answer = run("texture", str(path), "textures/land", "--ground", "grass,rock,snow,dirt", "--size", "64")
        self.assertEqual((answer["problems"], answer["data"]["made"]["steep"], len(answer["data"]["colors"])), ([], "rock", 4), answer)
        run("scene", str(path), "main.tscn", "--edit", '[{"node": "Ground", "set": {"material": "res://textures/land.tres"}}]')
        self.assertEqual(run("check", str(path))["problems"], [])
        (path / "tests" / "test_land.gd").write_text("""extends RefCounted


func test_land(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	var land: ShaderMaterial = main.ground.material
	for name: String in ["colors", "normals", "surfaces"]:
		var pictures: TextureLayered = land.get_shader_parameter(name)
		t.eq([pictures.get_layers(), pictures.get_width(), pictures.has_mipmaps()], [4, 64, true], name)
	t.eq(land.get_shader_parameter("meters"), Vector4(2, 4, 3, 2))
	main.sky.weather = "rain"
	await t.frames(5)
	t.ok(land.get_shader_parameter("wet") > 0.0)
""", encoding="utf-8")
        answer = run("test", str(path), "--filter", "test_land")
        self.assertTrue(answer["ok"], answer)
        shot = run("shot", str(path), "--at", "0.2", "--size", "160x90", "--renderer", "gl_compatibility")
        self.assertEqual([p for p in shot["problems"] if "video card drivers" not in p["message"]], [])
        two = run("texture", str(path), "textures/two", "--ground", "sand,rock", "--size", "64")
        self.assertTrue(two["ok"])
        self.assertIn("patches = 0.0", (path / "textures" / "two.tres").read_text(encoding="utf-8"))
        for wrong in (["--ground", "a,b,c,d,e"], ["--ground", "grass", "--color", "#ffffff"]):
            self.assertEqual(codes(run("texture", str(path), "textures/no", *wrong)), ["usage"])

    def test_sounds_of_a_game(self) -> None:
        path = Path(self.new("2d"))
        for arguments in (("step.wav", "--make", "step", "--count", "2"), ("rain.wav", "--make", "rain"), ("coin.wav", "--make", "coin"), ("theme.wav", "--music", "retro", "--seconds", "6"), ("loud.wav", "--recipe", '{"level": 1, "layers": [{"wave": "square", "pitch": 900, "loud": [[0, 1], [0.4, 0.8], [0.45, 0]]}]}')):
            self.assertTrue(run("sound", str(path), "sounds/" + arguments[0], *arguments[1:])["ok"], arguments)
        answer = run("sound", str(path))
        self.assertEqual(([(p["code"], p["file"]) for p in answer["problems"]], answer["ok"]), ([("sound_loud", "res://sounds/loud.wav")], True), answer)
        found = {s["file"][13:]: s for s in answer["data"]["sounds"]}
        self.assertEqual({name for name, s in found.items() if s["loop"]}, {"rain.wav", "theme.wav"})  # Godot reads that from the file.
        self.assertEqual(set(found), {"step_1.wav", "step_2.wav", "rain.wav", "coin.wav", "theme.wav", "loud.wav"})
        self.assertIn("jump", answer["data"]["can_make"])
        self.assertEqual(codes(run("sound", str(path), "sounds/nothing.wav")), ["sound_not_found"])
        # The autoload of the documentation, in this game.
        code = re.findall(r"(?ms)^```gdscript\n(.*?)^```", (REPO / "docs" / "sound.md").read_text(encoding="utf-8"))[1]
        (path / "sounds.gd").write_text(code, encoding="utf-8")
        project = path / "project.godot"
        project.write_text(project.read_text(encoding="utf-8") + '\n[autoload]\n\nSounds="*res://sounds.gd"\n', encoding="utf-8")
        (path / "tests" / "test_sounds.gd").write_text("""extends RefCounted


func test_sounds(t) -> void:
	var sounds: Node = t.tree.root.get_node("Sounds")
	t.eq(sounds._players.size(), 5)
	t.eq(sounds._players.step.stream.streams_count, 2)
	sounds.play("step")
	sounds.music("theme")
	t.ok(sounds._music.playing)
	sounds.set_volume("Music", 0.5)
	t.near(AudioServer.get_bus_volume_linear(AudioServer.get_bus_index("Music")), 0.5)
""", encoding="utf-8")
        answer = run("test", str(path), "--filter", "test_sounds")
        self.assertTrue(answer["ok"], answer)

    def test_looking_up_the_engine(self) -> None:
        def first(*words: str) -> dict:
            return run("api", *words)["data"]["found"][0]

        timer = run("api", "Timer")["data"]["class"]
        self.assertIn("wait_time: float = 1.0", timer["properties"])
        self.assertIn("start(time_sec: float = -1) -> void", timer["methods"])
        self.assertEqual(timer["inherits"], ["Node", "Object"])
        self.assertEqual(first("CharacterBody2D.position")["name"], "Node2D.position")
        self.assertEqual(first("Node2D.set_visible")["name"], "CanvasItem.visible")
        self.assertIn("step: float = 1.0", first("@export_range")["signature"])
        self.assertIn("Returns", first("randf_range")["text"])
        self.assertEqual(first("scene", "change", "file")["name"], "SceneTree.change_scene_to_file")
        self.assertIn("Vector2.normalized", run("api", "Vector2.normalize")["problems"][0]["hint"])
        self.assertEqual(codes(run("api", "zzqq")), ["nothing_found"])
        for name in ("Node", "Control", "RenderingServer", "@GlobalScope"):
            self.assertLess(len(json.dumps(run("api", name))), 20000, name)
        for old, now in api.OLD.items():  # What it is called now really exists.
            answer = run("api", old)
            self.assertEqual(codes(answer), ["old_name"], old)
            self.assertTrue(answer["data"].get("found") or answer["data"]["class"]["name"] == now, old)
        small = {name.lower() for name in api.load(engine.find()["path"])}
        for names in others.ENGINES.values():
            for theirs, told in names.items():
                now = told.partition("; ")[0]
                if theirs.lower() in small:  # Then it is the class with other capital letters: Rigidbody2D.
                    continue
                answer = run("api", theirs)
                self.assertEqual(codes(answer), ["other_engine"], theirs)
                self.assertIn((answer["data"].get("class") or answer["data"]["found"][0])["name"].rpartition(".")[2], (now.rpartition(".")[2], now), theirs)
        self.assertEqual(first("GetComponent<Rigidbody>()")["name"], "Node.get_node")
        self.assertEqual(first("Random.Range")["name"], "randf_range")
        classes = api.load(engine.find()["path"])
        for base, members in others.MEMBERS.items():
            known = {i["name"] for i in classes[base]["items"]}
            for theirs, ours in members.items():
                self.assertNotIn(theirs, known, base)
                self.assertTrue(not re.fullmatch(r"\w+\(\)", ours) or ours[:-2] in known, (base, ours))
        answer = Server(REPO, None).answer({"id": 1, "method": "tools/call", "params": {"name": "api", "arguments": {"words": "Node.add_child"}}})
        self.assertEqual(answer["result"]["structuredContent"]["data"]["found"][0]["name"], "Node.add_child")

    def test_mistakes_in_scenes_have_a_place(self) -> None:
        path = self.write({
            "main.gd": "class_name Thing\nextends Node2D\n\nsignal died\n\n@export var speed := 1.0\n@export var goal: Node\n\n\nfunc stop() -> void:\n\tpass\n",
            "body.gd": "extends CharacterBody2D\n",
            "free.gd": "extends Node2D\n\n\nfunc _set(_name: StringName, _value: Variant) -> bool:\n\treturn true\n",
            "good.tscn": """[gd_scene format=3]

[ext_resource type="PackedScene" path="res://main.tscn" id="1"]
[ext_resource type="Script" path="res://free.gd" id="2"]

[sub_resource type="Curve" id="c"]
_data = [Vector2(0, 0), 0.0, 1.0, 0, 0]
point_count = 1

[node name="Good" type="Node2D"]

[node name="A" parent="." instance=ExtResource("1")]
speed = 3
goal = NodePath("../B")

[node name="B" type="Label" parent="A"]
text = "a [bracket] and
[node name=\\"no\\" type=\\"Nothing\\"]
; an \\"end\\""
theme_override_colors/font_color = Color(1, 0, 0, 1)
metadata/anything = 3

[node name="C" type="Node2D" parent="A/B"]
script = ExtResource("2")
whatever = 3

[node name="Bone" type="Bone2D" parent="."]
auto_calculate_length_and_angle = false
length = 3.0

[connection signal="died" from="A" to="A" method="stop"]
[connection signal="ready" from="A/B" to="A/B" method="queue_free"]
""",
            "bad.tscn": """[gd_scene format=3]

[ext_resource type="PackedScene" path="res://main.tscn" id="1"]
[ext_resource type="Script" path="res://body.gd" id="2"]

[sub_resource type="CircleShape2D" id="shape"]
radus = 12.0

[sub_resource type="Gradient" id="colors"]

[node name="Bad" type="Node2D"]
position = "left"

[node name="A" parent="." instance=ExtResource("1")]
sped = 3.0

[node name="B" type="Label" parent="Nobody"]

[node name="C" type="Thing" parent="."]

[node name="D" type="Area2D" parent="."]
script = ExtResource("2")

[node name="E" type="CollisionShape2D" parent="D"]
shape = SubResource("colors")

[node name="F" type="CollisionShape2D" parent="D"]

[node name="G" type="Label" parent="."]
theme_override_colors/font_colour = Color(1, 0, 0, 1)

[node name="H" parent="A"]

[connection signal="dead" from="A" to="." method="queue_free"]
[connection signal="died" from="A" to="A" method="stopp"]
[connection signal="died" from="Z" to="." method="queue_free"]
""",
        })
        problems = [p for p in run("check", path)["problems"] if p["code"].startswith("scene_")]
        self.assertEqual([(p["file"], p["line"], p["code"]) for p in problems], [("res://bad.tscn", line, f"scene_{code}") for line, code in (
            (7, "unknown_property"), (12, "wrong_value"), (15, "unknown_property"), (17, "parent_missing"), (19, "unknown_type"), (22, "wrong_script"), (25, "wrong_value"),
            (27, "no_shape"), (30, "unknown_property"), (32, "no_type"), (34, "unknown_signal"), (35, "unknown_method"), (36, "node_missing"))], problems)
        hints = {p["line"]: p.get("hint", "") for p in problems}
        self.assertIn('"radius"', hints[7])
        self.assertIn('"speed"', hints[15])
        self.assertIn('type="Node2D"', hints[19])
        self.assertIn("font_color", hints[30])

    def test_messages_of_the_engine_are_explained(self) -> None:
        path = self.folder / "messages"
        shutil.copytree(REPO / "tests/projects/messages", path)
        wrong = {
            "speling": "print(qqzzxx)", "no_class": "var a: Qqzzxx = null", "mixed": "pass\n    pass", "waits": "var a := later()", "old_call": "move_and_slide(velocity, Vector2.UP)",
            "anything": "for one: Variant in [1]: var a := one", "no_kind": "var a := null", "old_class": "var a := KinematicBody2D.new()", "old_function": "var a := OS.get_unix_time()",
            "rounds": "print(7 / get_index())", "hides": "for rotation in 3: print(rotation)",
        }
        project = self.folder / "wrong"
        project.mkdir()
        (project / "project.godot").write_text("config_version=5\n", encoding="utf-8")
        for name, line in wrong.items():
            (project / f"{name}.gd").write_text(f"extends CharacterBody2D\n\n\nfunc later() -> int:\n\tawait get_tree().process_frame\n\treturn 1\n\n\nfunc a() -> void:\n\t{line}\n", encoding="utf-8")
        (project / "takes_name.gd").write_text("extends Node\n\n\nfunc get_name() -> int:\n\treturn 1\n", encoding="utf-8")
        checked = run("check", str(project))["problems"]
        found = run("run", str(path), "--seconds", "1")["problems"] + checked
        for part, hint in hints.HINTS:
            self.assertTrue(any(part in p["message"] and p.get("hint") == hint for p in found), part)
        said = {p["file"][6:-3]: [q["hint"] for q in checked if q["file"] == p["file"] and q["code"] == "script_error"] for p in checked}
        self.assertEqual(said["old_class"], ["KinematicBody2D is a name of Godot 3. Now it is CharacterBody2D."])  # And nothing about its type.
        self.assertEqual(said["old_function"], ["get_unix_time is a name of Godot 3. Now it is Time.get_unix_time_from_system."])

    def test_what_was_meant(self) -> None:
        start = "extends Node3D\n\nvar health := 3\n\n\nfunc _ready() -> void:\n\t"
        written = {  # A line of another engine or language, or with a typing error, and a part of the hint.
            "Instantiate(null)": "PackedScene.instantiate", "transform.position = Vector3()": "without transform", "print([1].push(2))": "append()", "print(\"a\".upper())": "to_upper()",
            "print(None)": "null", "helth -= 1": "Did you mean health?", "lookAt(Vector3.ZERO)": "Did you mean look_at?", "print(Vector3.up)": "Did you mean UP?", "var t := Timr.new()": "Did you mean Timer?",
            "print(move_towrd(1, 2, 3))": "Did you mean move_toward?", "health++": "a += 1", "if (true) {": "No { }", "var a = true ? 1 : 2": "a if condition else b", "for (int i = 0; i < 3; i++)": "for i in 3:",
            "float x = 1.0": "var speed", "var a = [x * 2 for x in [1]]": "list.map", "var a = f\"{health}\"": "format", "var a = new Node()": "Enemy.new()", "try:": "no exceptions", "print \"a\"": "print(", "else if health:": "elif",
        }
        files = {f"line{number}.gd": start + line + "\n" for number, line in enumerate(written)}
        files |= {
            "top1.gd": "using UnityEngine;\n", "top2.gd": "extends Node\n\ndef hit():\n\tpass\n", "top3.gd": "extends Node\n\npublic float speed = 5f;\n", "top4.gd": "extends Node\n\nvoid Start() {\n}\n",
            "top5.gd": "extends Node\n\n[SerializeField] var a = 1\n", "top6.gd": "extends Node\n\n\nfunc hit()\n\tpass\n",
            "main.gd": "extends Node\n\n\nfunc _ready() -> void:\n\tvar other: Variant = self\n\tother.add_chidl(null)\n",
            "main.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://main.gd" id="1"]\n\n[node name="Main" type="Node"]\nscript = ExtResource("1")\n\n[node name="Ball" type="Rigidbody" parent="."]\n',
        }
        path = self.write(files)
        found = {p["file"][6:]: p for p in reversed(run("check", path)["problems"]) if "file" in p}
        for number, (line, hint) in enumerate(written.items()):
            self.assertIn(hint, found[f"line{number}.gd"].get("hint", ""), line)
        for number, hint in enumerate(("Nothing has to be imported", "begins with func", "Everything is public", "begins with func", "annotation", "end with a colon"), 1):
            self.assertIn(hint, found[f"top{number}.gd"].get("hint", ""))
        self.assertEqual(found["main.tscn"]["hint"], 'Did you mean "RigidBody3D"?')
        problems = [p for p in run("check", path)["problems"] if p.get("file") == "res://line0.gd"]
        self.assertEqual([p["code"] for p in problems], ["script_error"])  # And not also that the script failed to load.
        (Path(path) / "main.tscn").write_text(files["main.tscn"].replace("Rigidbody", "RigidBody3D"), encoding="utf-8")
        self.assertEqual(run("run", path, "--seconds", "0.1")["problems"][0]["hint"], "Did you mean add_child?")

    def test_mistakes_repaired_by_a_command(self) -> None:
        lines = {  # What somebody wrote, and what it becomes.
            "velocity = move_and_slide(velocity, Vector2.UP)": "move_and_slide()", "moveAndSlide()": "move_and_slide()", "helth -= 1": "health -= 1", "print(\"Health: \" + health)": "print(\"Health: \" + str(health))",
            "var got = later()": "var got = await later()", "print(f\"{health} of {3:.1f}%\")": "print(\"%s of %.1f%%\" % [health, 3])", "health++": "health += 1", "if health === 3 then:": "if health == 3:",
            "yield(get_tree(), \"idle_frame\")": "await get_tree().process_frame", "$Button.connect(\"pressed\", self, \"_on_hit\", [1])": "$Button.pressed.connect(_on_hit.bind(1))", "print(None, True)": "print(null, true)",
            "var most := settings[\"most\"]": "var most = settings[\"most\"]", "foe.Hit(3)  // now": "foe.hit(3)  # now", "float half = 0.5f;": "var half: float = 0.5", "var how = health > 1 ? \"a ? b\" : \"else\"": "var how = \"a ? b\" if health > 1 else \"else\"",
            "var big := preload(\"res://icon.svg\")": "var big := preload(\"res://art/icon.svg\")", "if Input.is_action_pressed(\"Jump\"):": "if Input.is_action_pressed(\"jump\"):", "foe.HIT(1)": "foe.hit(1)",
            "print(rand_range(0, 1), [1].length(), \"rand_range else if\")": "print(randf_range(0, 1), [1].size(), \"rand_range else if\")", "var picture: Sprit2D = null": "var picture: Sprite2D = null",
        }
        left = ["count_lives()", "print(Vector2.nowhere)", "print(live)"]  # Not clear enough: these stay, and are told.
        parts, wanted = [], []
        for number, (was, now) in enumerate([*lines.items(), *zip(left, left)]):
            after = "\n\t\tpass" if was.startswith("if ") else ""
            parts.append(f"func line{number}() -> void:\n\t{was}{after}\n")
            wanted.append(f"func line{number}() -> void:\n\t{now}{after}\n")
        top = "extends {0}\n\n{1}export(int, 1, 9) var health = 3\n{1}onready var button = $Buton\nvar settings = {{\"most\": 3}}\nvar foe = self\nvar lives = 3\n\n\nfunc hit(n: int) -> void:\n\thealth -= n\n\n\nfunc later() -> int:\n\tawait get_tree().process_frame\n\treturn 1\n\n\nfunc _on_hit(n: int) -> void:\n\thit(n)\n\n\n"
        process = "func _process():\n\tpass\n\n\n"
        scene = '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://Main.gd" id="1"]\n[ext_resource type="Texture2D" path="res://icon.svg" id="2"]\n\n[node name="Main" type="KinematicBody2D"]\nscript = ExtResource("1")\n\n[node name="Button" type="Button" parent="."]\nrect_position = Vector2(3, 4)\ntext = "text"\n\n[node name="Picture" type="Sprite2D" parent="Buton"]\nmodulat = Color(1, 0, 0, 1)\ntexture = ExtResource("2")\n\n[connection signal="presed" from="Button" to="." method="_on_hit"]\n'
        path = self.write({
            "main.gd": top.format("KinematicBody2D", "").replace("var foe", "var velocity = Vector2()\nvar foe") + process + "\n\n".join(parts), "main.tscn": scene, "art/icon.svg": '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"/>',
            "spaces.gd": "extends Node\n\n\nfunc a() -> void:\n\tif true:\n\t\tprint(1)\n    print(2)\n", "colon.gd": "extends Node\n\n\nfunc a(n: int) -> void\n\tif n > 3\n\t\tprint(1)\n",
        })
        spaces = Path(path) / "spaces.gd"
        spaces.write_bytes(spaces.read_bytes().replace(b"\r", b"").replace(b"\n", b"\r\n"))
        run("input", path, "jump", "--keys", "Space")
        told = run("check", path)
        self.assertIn("--fix", told["next"][0])
        answer = run("check", path, "--fix")
        main = (Path(path) / "main.gd").read_text(encoding="utf-8")
        expected = top.format("CharacterBody2D", "@").replace("@export(int, 1, 9) var health", "@export_range(1, 9) var health: int").replace("$Buton", "$Button") + "func _process(_delta: float) -> void:\n\tpass\n\n\n" + "\n\n".join(wanted)
        self.assertEqual(main.split("\n"), expected.split("\n"))
        self.assertEqual((Path(path) / "main.tscn").read_text(encoding="utf-8"), scene.replace("Main.gd", "main.gd").replace("res://icon", "res://art/icon").replace("KinematicBody2D", "CharacterBody2D").replace("rect_position", "position").replace("Buton", "Button").replace("modulat ", "modulate ").replace("presed", "pressed"))
        self.assertEqual(spaces.read_bytes(), b"extends Node\r\n\r\n\r\nfunc a() -> void:\r\n\tif true:\r\n\t\tprint(1)\r\n\tprint(2)\r\n")
        self.assertEqual((Path(path) / "colon.gd").read_text(encoding="utf-8"), "extends Node\n\n\nfunc a(n: int) -> void:\n\tif n > 3:\n\t\tprint(1)\n")
        errors = {main.split("\n")[p["line"] - 1].strip() for p in answer["problems"] if p["code"] == "script_error"}
        self.assertEqual(errors, set(left))
        for one in answer["data"]["fixed"]:  # The numbers are those of the file as it is now.
            text = (Path(path) / one["file"][6:]).read_text(encoding="utf-8").split("\n")
            if one["now"] and one["file"] != "res://spaces.gd":
                self.assertEqual(text[one["line"] - 1].strip(), one["now"])
        self.assertEqual(run("check", path, "--fix")["data"]["fixed"], [])

    def test_names_that_nothing_has(self) -> None:
        path = self.write({"main.gd": """extends Node2D

signal began


func hurt(n: int) -> void:
	print(n)


func _input(event) -> void:
	var other = get_parent()
	other.hrut(3)
	other.explode()
	print(event.scancode, event.butotn_index)
	other.list.push(3)
	var data = JSON.parse_string("{}")
	print(data.anything, data["what"].ever, data.made)
	data.own = 3
	print(data.own, other.began, other.position.x, other.data.size(), event.key.Kind)
""", "data.json": '{"made": 3}'})
        found = {p["message"].split('"')[1]: (p["line"], p["hint"]) for p in run("check", path)["problems"] if p["code"] == "script_unknown_member"}
        self.assertEqual({name: line for name, (line, _) in found.items()}, {"hrut": 12, "explode": 13, "scancode": 14, "butotn_index": 14, "push": 15})
        self.assertEqual(found["hrut"][1], "Did you mean hurt?")
        self.assertIn("InputEventKey.keycode", found["scancode"][1])
        self.assertIn("With an Array it is: append()", found["push"][1])

    def test_format_changes_nothing_that_counts(self) -> None:
        script = r"""extends Node2D
var a:int=3
var  list=[1,2 , 3]
var words={'a':1,"b" : [ 2 ]}
enum Kind{ONE,TWO}
func _ready()->void:

    if(a==3):
        print (  'x "y"', 'it\'s' , -a , a -1, a- -1, a*-2, !a==3, !(a==3)||true&&false)


        list [0]=0xFF;
    var f:=func(x):return -x
    print(f.call( 3 ), "%d%%"%[a], list, words, a%2, .5, 5., a if!a else-a, Kind . TWO)
    print(more(1,2 ,3), choose([1,2,3]), choose({"k":4}), ~a, a**2, not a in list, long)
    long_line(1,
            2)
    get_tree() . quit( )
func more(first,...rest)->Array:return [first,rest]
# What it is.
func choose(x):
    match(x):
        [1,..]: return "one"
        {"k":var v,..}:
            return v
    return null
var long='''
  stays   as,it is
'''
func long_line(b:=1,c=2): print(b+c)
"""
        path = self.write({"main.gd": script})

        def said() -> list[str]:
            out = subprocess.run([engine.find("")["path"], "--headless", "--path", path], capture_output=True, text=True, timeout=60)
            return [line for line in (out.stdout + out.stderr).split("\n") if line]

        run("check", path)
        before = said()
        self.assertEqual(run("format", path, "--dry-run")["data"]["changed"][0]["file"], "res://main.gd")
        self.assertEqual((Path(path) / "main.gd").read_text(encoding="utf-8"), script)
        self.assertEqual(len(run("format", path)["data"]["changed"]), 1)
        after = (Path(path) / "main.gd").read_text(encoding="utf-8")
        for part in ("var list = [1, 2, 3]\n", 'var words = {"a": 1, "b": [2]}\n', "enum Kind {ONE, TWO}\n\n\nfunc _ready() -> void:\n\tif a == 3:\n", """\t\tprint('x "y"', "it's", -a, a - 1, a - -1, a * -2, not a == 3, not (a == 3) or true and false)\n\n\t\tlist[0] = 0xff\n""", '"%d%%" % [a]', "a % 2, 0.5, 5.0, a if not a else -a, Kind.TWO)", "func more(first, ...rest) -> Array: return [first, rest]\n\n\n# What it is.\nfunc choose(x):\n\tmatch x:\n", "'''\n  stays   as,it is\n'''\n"):
            self.assertIn(part, after)
        self.assertEqual(said(), before)
        self.assertIn('x "y"', "".join(before))
        self.assertGreater(len(before), 5)
        self.assertEqual(run("format", path)["data"], {"changed": [], "already_fine": 1})
        (Path(path) / "half.gd").write_text("extends Node\nvar a = (3\n", encoding="utf-8")
        self.assertEqual(codes(run("format", path)), ["format_skipped"])
        self.assertEqual(run("format", path, "hlaf.gd")["problems"][0]["hint"], 'Did you mean "half.gd"?')

    def test_functions_that_nothing_calls(self) -> None:
        functions = ("Start", "FixedUpdate", "physics_process", "_phisics_process", "_on_ready", "OnTriggerEnter", "_unhandledInput", "tick", "update", "_on_draw", "_reset", "help")
        path = self.write({
            "main.gd": "extends Node2D\n" + "".join(f"\n\nfunc {name}() -> void:\n\tpass\n" for name in functions) + "\n\nfunc _draw() -> void:\n\tpass\n\n\nfunc _process(_delta: float) -> void:\n\tupdate()\n",
            "main.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://main.gd" id="1"]\n\n[node name="Main" type="Node2D"]\nscript = ExtResource("1")\n\n[connection signal="ready" from="." to="." method="_on_ready"]\n',
        })
        found = {p["message"].split("(")[0].split()[-1]: p["hint"] for p in run("check", path)["problems"] if p["code"] == "script_never_called"}
        self.assertEqual(found, {
            "Start": "The engine calls Node._ready() by itself.", "FixedUpdate": "The engine calls Node._physics_process() by itself.", "physics_process": "Did you mean _physics_process()?",
            "_phisics_process": "Did you mean _physics_process()?", "OnTriggerEnter": "Use Area3D.body_entered: a signal.", "_unhandledInput": "Did you mean _unhandled_input()?", "tick": "The engine calls Node._process() by itself.", "_on_draw": "Did you mean _draw()?",
        })

    def test_doubts_of_the_compiler(self) -> None:
        path = self.write({"main.gd": """extends Node2D


func _process(delta: float) -> void:
	var speed := 3
	position == Vector2.ZERO
	print(7 / 2)
	@warning_ignore("integer_division")
	print(9 / 2)
	return
	print("never")


func _input(_event: InputEvent) -> void:
	var body := get_child(0) as CharacterBody2D
	if body:
		body.velocity = Vector2.ZERO


signal hit(log: String)


func move(name: String, position: Vector2) -> void:
	var log := name + str(position)
	for i in 2:
		var twice := i * 2
		log += str(twice)
	var twice := 3
	print(log, twice)


func place() -> void:
	var rotation := 3.0
	print(rotation)
"""})
        answer = run("check", path)
        self.assertTrue(answer["ok"], answer)
        self.assertEqual({(p["code"], p["file"], p["line"]) for p in answer["problems"]}, {("script_warning", "res://main.gd", line) for line in (5, 6, 7, 11, 33)}, answer["problems"])
        self.assertEqual(run("run", path, "--seconds", "0.2")["problems"], [])

    def test_names_in_scripts_that_lead_nowhere(self) -> None:
        path = self.write({
            "main.gd": """extends Node2D

@onready var good := $Box/Label
@onready var wrong := $Box/Labl
@onready var up := $Box/Foe/Mark
@onready var unique := %Score
@onready var not_unique := %Label
@onready var perhaps := get_node_or_null("Nothing")
@onready var late := get_node("Late")
@onready var rest := 7 %late.get_index()


func _ready() -> void:
	var node := Node.new()
	node.name = "Late"
	add_child(node)
	InputMap.add_action("made")
	print("%s" %"text", $"Box/Gone".name, good.get_node("Elsewhere"))


func _process(_delta: float) -> void:
	var action := "any"
	if Input.is_action_pressed("jmp") or Input.is_action_pressed(action) or Input.is_action_pressed("made") or Input.is_action_pressed("a" + action):
		pass
	Input.get_axis("ui_left", "ui_rigth") # Input.get_axis("no", "no")


class Inside extends Node:
	func find() -> Node:
		return $OfSomethingElse
""",
            "base.gd": "extends Node2D\n\n@onready var mark := $Mark\n@onready var other := $Other\n", "foe.gd": 'extends "res://base.gd"\n', "unused.gd": "extends Node\n\n@onready var x := $Whatever\n",
            "foe.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://foe.gd" id="1"]\n\n[node name="Foe" type="Node2D"]\nscript = ExtResource("1")\n\n[node name="Mark" type="Marker2D" parent="."]\n',
            "main.tscn": """[gd_scene format=3]

[ext_resource type="Script" path="res://main.gd" id="1"]
[ext_resource type="PackedScene" path="res://foe.tscn" id="2"]

[node name="Main" type="Node2D"]
script = ExtResource("1")

[node name="Box" type="Node2D" parent="."]

[node name="Label" type="Label" parent="Box"]

[node name="Score" type="Label" parent="Box"]
unique_name_in_owner = true

[node name="Foe" parent="Box" instance=ExtResource("2")]
""",
        })
        run("input", path, "jump", "--keys", "Space")
        answer = run("check", path)
        self.assertTrue(answer["ok"], answer)
        self.assertEqual([(p["file"], p["line"], p["code"]) for p in answer["problems"]], [
            ("res://base.gd", 4, "script_node_missing"), ("res://main.gd", 4, "script_node_missing"), ("res://main.gd", 7, "script_node_missing"), ("res://main.gd", 18, "script_node_missing"),
            ("res://main.gd", 23, "script_action_missing"), ("res://main.gd", 25, "script_action_missing")])
        hints = {p["line"]: p["hint"] for p in answer["problems"] if p["file"] == "res://main.gd"}
        for line, hint in ((4, '"Box/Label"'), (7, "unique_name_in_owner"), (23, '"jump"'), (25, '"ui_right"')):
            self.assertIn(hint, hints[line])

    def test_endless_test_is_named(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n", "test_a.gd": "extends RefCounted\n\n\nfunc test_good(t) -> void:\n\tt.ok(true)\n\n\nfunc test_stuck(_t) -> void:\n\twhile true:\n\t\tpass\n"})
        run("check", path)  # Imports it, so that the short time below is only for the tests.
        answer = run("test", path, "--timeout", "8")
        self.assertIn("test_stuck", answer["problems"][0]["message"])
        self.assertEqual((answer["problems"][0]["file"], answer["data"]["passed"]), ("res://test_a.gd", 1))

    def test_a_game_that_keeps_printing_is_stopped(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n\n\nfunc _ready() -> void:\n\twhile true:\n\t\tprint(1)\n"})
        began = time.monotonic()
        self.assertEqual(codes(run("run", path, "--timeout", "5")), ["timeout"])
        self.assertLess(time.monotonic() - began, 40)

    @unittest.skipIf(os.name == "nt", "Windows has no signals")
    def test_no_game_is_left_behind(self) -> None:
        path = self.write({"main.gd": 'extends Node2D\n\n\nfunc _ready() -> void:\n\tFileAccess.open("res://pid", FileAccess.WRITE).store_string(str(OS.get_process_id()))\n\twhile true:\n\t\tpass\n'})
        tool = subprocess.Popen([sys.executable, str(REPO / "bouldercat"), "run", path], stdout=subprocess.DEVNULL)
        pid = Path(path) / "pid"
        until = time.monotonic() + 60
        while not (pid.is_file() and pid.read_text()) and time.monotonic() < until:
            time.sleep(0.1)
        tool.terminate()
        self.assertEqual(tool.wait(20), 143)
        with self.assertRaises(ProcessLookupError):
            os.kill(int(pid.read_text()), 0)

    DEBUGGED = {"main.gd": """extends Node2D

var health := 5
var target: Node2D = null
var note := "a: b\\nc:"


func _ready() -> void:
	for amount in 3:
		hurt(amount,
			"x")


func _process(_delta: float) -> void:
	if health < 0:
		print("never")
	if Input.is_key_pressed(KEY_A):
		aim()


func hurt(amount: int, why := "") -> int:
	var left := health - amount
	health = left
	return twice(left)


func twice(n: int) -> int:
	return n * 2


func aim() -> void:
	var far := 10.0
	look_at(target.position * far)
""", "tests/test_main.gd": """extends RefCounted


func test_hurt(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	main.hurt(1)
	t.eq(main.health, 1)
"""}

    def test_stopping_at_a_line(self) -> None:
        path = self.write(self.DEBUGGED)
        answer = run("debug", path, "--at", "main.gd:hurt", "--when", "amount == 2", "--watch", "health - amount,position.x,nonsense")
        self.assertEqual((answer["problems"], len(answer["data"]["stops"]), answer["data"]["reached"]), ([], 1, {"res://main.gd:22": 3}))
        stop = answer["data"]["stops"][0]
        inner, outer = stop["calls"]
        self.assertEqual((inner["function"], inner["line"], inner["variables"], inner["members"]), ("hurt", 22, {"amount": "2", "why": "x", "left": "null"}, {"health": "4", "target": "null", "note": "a: b\nc:"}))
        self.assertEqual((outer["function"], outer["line"], outer["variables"], outer["self"]), ("_ready", 10, {"amount": "2"}, inner["self"]))
        self.assertEqual((stop["watch"]["health - amount"], stop["watch"]["position.x"]), ("2", "0.0"))
        self.assertIn("can't be read", stop["watch"]["nonsense"])

    def test_what_the_next_lines_change(self) -> None:
        path = self.write(self.DEBUGGED)
        stop = run("debug", path, "--at", "main.gd:hurt", "--when", "amount == 1", "--trace", "4", "--into")["data"]["stops"][0]
        self.assertEqual(stop["then"], [
            {"line": 22, "text": "var left := health - amount", "changed": {"left": "4"}}, {"line": 23, "text": "health = left", "changed": {"health": "4"}},
            {"line": 24, "text": "return twice(left)", "calls": "twice", "changed": {"n": "4"}}, {"line": 28, "text": "return n * 2", "changed": {"amount": "2"}},
        ])
        self.assertEqual(stop["next_line"]["line"], 10)
        # Only this function, and it ends there: not in the next frame, and not in a script of ours.
        stop = run("debug", path, "--at", "main.gd:_process", "--trace", "9")["data"]["stops"][0]
        self.assertEqual(([t["line"] for t in stop["then"]], stop["then_ended"]), ([15, 17], "the function was done"))

    FOLLOWED = {"main.gd": """extends Node2D

var score := 0
var bag: Array[String] = []
var fade := 0.0
var odd := 1.0


func _ready() -> void:
	create_tween().tween_property(self, "fade", 1.0, 1.0).set_delay(0.2)


func _process(_delta: float) -> void:
	if Engine.get_process_frames() % 40 == 0:
		bag.append("coin")
		score = worth(bag)
		odd = sqrt(-1.0)


func worth(what: Array[String]) -> int:
	return what.size() * 5


func agent_state() -> Dictionary:
	var all := [{"health": 3}]
	return {"score": score, "health": $Player.health, "all": all}
""", "player.gd": """extends CharacterBody2D

var health := 10:
	set(value):
		health = maxi(value, 0)


func _physics_process(delta: float) -> void:
	velocity.y += 900.0 * delta
	if Input.is_key_pressed(KEY_SPACE):
		velocity.y = -400.0
	move_and_slide()


func hit(amount: int) -> void:
	health -= amount
""", "enemy.gd": """extends Node2D

var frames := 0


func _process(_delta: float) -> void:
	frames += 1
	if frames in [30, 50]:
		bite($"../../Player")
	if frames == 60:
		queue_free()


func bite(who: Node) -> void:
	who.hit(4)
""", "tests/test_main.gd": """extends RefCounted


func test_nothing(t) -> void:
	t.eq(1, 1)


func test_hit(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(3)
	main.get_node("Player").hit(2)
	await t.frames(3)
	t.eq(main.get_node("Player").health, 8)
""", "main.tscn": """[gd_scene format=3]

[ext_resource type="Script" path="res://main.gd" id="1"]
[ext_resource type="Script" path="res://player.gd" id="2"]
[ext_resource type="Script" path="res://enemy.gd" id="3"]

[sub_resource type="Animation" id="a"]
length = 1.0
tracks/0/type = "value"
tracks/0/imported = false
tracks/0/enabled = true
tracks/0/path = NodePath("Lamp:energy")
tracks/0/interp = 1
tracks/0/loop_wrap = true
tracks/0/keys = {
"times": PackedFloat32Array(0, 0.5),
"transitions": PackedFloat32Array(1, 1),
"update": 0,
"values": [1.0, 0.0]
}

[sub_resource type="AnimationLibrary" id="l"]
_data = {
&"blink": SubResource("a")
}

[sub_resource type="CircleShape2D" id="c"]

[node name="Main" type="Node2D" groups=["agent"]]
script = ExtResource("1")

[node name="Player" type="CharacterBody2D" parent="."]
script = ExtResource("2")

[node name="Shape" type="CollisionShape2D" parent="Player"]
shape = SubResource("c")

[node name="Enemies" type="Node" parent="."]

[node name="Enemy" type="Node2D" parent="Enemies"]
script = ExtResource("3")

[node name="Box" type="RigidBody2D" parent="."]
position = Vector2(100, 0)

[node name="Shape" type="CollisionShape2D" parent="Box"]
shape = SubResource("c")

[node name="Lamp" type="PointLight2D" parent="."]

[node name="Anim" type="AnimationPlayer" parent="."]
libraries/ = SubResource("l")
autoplay = &"blink"
"""}

    def test_which_line_changes_a_value(self) -> None:
        path = self.write(self.FOLLOWED)

        def changes(name: str, *more: str) -> list[tuple]:
            answer = run("debug", path, "--seconds", "1.2", "--changes", name, *more)
            self.assertEqual(answer["problems"], [], name)
            return [(c["frame"], c["from"], c["to"], [(b.get("file", "")[6:], b.get("line"), b["to"]) for b in c["by"]]) for c in answer["data"]["changes"]]

        answer = run("debug", path, "--changes", "Player:health", "--hits", "2")
        first, second = answer["data"]["changes"]
        self.assertEqual((answer["problems"], answer["data"]["name"], first["frame"], first["from"], first["to"], second["to"]), ([], "Main/Player:health", 29, 10, 6, 2))
        self.assertEqual((first["by"][0]["line"], first["by"][0]["variables"], first["by"][0]["called_from"]), (5, {"value": "6"}, ["hit (res://player.gd:16)", "bite (res://enemy.gd:15)", "_process (res://enemy.gd:9)"]))
        self.assertLess(answer["data"]["looked_at"]["lines"], 60)  # Not the whole game.
        self.assertEqual(changes("Player:health < 3"), [(49, 6, 2, [("player.gd", 5, 2)])])
        self.assertEqual(changes("health"), [(29, 10, 6, [("player.gd", 5, 6)])])  # What agent_state() tells, looked up behind it.
        self.assertEqual(changes("Main:score"), [(39, 0, 5, [("main.gd", 16, 5)])])  # Not the return above it, which ran last.
        self.assertEqual(changes("Main:bag"), [(39, [], ["coin"], [("main.gd", 15, ["coin"])])])
        self.assertEqual(changes("Main:odd = nan"), [(39, 1.0, "nan", [("main.gd", 17, "nan")])])
        self.assertEqual(changes("Enemies/Enemy"), [(59, True, "gone", [("enemy.gd", 11, "gone")])])
        self.assertEqual(changes("Player:position.y")[0][3], [("player.gd", 12, 0.25)])
        jump = '[{"frames": 9}, {"frames": 5, "keys": ["Space"]}]'
        self.assertEqual(changes("Player:velocity.y < 0", "--steps", jump), [(11, 165.0, -400.0, [("player.gd", 9, 180.0), ("player.gd", 11, -400.0)])])
        self.assertEqual([(c[1], c[2], c[3][0][1]) for c in changes("Player:health", "--test", "test_hit")], [(10, 8, 5)])
        for name, words in (("Lamp:energy", "the animation 'blink' of Main/Anim"), ("Main:fade", "a tween"), ("Box:position.y", "because it is a RigidBody2D")):
            by = run("debug", path, "--seconds", "1", "--changes", name)["data"]["changes"][0]["by"]
            self.assertEqual((len(by), "file" in by[0]), (1, False), name)
            self.assertIn(words, " ".join(by[0]["engine"]), name)
        for name, code, words in (("Player:rotation", "never_changed", "stayed 0"), ("Player:health > 90", "never_changed", "from 2 to 10"), ("Player:helth", "watch_unknown", "Player:health?"), ("Plyer:health", "watch_unknown", "Main/Player:health?"), ("all", "usage", "agent_state()")):
            answer = run("debug", path, "--seconds", "1", "--changes", name)
            self.assertEqual(codes(answer), [code], name)
            self.assertIn(words, answer["problems"][0]["message"] + answer["problems"][0].get("hint", ""), name)
        self.assertEqual(codes(run("debug", path, "--changes", "Player:health", "--at", "main.gd:_process")), ["usage"])

    def test_a_value_through_time(self) -> None:
        path = self.write(self.FOLLOWED)
        answer = run("debug", path, "--watch", "Player:health,score,Enemy,Main:bag.0", "--seconds", "1.2", "--every", "10")
        self.assertEqual((answer["problems"], answer["data"]["table"]), ([], [
            "frame | Main/Player:health | score | Main/Enemies/Enemy | Main:bag.0", "0 | 10 | 0 | true | -", "30 | 6 | 0 | true | -", "40 | 6 | 5 | true | coin", "50 | 2 | 5 | true | coin", "60 | 2 | 5 | - | coin",
        ]))
        self.assertEqual(answer["data"]["ranges"]["Main/Player:health"], "2 (frame 50) to 10 (frame 0)")
        self.assertEqual(len(run("debug", path, "--watch", "Player:health", "--seconds", "0.2", "--all")["data"]["table"]), 14)
        answer = run("debug", path, "--watch", "Player:velocity.y", "--seconds", "5")
        self.assertEqual(len(answer["data"]["table"]), 201)
        self.assertIn("--every 2 ", answer["next"][0])
        self.assertEqual(run("debug", path, "--watch", "Player:health", "--test", "test_hit")["data"]["table"][1:4], ["test_hit:", "0 | 10", "4 | 8"])
        found = Server(Path(path), None).answer({"id": 1, "method": "tools/call", "params": {"name": "debug", "arguments": {"changes": "Player:health"}}})["result"]["structuredContent"]
        self.assertEqual(found["data"]["changes"][0]["by"][0]["line"], 5)

    # Name, type, parent, and then its properties as they are in a scene.
    WHY_2D = """
Main Node2D - script=ExtResource("1")
Fine ColorRect . offset_left=10.0; offset_top=10.0; offset_right=110.0; offset_bottom=60.0; color=Color(1, 0, 0, 1)
NoTexture Sprite2D . position=Vector2(300, 100)
Far ColorRect . offset_left=5000.0; offset_right=5100.0; offset_bottom=60.0
World Node2D . visible=false
Hero CharacterBody2D World
Skin ColorRect World/Hero offset_right=30.0; offset_bottom=30.0
Bare CharacterBody2D .
Shape CollisionShape2D Bare shape=SubResource("c")
Ghost ColorRect . modulate=Color(1, 1, 1, 0); offset_right=30.0; offset_bottom=30.0
Under ColorRect . offset_left=200.0; offset_top=100.0; offset_right=260.0; offset_bottom=160.0
Cover ColorRect . offset_left=180.0; offset_top=80.0; offset_right=300.0; offset_bottom=200.0; color=Color(0, 0, 1, 1)
Pale ColorRect . offset_left=400.0; offset_top=20.0; offset_right=460.0; offset_bottom=80.0; color=Color(0.3, 0.3, 0.3, 1)
Gone ColorRect . offset_right=30.0; offset_bottom=30.0
Player CharacterBody2D . position=Vector2(20, 300); script=ExtResource("2")
Shape CollisionShape2D Player shape=SubResource("c")
Coin Area2D . position=Vector2(100, 300); collision_mask=4
Shape CollisionShape2D Coin shape=SubResource("r")
Good Area2D . position=Vector2(100, 300)
Shape CollisionShape2D Good shape=SubResource("r")
Waits Area2D . position=Vector2(100, 300)
Shape CollisionShape2D Waits shape=SubResource("r")
Slow Area2D . position=Vector2(1100, 300)
Shape CollisionShape2D Slow shape=SubResource("r")
Bullet CharacterBody2D . position=Vector2(20, 200); script=ExtResource("3")
Shape CollisionShape2D Bullet shape=SubResource("c")
Wall Area2D . position=Vector2(200, 200)
Shape CollisionShape2D Wall shape=SubResource("thin")
Off Area2D .
Shape CollisionShape2D Off shape=SubResource("c"); disabled=true
Ball RigidBody2D . position=Vector2(600, 0)
Shape CollisionShape2D Ball shape=SubResource("c")
UI CanvasLayer .
Lonely Button UI offset_left=20.0; offset_top=200.0; offset_right=120.0; offset_bottom=240.0
Start Button UI offset_left=20.0; offset_top=300.0; offset_right=120.0; offset_bottom=340.0
Fade ColorRect UI offset_right=640.0; offset_bottom=360.0; color=Color(0, 0, 0, 0.1)
Works Button UI offset_left=20.0; offset_top=250.0; offset_right=120.0; offset_bottom=290.0
Resting Node . process_mode=4
Child Node Resting script=ExtResource("4")
Silent AudioStreamPlayer .
Quiet AudioStreamPlayer . stream=SubResource("w"); volume_db=-80.0; autoplay=true
Never AudioStreamPlayer . stream=SubResource("w")
There AudioStreamPlayer2D . stream=SubResource("w"); autoplay=true; position=Vector2(9000, 0)
Plays AudioStreamPlayer . stream=SubResource("w"); autoplay=true
"""
    WHY_3D = """
Main Node3D -
Camera Camera3D . transform=AT(0, 0, 5); current=true; far=100.0
Sun DirectionalLight3D .
Box MeshInstance3D . mesh=SubResource("b")
Behind MeshInstance3D . mesh=SubResource("b"); transform=AT(0, 0, -5)
Back MeshInstance3D . mesh=SubResource("b"); transform=AT(0, 0, 20)
Left MeshInstance3D . mesh=SubResource("b"); transform=AT(-60, 0, 0)
TooFar MeshInstance3D . mesh=SubResource("b"); transform=AT(0, 0, -500)
Empty MeshInstance3D .
Shadow MeshInstance3D . mesh=SubResource("b"); cast_shadow=3
Clear MeshInstance3D . mesh=SubResource("b"); transform=AT(-2, 1, 0); material_override=SubResource("m")
Walker CharacterBody3D . transform=AT(0, -1, 0)
Shape CollisionShape3D Walker shape=SubResource("s")
Door Area3D . transform=AT(0, -1, 0.5); monitoring=false
Shape CollisionShape3D Door shape=SubResource("s")
Deep StaticBody3D . transform=AT(0, -1, 0.5)
Holder Node3D Deep
Shape CollisionShape3D Deep/Holder shape=SubResource("s")
Stone StaticBody3D . transform=AT(0, -1, 0.5)
Shape CollisionShape3D Stone shape=SubResource("s")
Rock StaticBody3D . transform=AT(0, -1, 0.5)
Shape CollisionShape3D Rock shape=SubResource("s")
Flat Area2D .
"""

    @staticmethod
    def scene(nodes: str, parts: str, connections: str = "") -> str:
        text = "[gd_scene format=3]\n\n" + "".join(f'[ext_resource type="Script" path="res://{name}.gd" id="{i}"]\n' for i, name in enumerate(("main", "player", "bullet", "child"), 1)) + parts
        for line in nodes.strip().splitlines():
            name, kind, parent, *rest = line.split(" ", 3)
            above = "" if parent == "-" else f' parent="{parent}"'
            text += f'\n[node name="{name}" type="{kind}"{above}]\n' + "".join(part.strip().replace("=", " = ", 1) + "\n" for part in "".join(rest).split(";") if part)
        return re.sub(r"\bAT\(", "Transform3D(1, 0, 0, 0, 1, 0, 0, 0, 1, ", text) + connections

    def why_2d(self) -> str:
        moves = "extends CharacterBody2D\n\n\nfunc _physics_process(_delta: float) -> void:\n\tvelocity = Vector2(%d, 0)\n\tmove_and_slide()\n"
        parts = '\n[sub_resource type="CircleShape2D" id="c"]\n\n[sub_resource type="RectangleShape2D" id="r"]\nsize = Vector2(40, 40)\n\n[sub_resource type="RectangleShape2D" id="thin"]\nsize = Vector2(4, 40)\n\n[sub_resource type="AudioStreamWAV" id="w"]\ndata = PackedByteArray(%s)\n' % ", ".join(["10"] * 4000)
        connections = "".join(f'\n[connection signal="{signal}" from="{node}" to="." method="_on_{method}"]' for signal, node, method in (("area_entered", "Waits", "other"), ("body_entered", "Good", "other"), ("body_entered", "Ball", "other"), ("pressed", "UI/Start", "start"), ("pressed", "UI/Works", "start"))) + "\n"
        return self.write({
            "main.gd": "extends Node2D\n\n\nfunc _ready() -> void:\n\tawait get_tree().create_timer(0.2).timeout\n\t$Gone.visible = false\n\n\nfunc _on_other(_other: Node) -> void:\n\tpass\n\n\nfunc _on_start() -> void:\n\tpass\n",
            "player.gd": moves % 200, "bullet.gd": moves % 9000, "child.gd": "extends Node\n\n\nfunc _process(_delta: float) -> void:\n\tpass\n",
            "main.tscn": self.scene(self.WHY_2D, parts, connections),
        })

    def because(self, path: str, asked: str, words: str, *more: str) -> dict:
        """The one reason that why gives. Without words there is none."""
        answer = run("why", path, *asked.split(), *more)
        errors = [p["message"] for p in answer["problems"]]
        self.assertEqual(len(errors), 1 if words else 0, (asked, errors))
        if words:
            self.assertIn(words, errors[0], asked)
        return answer

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_why_it_cannot_be_seen(self) -> None:
        path = self.why_2d()
        for asked, words in (("NoTexture", "has no texture"), ("Far seen", "outside of the screen"), ("World/Hero", "Main/World is hidden"), ("Bare", "That draws nothing"), ("Ghost visible", "alpha of its modulate is 0"), ("Under", "is behind Main/Cover"), ("Pale", "almost the same color")):
            self.because(path, asked, words)
        self.assertGreater(self.because(path, "Fine", "")["data"]["part_of_screen"], 0.02)
        self.assertIn('--changes "Main/Gone:visible"', self.because(path, "Gone", "is hidden")["next"][0])  # A script did it.
        # What next says can be done as it is, and helps.
        repair = self.because(path, "World/Hero", "Main/World is hidden")
        self.assertEqual((repair["problems"][0]["file"], Path(path, "main.tscn").read_text(encoding="utf-8").splitlines()[repair["problems"][0]["line"] - 1]), ("res://main.tscn", '[node name="World" type="Node2D" parent="."]'))
        self.assertTrue(run(*shlex.split(repair["next"][0].partition("./bouldercat ")[2]))["ok"])
        self.because(path, "World/Hero", "")

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_why_it_cannot_be_seen_in_a_picture_in_the_picture(self) -> None:
        nodes = """
Main Node2D - script=ExtResource("1")
Box SubViewportContainer . offset_right=100.0; offset_bottom=100.0
In SubViewport Box size=Vector2i(100, 100)
Red ColorRect Box/In offset_right=50.0; offset_bottom=50.0; color=Color(1, 0, 0, 1)
Away ColorRect Box/In offset_left=300.0; offset_right=350.0; offset_bottom=50.0
Lone SubViewport . size=Vector2i(100, 100)
Blue ColorRect Lone offset_right=50.0; offset_bottom=50.0
Filmed SubViewport . size=Vector2i(100, 100)
Green ColorRect Filmed offset_right=100.0; offset_bottom=100.0; color=Color(0, 1, 0, 1)
Shows Sprite2D . position=Vector2(300, 100)
Named SubViewport . size=Vector2i(100, 100)
Gray ColorRect Named offset_right=100.0; offset_bottom=100.0; color=Color(1, 1, 0, 1)
Hidden Sprite2D . visible=false; texture=SubResource("t")
"""
        parts = '\n[sub_resource type="ViewportTexture" id="t"]\nviewport_path = NodePath("Named")\n'
        scripts = {f"{name}.gd": "extends Node\n" for name in ("player", "bullet", "child")}
        path = self.write({**scripts, "main.gd": "extends Node2D\n\n\nfunc _ready() -> void:\n\t$Shows.texture = $Filmed.get_texture()\n", "main.tscn": self.scene(nodes, parts)})
        for asked, words in (("Red", ""), ("Green", ""), ("Away", "outside of the screen"), ("Blue", "nothing shows the picture of that SubViewport"), ("Gray", "Main/Hidden is hidden")):
            answer = self.because(path, asked, words)
            self.assertEqual(answer["data"].get("shown_by"), {"Red": "Main/Box", "Green": "Main/Shows", "Gray": "Main/Hidden"}.get(asked), asked)

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_why_it_cannot_be_seen_or_touched_in_3d(self) -> None:
        parts = '\n[sub_resource type="BoxMesh" id="b"]\n\n[sub_resource type="BoxShape3D" id="s"]\n\n[sub_resource type="StandardMaterial3D" id="m"]\ntransparency = 1\nalbedo_color = Color(1, 1, 1, 0)\n'
        empty = {f"{name}.gd": "extends Node\n" for name in ("main", "player", "bullet", "child")}
        path = self.write({**empty, "main.tscn": self.scene(self.WHY_3D, parts)})
        for asked, words in (("Box", ""), ("Behind", "is behind Main/Box"), ("Back", "behind the camera"), ("Left", "too far to the left"), ("TooFar", "505 m away"), ("Empty", "has no mesh"), ("Shadow", "only the shadow"), ("Clear", "alpha of its albedo_color")):
            self.because(path, asked, words)
        for asked, words in (("Walker touches Stone", ""), ("Walker touches Door", "monitoring is false"), ("Walker touches Deep", "not directly below"), ("Rock touches Stone", "Neither of them notices"), ("Walker touches Flat", "never touch"), ("Box touches Stone", "no shape for the physics")):
            self.because(path, asked, words)

    def test_why_two_things_never_touch(self) -> None:
        path = self.why_2d()
        answer = self.because(path, "Coin touches Player", "looks at layer 3 (collision_mask), and Main/Player is on layer 1")
        self.assertEqual((answer["data"]["touches"], answer["data"]["shapes_met_in_frame"]), (False, 14))
        self.assertTrue(run(*shlex.split(answer["next"][0].partition("./bouldercat ")[2]))["ok"])
        self.because(path, "Coin touches Player", "nobody listens to its signal body_entered")
        self.assertGreater(self.because(path, "Good touches Player", "")["data"]["noticed_in_frame"], 10)
        for asked, words in (("Waits touches Player", "waits for area_entered, but Main/Player is a body"), ("Slow touches Player", "never came together. They were 850.0 pixels apart at the nearest"), ("Bullet touches Wall", "in one step, in frame 1"), ("Player touches Off", "Main/Off/Shape is disabled")):
            self.because(path, asked, words)
        self.assertEqual(run("why", path, "Ball", "touches", "Player")["problems"][0]["message"], "Main/Ball never gives its signal body_entered, because contact_monitor is false.")
        answer = Server(Path(path), None).answer({"id": 1, "method": "tools/call", "params": {"name": "why", "arguments": {"node": "Slow", "question": "touches", "other": "Player", "steps": [{"frames": 340}]}}})
        self.assertTrue(answer["result"]["structuredContent"]["data"]["touches"])

    def test_why_it_does_nothing(self) -> None:
        path = self.why_2d()
        for asked, words in (
            ("UI/Works clicked", ""), ("Lonely clicked", "Nobody listens to Main/UI/Lonely: its signal pressed"), ("Start clicked", "Main/UI/Fade lies on top of Main/UI/Start"), ("Child", "Main/Resting is switched off"), ("Bare runs", "has no script"), ("Player runs", ""),
            ("Silent", "has no stream"), ("Quiet", "-80 dB"), ("Never", "never played"), ("There heard", "is only heard up to 2000"), ("Plays", ""), ("Fine heard", "no AudioStreamPlayer is below it"), ("Fnie", "never had a node 'Fnie'"),
        ):
            self.because(path, asked, words)
        for words in (["Coin", "touches"], ["Coin", "smells"], ["Coin", "seen", "Player"], []):
            self.assertEqual(codes(run("why", path, *words)), ["usage"], words)

    def test_debug_while_playing_and_testing(self) -> None:
        path = self.write(self.DEBUGGED)
        answer = run("debug", path, "--steps", '[{"frames": 3}, {"frames": 5, "keys": ["A"], "image": true}]')
        self.assertEqual([(p["code"], p["line"]) for p in answer["problems"]], [("script_error", 33)])
        stop = answer["data"]["stops"][0]
        self.assertEqual((stop["why"], stop["calls"][0]["variables"], stop["calls"][1]["function"]), ("error", {"far": "10.0"}, "_process"))
        self.assertIn("'Nil'", stop["message"])
        answer = run("debug", path, "--test", "test_hurt", "--at", "tests/test_main.gd:7")
        self.assertEqual([c["function"] for c in answer["data"]["stops"][0]["calls"]], ["test_hurt"])
        (Path(path) / "tests" / "test_main.gd").write_text(self.DEBUGGED["tests/test_main.gd"].replace("health, 1", "health, 2"), encoding="utf-8")
        following = shlex.split(run("test", path)["next"][-1])  # A test that fails says how to look into it.
        self.assertEqual(run(*following[1:])["data"]["stops"][0]["calls"][0]["line"], 7)
        self.assertEqual(run("debug", path)["data"]["stops"], [])

    def test_a_line_that_is_not_reached_is_explained(self) -> None:
        path = self.write(self.DEBUGGED)
        for arguments, code, words in ((["--at", "main.gd:16"], "line_not_reached", "went another way"), (["--at", "main.gd:aim"], "line_not_reached", "aim() was never called"), (["--at", "main.gd:hurt", "--when", "health < -9"], "condition_never_held", "3 times"), (["--at", "main.gd:hurt", "--when", "healt < 9"], "condition_never_held", "healt")):
            answer = run("debug", path, "--seconds", "0.2", *arguments)
            self.assertEqual(codes(answer), [code], arguments)
            self.assertIn(words, answer["problems"][0]["message"], arguments)
        for arguments, code in ((["--at", "main.gd:3"], "place_unknown"), (["--at", "man.gd:3"], "place_unknown"), (["--trace", "3"], "usage"), (["--at", "main.gd:aim", "--watch", "aim()"], "usage"), (["--at", "main.gd:aim", "--watch", "health" + " + 1" * 300], "usage"), (["--steps", '[{"frame": 1}]'], "usage")):
            self.assertEqual(codes(run("debug", path, *arguments)), [code], arguments)

    def test_debug_stops_an_endless_loop_and_works_with_mcp(self) -> None:
        path = self.write({"folder with space/loop.gd": "extends Node2D\n\nvar n := 0\n\n\nfunc _ready() -> void:\n\twhile true:\n\t\tn += 1\n", "main.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://folder with space/loop.gd" id="1"]\n\n[node name="Main" type="Node2D"]\nscript = ExtResource("1")\n'})
        answer = Server(Path(path), None).answer({"id": 1, "method": "tools/call", "params": {"name": "debug", "arguments": {"at": "folder with space/loop.gd:8", "when": "n == 40", "trace": 2, "timeout": 60}}})
        found = answer["result"]["structuredContent"]
        self.assertEqual((found["problems"], [t.get("changed") for t in found["data"]["stops"][0]["then"]]), ([], [{"n": "41"}, {"n": "42"}]))
        self.assertEqual(codes(run("debug", path, "--timeout", "4")), ["timeout"])

    def test_a_game_that_quits_by_itself(self) -> None:
        path = self.write({
            "main.gd": "extends Node2D\n\n\nfunc _process(_delta: float) -> void:\n\tif Input.is_key_pressed(KEY_Q) or OS.has_environment(\"QUIT\"):\n\t\tget_tree().quit()\n",
            "test_a.gd": "extends RefCounted\n\n\nfunc test_quits(t) -> void:\n\t(Engine.get_main_loop() as SceneTree).quit()\n\tawait t.frames(9)\n\tt.ok(true)\n",
        })
        with unittest.mock.patch.dict("os.environ", {"QUIT": "1"}):
            answer = run("run", path)
        self.assertEqual((answer["ok"], codes(answer), answer["data"]["quit"]), (True, ["game_quit"], True))
        answer = run("test", path)
        self.assertEqual((answer["ok"], codes(answer)), (False, ["game_quit"]))
        self.assertIn("test_quits", answer["problems"][0]["message"])
        answer = run("play", path, "--steps", '[{"frames": 5, "keys": ["Q"]}, {}]')
        self.assertEqual([o["event"] for o in answer["data"]["observations"]], ["observation", "ended"])

    def test_quit_ends_a_conversation(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n"})
        tool = subprocess.Popen([sys.executable, str(REPO / "bouldercat"), "play", path, "--stdio"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
        stuck = threading.Timer(60, tool.kill)
        stuck.start()
        try:
            self.assertEqual(json.loads(tool.stdout.readline())["event"], "observation")
            tool.stdin.write('{"cmd": "quit"}\n')
            tool.stdin.flush()  # And it stays open.
            self.assertEqual(json.loads(tool.stdout.readline())["event"], "ended")
            self.assertEqual(tool.wait(20), 0)
        finally:
            stuck.cancel()
            tool.kill()
            tool.communicate()

    def test_tests_do_not_influence_each_other(self) -> None:
        path = self.write({
            "main.gd": 'extends Node2D\n\nvar jumps := 0\n\n\nfunc _unhandled_input(event: InputEvent) -> void:\n\tif event.is_action_pressed("ui_accept"):\n\t\tjumps += 1\n',
            "test_a.gd": """extends RefCounted


func test_a_event(t) -> void:
	var main: Node = await t.scene("res://main.tscn")
	await t.frames(3, ["ui_accept"])
	t.eq(main.jumps, 1)
	t.eq(main.name, "Main")


func test_b_leaves_things_behind(t) -> void:
	Engine.time_scale = 0.1
	(Engine.get_main_loop() as SceneTree).paused = true
	t.ok(true)


func test_c_starts_clean(t) -> void:
	t.eq(Engine.time_scale, 1.0)
	t.ok(not (Engine.get_main_loop() as SceneTree).paused)


func test_d_script_error(t) -> void:
	t.ok(true)
	var nothing: Node = null
	nothing.queue_free()
	t.ok(false)


func test_e_missing(t) -> void:
	await t.scene("res://nothing.tscn")
	await t.frames(1, ["nothing"])
"""})
        answer = run("test", path)
        self.assertEqual([t["ok"] for t in answer["data"]["tests"]], [True, True, True, False, False], answer)
        self.assertEqual((answer["data"]["passed"], answer["data"]["failed"]), (3, 2))
        self.assertEqual(codes(answer), ["script_error", "test_failed", "test_failed"])

    def test_new_files_are_imported(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n"})
        self.assertEqual(run("run", path)["problems"], [])
        self.write({"main.gd": 'extends Node2D\n\n\nfunc _ready() -> void:\n\tprint(Fresh.new(), load("res://icon.svg").get_size())\n', "fresh.gd": "class_name Fresh\nextends RefCounted\n", "icon.svg": '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><rect width="8" height="8"/></svg>\n'})
        self.assertEqual(run("run", path)["problems"], [])

    def test_hidden_layers_are_not_listed_and_a_button_can_be_held(self) -> None:
        path = self.write({"main.gd": """extends Node2D

var held := 0
var dragged := 0.0


func _ready() -> void:
	add_to_group("agent")
	for shown: bool in [true, false]:
		var layer := CanvasLayer.new()
		layer.visible = shown
		add_child(layer)
		var label := Label.new()
		label.text = "shown" if shown else "hidden"
		layer.add_child(label)


func _process(_delta: float) -> void:
	held += int(Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT))


func _input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_LEFT:
		dragged += event.relative.x


func agent_state() -> Dictionary:
	return {"held": held, "dragged": dragged}
"""})
        answer = run("play", path, "--steps", '[{"frames": 3, "mouse": {"x": 50, "y": 60, "hold": "left"}}, {"frames": 2, "mouse": {"x": 90, "hold": "left"}}, {"frames": 4}]')
        seen = answer["data"]["observations"]
        self.assertEqual([t["text"] for t in seen[0]["texts"]], ["shown"])
        self.assertEqual([o["state"] for o in seen], [{"held": 0, "dragged": 0}, {"held": 3, "dragged": 0}, {"held": 5, "dragged": 40}, {"held": 5, "dragged": 40}])

    def test_play(self) -> None:
        path = self.new("2d")
        answer = run("play", path, "--steps", json.dumps([{"frames": 30, "actions": ["move_right"]}, {"actions": ["nonsense"]}, {"frames": 30}, {"cmd": "reset", "seed": 2}]))
        first, moved, _, still, again = answer["data"]["observations"]
        self.assertIn("move_right", first["actions"])
        self.assertAlmostEqual(moved["state"]["player"][0] - first["state"]["player"][0], 110, delta=5)
        self.assertEqual(moved["state"]["player"], still["state"]["player"])
        self.assertEqual(again["state"]["player"], first["state"]["player"])
        self.assertEqual([p["code"] for p in answer["problems"]], ["unknown_action"])

    def test_same_seed_same_game(self) -> None:
        path = self.new("2d")
        steps = json.dumps([{"frames": 50, "actions": {"move_left": 0.5}}])
        self.assertEqual(run("play", path, "--steps", steps, "--seed", "9")["data"], run("play", path, "--steps", steps, "--seed", "9")["data"])

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_a_played_game_becomes_a_test(self) -> None:
        path = self.new("2d")
        script = Path(path, "player.gd")
        original = script.read_text(encoding="utf-8")
        steps = [
            {"frames": 20, "actions": ["move_left"]},
            {"cmd": "reset", "seed": 3},
            {"actions": ["move_right"], "until": {"player:x": {">": 400}}, "image": False},
            {"expect": {"Main/Player:position:x": {">": 400, "<": 410}, "score": 0, "done": False, "Main/Hud/Score:text": {"has": "Coins"}, "Main/Nothing": False}},
            {"cmd": "save", "name": "walks_right"},
        ]
        answer = run("play", path, "--steps", json.dumps(steps))
        self.assertEqual(answer["problems"], [])
        self.assertEqual(answer["data"]["observations"][-1], {"event": "saved", "file": "res://tests/walks_right.play.json", "steps": 3})
        saved = json.loads(Path(path, "tests", "walks_right.play.json").read_text(encoding="utf-8"))
        self.assertEqual(saved["steps"][0], {"cmd": "reset", "seed": 3})  # What came before the reset is left out.
        self.assertEqual(saved["steps"][1]["frames"], 52)  # It took 22.
        answer = run("test", path, "--filter", "walks_right")
        self.assertEqual((answer["problems"], answer["data"]["passed"]), ([], 1))

        # Slower than it was, but not by much: still good. Far slower: not.
        for speed, code in (("180.0", []), ("60.0", ["test_failed"])):
            script.write_text(re.sub(r"SPEED := .*", f"SPEED := {speed}", original), encoding="utf-8")
            answer = run("test", path, "--filter", "walks_right")
            self.assertEqual(codes(answer), code, speed)
        self.assertEqual((answer["problems"][0]["step"], answer["problems"][0]["file"]), (2, "res://tests/walks_right.play.json"))
        self.assertIn("player:x is", answer["problems"][0]["message"])

    def test_what_is_never_freed(self) -> None:
        path = self.folder / "growing"
        shutil.copytree(REPO / "tests" / "projects" / "growing", path)

        def found(what: str, seconds: int = 60) -> list[tuple[str, str]]:
            with unittest.mock.patch.dict(os.environ, {"BC_WHAT": what}):
                answer = run("run", str(path), "--seconds", str(seconds))
            self.assertTrue(answer["ok"], answer)
            return [(p["message"].partition(":")[0], p.get("file", "")) for p in answer["problems"] if p["code"] == "never_freed"]

        self.assertEqual(found("bullets"), [("There are more and more of res", "res://bullet.tscn")])
        self.assertEqual(found("lines"), [("There are more and more of Node2D", "res://main.gd")])
        self.assertEqual(found("outside"), [("More and more nodes are kept outside the tree", "")])
        self.assertEqual(found("pairs"), [("There are more and more objects that aren't nodes", "")])
        for what in ("level", "waves"):
            self.assertEqual(found(what), [])
        self.assertEqual(found("bullets", 5), [])  # Too short to say anything.

    def test_renaming(self) -> None:
        path = self.folder / "renaming"
        shutil.copytree(REPO / "tests" / "projects" / "renaming", path)
        files = [f for f in sorted(path.rglob("*")) if f.suffix in (".gd", ".tscn")]
        before = {f: f.read_bytes() for f in files}
        problems = run("check", str(path))["problems"]
        self.assertEqual([p for p in problems if p["severity"] == "error"], [])

        def places(name: str) -> dict[str, list[int]]:
            found = {f.name: [n for n, line in enumerate(f.read_text(encoding="utf-8").split("\n"), 1) if re.search(rf"\b{name}\b", line)] for f in files}
            return {name: lines for name, lines in found.items() if lines}

        answer = run("rename", str(path), "boss.gd", "hurt", "take_damage", "--dry-run")
        self.assertEqual({f: f.read_bytes() for f in files}, before)
        self.assertEqual((answer["data"]["script"], answer["data"]["kind"]), ("res://foe.gd", "function"))  # Boss has it from Foe.
        changed = {c["file"].rpartition("/")[2]: c["lines"] for c in answer["data"]["changed"]}
        answer = run("rename", str(path), "foe.gd", "hurt", "take_damage")
        self.assertEqual(places("take_damage"), changed)
        self.assertEqual(changed, {"boss.gd": [3, 4], "foe.gd": [3, 14, 21, 22, 24], "game.gd": [9, 15, 16, 18, 20, 25, 29], "main.tscn": [20, 57], "x.gd": [4]})
        # Those of the coin, keys of dictionaries, and what nobody can know.
        self.assertEqual(places("hurt"), {"boss.gd": [6], "coin.gd": [4], "foe.gd": [18, 34, 36], "game.gd": [9, 10, 11, 12, 14, 22, 23, 27], "main.tscn": [38, 58]})
        self.assertIn("foe.take_damage(1); coin.hurt()", (path / "game.gd").read_text(encoding="utf-8"))
        self.assertEqual(sorted((p["code"], p["file"], p["line"]) for p in answer["problems"]), [("rename_unsure", "res://game.gd", n) for n in (11, 12, 22, 23, 27)])
        self.assertEqual([p for p in run("check", str(path))["problems"] if p not in problems], [])
        for old, new, count in (("take_damage", "hurt", 17), ("life", "health", 12), ("gone", "died", 3), ("LIMIT", "MOST", 5), ("Kind", "Size", 4), ("target", "aim", 3)):
            for one, other in ((old, new), (new, old)) if old != "take_damage" else ((old, new),):
                answer = run("rename", str(path), "foe.gd", one, other)
                self.assertTrue(answer["ok"], answer)
                self.assertEqual(sum(len(c["lines"]) for c in answer["data"]["changed"]), count, (one, other))
            self.assertEqual({f: f.read_bytes() for f in files}, before, old)
        for old, new, code in (("hrt", "x", "name_not_found"), ("_ready", "start", "name_of_the_engine"), ("hurt", "life", "name_taken"), ("hurt", "queue_free", "name_taken"), ("hurt", "Coin", "name_taken"), ("hurt", "2x", "usage")):
            self.assertEqual(codes(run("rename", str(path), "foe.gd", old, new)), [code])
        (path / "game.gd").write_text((path / "game.gd").read_text(encoding="utf-8") + "\tvar\n", encoding="utf-8")
        self.assertEqual(codes(run("rename", str(path), "foe.gd", "hurt", "take_damage")), ["rename_failed"])
        self.assertEqual({f: f.read_bytes() for f in files if f.name != "game.gd"}, {f: text for f, text in before.items() if f.name != "game.gd"})
        self.assertEqual([p.name for p in (path / ".bouldercat").glob("rename_*")], [])

    def test_what_can_never_touch(self) -> None:
        body = 'extends CharacterBody2D\n\nfunc _ready() -> void:\n\t'
        files = {
            "listens.gd": "extends Area2D\n\nfunc _ready() -> void:\n\tbody_entered.connect(hit)\n\nfunc hit(_what: Node) -> void:\n\tpass\n",
            "gate.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://listens.gd" id="1"]\n\n[node name="Gate" type="Area2D"]\ncollision_mask = 16\nscript = ExtResource("1")\n',
            "main.tscn": """[gd_scene format=3]

[ext_resource type="PackedScene" path="res://gate.tscn" id="1"]
[ext_resource type="Script" path="res://listens.gd" id="2"]

[node name="Main" type="Node2D"]

[node name="Player" type="CharacterBody2D" parent="."]
collision_layer = 2
collision_mask = 8

[node name="Gate" parent="." instance=ExtResource("1")]
collision_mask = 2

[node name="Goal" type="Area2D" parent="."]
script = ExtResource("2")

[node name="Coin" type="Area2D" parent="."]
collision_layer = 4
collision_mask = 0

[node name="Eye" type="RayCast2D" parent="."]
collision_mask = 8

[node name="Hand" type="RayCast2D" parent="."]
collision_mask = 12

[node name="Ball" type="RigidBody2D" parent="."]
collision_layer = 2

[connection signal="body_entered" from="Ball" to="Goal" method="hit"]
[connection signal="body_exited" from="Gate" to="Goal" method="hit"]
[connection signal="body_entered" from="Coin" to="Goal" method="hit"]
""",
        }
        path = self.write(files)
        with (Path(path) / "project.godot").open("a", encoding="utf-8") as settings:
            settings.write('\n[layer_names]\n\n2d_physics/layer_2="Players"\n')

        def found() -> list[tuple]:
            answer = run("check", path)
            self.assertEqual({*codes(answer)} - {"scene_never_touches"}, set(), answer["problems"])
            return sorted((p["message"].split('"')[1], p["line"]) for p in answer["problems"])

        # The Gate is given a mask that fits in main.tscn, and Hand can find the Coin.
        self.assertEqual(found(), [("Ball", 31), ("Coin", 33), ("Eye", 23), ("Goal", 15), ("Player", 10)])
        problems = {p["message"].split('"')[1]: p for p in run("check", path)["problems"]}
        self.assertEqual(problems["Goal"]["message"], '"Goal" looks at layer 1, but no bodies are on that, so body_entered never comes.')
        self.assertIn('on layer 2 ("Players") in main.tscn Player.', problems["Goal"]["hint"])
        self.assertIn("contact_monitor = true", problems["Ball"]["hint"])
        # A script that puts something on layer 1 and 4 counts, and after one that can't be read nothing is said, except about the Ball.
        for script, left in (("set_collision_layer_value(4, true)\n\tcollision_layer |= 1 << 0", ["Ball", "Coin"]), ("$Wall.collision_layer = randi()", ["Ball"]), ("add_child(StaticBody2D.new())", ["Ball", "Coin", "Eye", "Player"])):
            (Path(path) / "body.gd").write_text(body + script + "\n", encoding="utf-8")
            self.assertEqual([name for name, _ in found()], left, script)

    def test_mistakes_are_found_by_playing_at_random(self) -> None:
        path = str(self.folder / "mistakes")
        shutil.copytree(REPO / "tests" / "projects" / "mistakes", path)
        self.assertEqual(codes(run("run", path)), [])  # Nothing to see when nobody plays.
        answer = run("fuzz", path)
        self.assertEqual(sorted(codes(answer)), ["falls_forever", "rule_broken", "script_error"])
        found = {f["message"].split(" ")[0]: f for f in answer["data"]["found"]}
        self.assertTrue(all(f["repeats"] for f in found.values()), found)
        self.assertLessEqual(len(found["Broken"]["steps"]), 3)  # Buying twice.
        self.assertLessEqual(len(found["Out"]["steps"]), 10)  # Jumping, pausing in the air, going on, and jumping again.
        self.assertIn("jump", json.dumps(found["Out"]["steps"]))
        self.assertLess(answer["data"]["state"]["coins"][0], 0)
        same = [run("fuzz", path, "--minutes", "0.4", "--no-keep")["data"]["found"] for _ in range(2)]
        self.assertTrue(same[0])
        self.assertEqual([f["steps"] for f in same[0]], [f["steps"] for f in same[1]])

        # They are tests now: wrong before the repair, right after it.
        answer = run("test", path)
        self.assertEqual((sorted(codes(answer)), answer["data"]["failed"]), (["rule_broken", "script_error"], 2))
        for name, before, after in (("main.gd", "coins -= 1", "coins = maxi(coins - 1, 0)"), ("player.gd", "_jumps.clear()", "pass")):
            script = Path(path, name)
            script.write_text(script.read_text(encoding="utf-8").replace(before, after), encoding="utf-8")
        answer = run("test", path)
        self.assertEqual((answer["problems"], answer["data"]["passed"]), ([], 2))

    def test_rules_hold_in_every_frame(self) -> None:
        path = Path(self.new("2d"))
        main = path / "main.gd"
        main.write_text(main.read_text(encoding="utf-8") + '\n\nfunc agent_rules() -> Dictionary:\n\treturn {"the player stays on the left": player.position.x < 400.0}\n', encoding="utf-8")
        there_and_back = [{"frames": 30, "actions": ["move_right"]}, {"frames": 30, "actions": ["move_left"]}]
        answer = run("play", str(path), "--steps", json.dumps([*there_and_back, {"cmd": "reset"}, *there_and_back]))
        self.assertEqual([(p["code"], p["step"], p["file"]) for p in answer["problems"]], [("rule_broken", 1, "res://main.gd"), ("rule_broken", 4, "res://main.gd")])
        (path / "tests" / "test_rules.gd").write_text("extends RefCounted\n\n\nfunc test_walk(t) -> void:\n\tawait t.scene(\"res://main.tscn\")\n\tawait t.frames(30, [\"move_right\"])\n\tt.ok(true)\n", encoding="utf-8")
        answer = run("test", str(path), "--filter", "test_walk")
        self.assertEqual((codes(answer), answer["data"]["failed"]), (["rule_broken"], 1))

    def test_only_good_games_are_saved(self) -> None:
        path = self.new("2d")
        good = {"frames": 5, "expect": {"score": 0}}

        def save(*steps: dict, name: str = "a", **more: object) -> dict:
            return run("play", path, "--steps", json.dumps([*steps, {"cmd": "save", "name": name, **more}]))

        for steps, name, why in (([], "a", "Nothing was played"), ([good], "../a", "only letters"), ([{"expect": {"score": 7}}], "a", "score is 0, expected 7"), ([{"until": {"scor": 1}, "frames": 3}], "a", "there is no 'scor'")):
            answer = save(*steps, name=name)
            self.assertIn(why, answer["data"]["observations"][-1]["message"])
        self.assertFalse(list(Path(path).rglob("*.play.json")))
        self.assertEqual(save(good)["problems"], [])
        self.assertIn("there already", save(good)["problems"][0]["message"])
        self.assertEqual(save(good, replace=True)["problems"], [])
        self.assertEqual(codes(save({"frames": 5}, name="b")), ["test_checks_nothing"])

        # A game that isn't the same each time: it counts how often it was started.
        main = Path(path, "main.gd")
        counter = json.dumps((self.folder / "starts").as_posix())
        main.write_text(main.read_text(encoding="utf-8").replace("func _ready() -> void:", f"""var starts := 0


func _ready() -> void:
	starts = int(FileAccess.get_file_as_string({counter})) + 1
	var file := FileAccess.open({counter}, FileAccess.WRITE)
	file.store_string(str(starts))
	file.close()""").replace('return {"player"', 'return {"starts": starts, "player"'), encoding="utf-8")
        (self.folder / "starts").write_text("0", encoding="utf-8")
        answer = save({"expect": {"starts": 1}}, name="c")
        self.assertIn("went differently, at step 1: starts is 2, expected 1", answer["problems"][0]["message"])
        self.assertFalse(Path(path, "tests", "c.play.json").exists())

        Path(path, "tests", "broken.play.json").write_text('{"steps": [{"fames": 3}]}', encoding="utf-8")
        answer = run("test", path, "--filter", "broken")
        self.assertEqual((codes(answer), answer["problems"][0]["file"]), (["recording_not_loaded"], "res://tests/broken.play.json"))

    def test_a_picture_in_words(self) -> None:
        path = self.new("2d")
        picture = run("shot", path, "--describe")["data"]["pictures"][0]
        seen = {s["path"]: s for s in picture["seen"]}
        self.assertEqual(set(seen), {"Main/Background", "Main/Coins/*/Body", "Main/Player/Body", "Main/Hud/Score"})
        self.assertEqual((seen["Main/Coins/*/Body"]["count"], len(seen["Main/Coins/*/Body"]["at"]), seen["Main/Hud/Score"]["text"]), (5, 5, "Coins 0 / 5"))
        player = seen["Main/Player/Body"]
        self.assertAlmostEqual(player["x"] + player["width"] / 2, 320, delta=3)  # In the coordinates of the game, as for the mouse.
        red, green, blue = (int(player["color"][i:i + 2], 16) for i in (1, 3, 5))
        self.assertTrue(red > green > blue, player["color"])
        self.assertGreater(seen["Main/Background"]["part"], 0.95)
        self.assertNotIn("not_seen", picture)

        # The player behind something: it is there, but nobody can see it.
        scene = Path(path, "main.tscn")
        scene.write_text(scene.read_text(encoding="utf-8") + '\n[node name="Wall" type="ColorRect" parent="."]\noffset_left = 250.0\noffset_top = 100.0\noffset_right = 400.0\noffset_bottom = 250.0\ncolor = Color(0.2, 0.5, 0.3, 1)\n', encoding="utf-8")
        answer = run("play", path, "--steps", json.dumps([{"describe": True}]))["data"]["observations"][1]
        self.assertIn("Main/Wall", [s["path"] for s in answer["seen"]])
        self.assertEqual(answer["not_seen"], ["Main/Player"])
        self.assertNotIn("image", answer)

    def test_a_picture_in_words_in_3d(self) -> None:
        path = self.new("3d")
        scene = Path(path, "main.tscn")
        scene.write_text(re.sub(r"shadow_enabled = true\n", "", scene.read_text(encoding="utf-8")), encoding="utf-8")
        answer = run("shot", path, "--describe", "--renderer", "gl_compatibility", "--at", "0.5,1", "--output", str(self.folder / "words.png"))
        before, after = answer["data"]["pictures"]
        seen = {s["path"]: s for s in after["seen"]}
        self.assertLess(seen["Main/Player/Mesh"]["distance"], seen["Main/Goal/Mesh"]["distance"])
        self.assertAlmostEqual(before["light"]["brightness"], after["light"]["brightness"], delta=0.01)  # Looking changes nothing.
        self.assertTrue(any("shadow" in a for a in after["advice"]), after["advice"])

    def test_advice_about_a_picture(self) -> None:
        path = Path(self.new("3d"))
        (path / "tiny.gd").write_text("""extends Sprite2D


func _ready() -> void:
	var image := Image.create(16, 16, false, Image.FORMAT_RGB8)
	image.fill(Color.ORANGE)
	texture = ImageTexture.create_from_image(image)
""", encoding="utf-8")
        nodes = [
            {"add": "Sprite2D", "name": "Tiny", "set": {"script": "res://tiny.gd", "position": [200, 200], "scale": [4, 4]}},
            {"add": "MeshInstance3D", "name": "Bare", "set": {"mesh": {"type": "BoxMesh", "size": [6, 6, 6]}}},
        ]
        answer = run("scene", str(path), "main.tscn", "--edit", json.dumps(nodes))
        self.assertTrue(answer["ok"], answer)
        advice = " ".join(run("shot", str(path), "--describe")["data"]["pictures"][0]["advice"])
        self.assertIn("such as Main/Tiny. For pixel art", advice)
        self.assertIn("Main/Bare has no material", advice)

        settings = path / "project.godot"
        settings.write_text(settings.read_text(encoding="utf-8") + "\n[rendering]\n\ntextures/canvas_textures/default_texture_filter=0\n", encoding="utf-8")
        answer = run("shot", str(path), "--describe")
        self.assertIn("pictures", answer["data"], answer)
        self.assertNotIn("pixel art", " ".join(answer["data"]["pictures"][0]["advice"]))

    def test_every_look(self) -> None:
        styles = ["NONE", "FILM", "NOIR", "TOON", "COMIC", "INK", "PAINT", "PIXEL", "CRT"]
        for template in ("2d", "3d"):
            path = Path(self.new(template))
            main = path / "main.gd"
            main.write_text(main.read_text(encoding="utf-8") + """

var _look := BcLook.new()
var _seconds := 0.0


func _enter_tree() -> void:
	add_child(_look)
	move_child(_look, 0)


func _process(delta: float) -> void:
	_seconds += delta
	_look.style = clampi(int(_seconds * 10.0), 0, 8) as BcLook.Style
""", encoding="utf-8")
            moments = ",".join(f"{0.05 + n / 10:.2f}" for n in range(9))
            answer = run("shot", str(path), "--at", moments, "--describe", "--renderer", "gl_compatibility", "--timeout", "240")
            self.assertEqual([p for p in answer["problems"] if "video card drivers" not in p["message"]], [], template)
            pictures = dict(zip(styles, answer["data"]["pictures"]))
            self.assertEqual(len({Path(p["path"]).read_bytes() for p in pictures.values()}), 9)
            for style, picture in pictures.items():  # The tools look through it.
                self.assertIn("Main/Player/Body" if template == "2d" else "Main/Player/Mesh", [s["path"] for s in picture["seen"]], (template, style))
            self.assertLess(pictures["NOIR"]["light"]["colorful"], 0.1)
            self.assertGreater(pictures["COMIC"]["light"]["colorful"], pictures["NONE"]["light"]["colorful"])

    def test_what_changed_in_a_picture(self) -> None:
        def codes_of(*args: str) -> list[str]:
            # Windows without a graphics card gives a warning for every window. That says nothing about the game.
            return [p["code"] for p in run("shot", path, *args)["problems"] if "video card drivers" not in p["message"]]

        path = self.new("2d")
        before = str(self.folder / "before.png")
        self.assertEqual(codes_of("--describe", "--output", before), [])
        same = run("shot", path, "--baseline", before)
        self.assertEqual((same["ok"], same["data"]["pictures"][0]["compared"]["different"]), (True, 0))
        self.assertNotIn("picture_changed", codes(same))
        scene = Path(path, "main.tscn")
        original = scene.read_text(encoding="utf-8")
        scene.write_text(re.sub(r"offset_left = [\d.]+", "offset_left = 60.0", original), encoding="utf-8")
        answer = run("shot", path, "--baseline", before)
        changed = [p["message"] for p in answer["problems"] if p["code"] == "picture_changed"]
        self.assertEqual(len(changed), 1)
        self.assertIn("Main/Hud/Score moved", changed[0])
        compared = answer["data"]["pictures"][0]["compared"]
        self.assertTrue(Path(compared["marked"]).is_file())
        self.assertEqual((len(compared["places"]), compared["places"][0]["x"] < 60, compared["gone"]), (1, True, []))
        self.assertEqual(codes_of("--baseline", before, "--tolerance", "5"), [])
        self.assertEqual(codes_of("--baseline", before, "--size", "640x360"), ["other_size"])
        self.assertEqual(codes_of("--baseline", str(self.folder / "nothing.png")), ["no_baseline"])

    def test_shot(self) -> None:
        path = self.new("2d")
        answer = run("shot", path, "--at", "0.1,0.5", "--size", "320x180", "--output", str(self.folder / "100% new" / "a.png"))
        self.assertTrue(answer["ok"], answer)
        self.assertEqual([Path(p["path"]).name for p in answer["data"]["pictures"]], ["a_0.png", "a_1.png"])
        self.assertEqual([p["width"] for p in answer["data"]["pictures"]], [320, 320])
        answer = run("shot", path, "--at", "0.1,0.3,0.5", "--size", "320x180", "--strip")
        self.assertEqual([(p["moments"], p["width"], p["height"]) for p in answer["data"]["pictures"]], [([0.1, 0.3, 0.5], 646, 366)])
        answer = run("play", path, "--steps", '[{"frames": 40, "strip": 4}, {"strip": 1}]')
        image = answer["data"]["observations"][1]["image"]
        self.assertEqual((image["frames"], Path(image["path"]).is_file()), ([11, 21, 31, 41], True))
        # Windows without a graphics card gives a warning for every window, also without a strip.
        usual = run("play", path, "--steps", '[{"image": true}]')["problems"]
        self.assertEqual([p["message"] for p in answer["problems"] if p["code"] != "bad_step"], [p["message"] for p in usual])
        self.assertIn("bad_step", codes(answer))

    def test_shot_at_the_moment_that_matters(self) -> None:
        path = self.new("2d")
        right = json.dumps([{"actions": ["move_right"], "until": {"player:x": {">": 400}}}, {"frames": 1, "actions": ["move_right"]}])
        answer = run("shot", path, "--size", "320x180", "--steps", right, "--until", '{"player:x": {">": 420}}', "--at", "0,0.5")
        self.assertEqual(codes(answer), ["not_reached"])  # Nobody holds the key anymore.
        answer = run("shot", path, "--size", "320x180", "--steps", right, "--at", "0,0.5", "--describe")
        self.assertEqual(answer["problems"], [])
        first, second = answer["data"]["pictures"]
        self.assertTrue(0.3 < first["seconds"] < 0.6 and round(second["seconds"] - first["seconds"], 2) == 0.5, answer)
        self.assertGreater(next(s for s in first["seen"] if "Player" in s["path"])["x"], 380)
        answer = run("shot", path, "--size", "320x180", "--until", '{"score": 99}', "--strip")
        self.assertIn("score is 0, expected 99", answer["problems"][0]["message"])
        for wrong in (["--until", "score"], ["--until", "[]"], ["--steps", '[{"cmd": "reset"}]'], ["--steps", '[{"image": true}]'], ["--steps", '[{"jump": 1}]']):
            self.assertIn(codes(run("shot", path, *wrong))[0], ("usage", "bad_step"), wrong)

    def test_time_goes_on_while_nothing_is_drawn(self) -> None:
        """Without a graphics card only the frames just before a picture are drawn. That may not show."""
        path = self.new("2d")
        Path(path, "main.gd").write_text('''extends Node2D


func _ready() -> void:
	var sheet := ColorRect.new()
	sheet.size = Vector2(5000, 5000)
	var look := ShaderMaterial.new()
	look.shader = Shader.new()
	look.shader.code = "shader_type canvas_item; void fragment() { COLOR = vec4(vec3(TIME * 0.2), 1.0); }"
	sheet.material = look
	add_child(sheet)
	await RenderingServer.frame_post_draw
	push_error("drawn in frame %d" % Engine.get_process_frames())
''', encoding="utf-8")
        steps = [{"frames": 60, "image": True}, {"frames": 120, "image": True}]
        for command in (["shot", "--at", "1,3"], ["play", "--steps", json.dumps(steps)]):
            with self.subTest(command[0]):
                answer = run(command[0], path, "--size", "64x64", *command[1:])
                pictures = answer["data"].get("pictures") or [o["image"] for o in answer["data"]["observations"] if "image" in o]
                first, second = (p["darkest"] for p in pictures)
                self.assertTrue(0.18 < first < 0.3, answer)
                self.assertAlmostEqual(second - first, 0.4, delta=0.03, msg=answer)
                self.assertLess(int(re.search(r"drawn in frame (\d+)", json.dumps(answer))[1]), 5, answer)

    @unittest.skipUnless(shutil.which("openbox") and shutil.which("Xvfb"), "no openbox")
    def test_another_window_comes_to_the_front(self) -> None:
        """Then Godot lets go of all keys. What an agent holds stays held."""
        path = self.write({"other/project.godot": 'config_version=5\n\n[application]\n\nrun/main_scene="res://main.tscn"\n', "other/main.tscn": '[gd_scene format=3]\n\n[node name="Main" type="Node2D"]\n', "main.gd": """extends Node2D

var other := 0
var lost := 0


func _ready() -> void:
	add_to_group("agent")


func _process(_delta: float) -> void:
	if other == 0 and agent_state().held == 5:
		other = OS.create_process(OS.get_executable_path(), ["--path", ProjectSettings.globalize_path("res://other"), "--position", "700,100"])
	if other and not lost:
		OS.delay_msec(20)


func _notification(what: int) -> void:
	if what == NOTIFICATION_APPLICATION_FOCUS_OUT and other:
		lost += 1


func _exit_tree() -> void:
	if other:
		OS.kill(other)


func agent_state() -> Dictionary:
	return {"lost": lost, "held": [Input.is_action_pressed("ui_right"), Input.is_key_pressed(KEY_SPACE), Input.is_joy_button_pressed(0, JOY_BUTTON_X), Input.get_joy_axis(0, JOY_AXIS_LEFT_Y) == -0.5, Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)].count(true)}
"""})
        holds = {"actions": ["ui_right"], "keys": ["Space"], "gamepad": {"buttons": ["x"], "left": [0, -0.5]}, "mouse": {"x": 20, "y": 20, "hold": "left"}}
        with desktop():
            answer = run("play", path, "--window", "--steps", json.dumps([{**holds, "until": {"lost": 1}, "expect": {"held": 5}}, {**holds, "frames": 3, "expect": {"held": 5}}, {"expect": {"held": 0}}]))
        self.assertEqual(answer["problems"], [], answer)

    def test_a_step_that_is_not_reached_before_a_picture(self) -> None:
        if not has_screen() and not shutil.which("xvfb-run"):
            self.skipTest("no screen")
        answer = run("shot", self.new("2d"), "--size", "320x180", "--steps", '[{"until": {"score": 9}}]', "--at", "0")
        self.assertEqual([p["message"] for p in answer["problems"]], ["Not reached in 600 frames: score is 0, expected 9."])

    @unittest.skipUnless(shutil.which("openbox") and shutil.which("Xvfb"), "no openbox")
    def test_a_window_that_cannot_be_seen(self) -> None:
        """Minimized here. A Mac does the same with a window that is behind another one: Godot draws nothing in it."""
        path = self.write({"main.gd": """extends Node2D


func _ready() -> void:
	var look := ShaderMaterial.new()
	look.shader = Shader.new()
	look.shader.code = "shader_type canvas_item; void fragment() { COLOR = vec4(vec3(TIME * 0.2), 1.0); }"
	var sheet := ColorRect.new()
	sheet.size = Vector2(5000, 5000)
	sheet.material = look
	add_child(sheet)
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_MINIMIZED)
	await get_tree().create_timer(0.5).timeout
	if DisplayServer.window_can_draw():
		push_error("still there")
"""})
        with desktop():
            answer = run("shot", path, "--at", "1,3", "--size", "64x64", "--timeout", "40")
        self.assertTrue(answer["ok"], answer)
        first, second = (p["darkest"] for p in answer["data"]["pictures"])
        self.assertTrue(0.18 < first < 0.23 and 0.58 < second < 0.63, answer)

    def test_layout(self) -> None:
        """Main/Far overlaps the box of another label, but not its text."""
        path = str(self.folder / "layout")
        shutil.copytree(REPO / "tests" / "projects" / "layout", path)
        expected = [("layout_outside", "Main/Off"), ("layout_outside", "Main/Half"), ("layout_cut_off", "Main/Cut"), ("layout_button_covered", "Main/Play"), ("layout_overlap", "Main/A"), ("layout_missing_letters", "The font has no → 中, for example in Main/Arrow")]
        answer = run("play", path, "--steps", '[{"layout": true}]')
        found = [(p["code"], next(node for _, node in expected if node + " " in p["message"])) for p in answer["problems"]]
        self.assertEqual(sorted(found), sorted(expected))
        self.assertTrue(answer["ok"], answer)
        answer = run("test", path)
        self.assertFalse(answer["ok"], answer)
        self.assertEqual(len(answer["problems"]), 6, answer)

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_texts_that_are_hard_to_read(self) -> None:
        path = str(self.folder / "reading")
        shutil.copytree(REPO / "tests" / "projects" / "reading", path)
        answer = run("shot", path, "--size", "1152x648")
        found = {re.search(r'"(.+?)"', p["message"])[1]: float(re.search(r"behind it is ([\d.]+)", p["message"])[1]) for p in answer["problems"] if p["code"] == "layout_contrast"}
        expected = {"grey on white": 1.6, "white on white": 1.0, "nearly white": 1.0, "half there": 2.1, "grey on a picture": 1.7, "Bad button": 1.8, "rich text": 1.0}
        self.assertEqual(set(found), set(expected), answer)
        for name, contrast in expected.items():
            self.assertAlmostEqual(found[name], contrast, delta=0.3, msg=name)
        small = [p["message"] for p in answer["problems"] if p["code"] == "layout_small_text"]
        self.assertEqual(len(small), 1, answer)
        self.assertIn('Main/small letters "small letters", Main/small too "small too" are small: 1', small[0])

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_several_sizes_and_shapes(self) -> None:
        body = 'var {0} := {1}.new()\n\t{0}.position = Vector2({2}, 100)\n\tvar {0}_shape := CollisionShape2D.new()\n\t{0}_shape.shape = RectangleShape2D.new()\n\t{0}_shape.shape.size = Vector2(60, 60)\n\t{0}.add_child({0}_shape)\n\tadd_child({0})\n'
        script = "extends Node2D\n\n\nfunc _ready() -> void:\n\t" + "\t".join(body.format(*b) for b in (("area", "Area2D", 100), ("wall", "StaticBody2D", 200), ("cat", "CharacterBody2D", 300))) + "\tvar label := Label.new()\n\tlabel.name = \"Wide\"\n\tlabel.text = \"wide\"\n\tlabel.position.x = 500\n\tvar layer := CanvasLayer.new()\n\tadd_child(layer)\n\tlayer.add_child(label)\n\tpush_warning(\"the same\")\n"
        settings = 'config_version=5\n\n[application]\n\nrun/main_scene="res://main.tscn"\n\n[rendering]\n\nrenderer/rendering_method="gl_compatibility"\nenvironment/defaults/default_clear_color=Color(0, 0, 0, 1)\n'
        path = self.write({"main.gd": script, "project.godot": settings})
        answer = run("shot", path, "--size", "640x360,300x400", "--at", "0.1,0.2", "--shapes")
        pictures = answer["data"]["pictures"]
        self.assertEqual([(p["size"], p["width"], Path(p["path"]).name) for p in pictures], [(s, int(s[:3]), f"shot_{n}_{s}.png") for s in ("640x360", "300x400") for n in (0, 1)])
        self.assertEqual([p["message"] for p in answer["problems"] if "same" in p["message"]], ["the same"], answer)
        outside = [p["message"] for p in answer["problems"] if p["code"] == "layout_outside"]
        self.assertEqual(len(outside), 1, answer)
        self.assertIn("(with size 300x400, not with the other)", outside[0])
        seen = {n["color"] for n in run("shot", path, "--size", "640x360", "--at", "0.1", "--describe", "--shapes")["data"]["pictures"][0].get("seen", [])}
        self.assertTrue(seen, seen)
        self.assertLess(run("shot", path, "--size", "640x360", "--at", "0.1")["data"]["pictures"][0]["lightest"], pictures[0]["lightest"])
        self.assertEqual(codes(run("shot", path, "--size", "640x360,300x400", "--baseline", "a.png")), ["usage"])
        self.assertEqual(codes(run("shot", path, "--size", "640x360,big")), ["usage"])
        # As on a screen that is too small. The usual size was not asked for.
        path = self.write({"main.gd": "extends Node2D\n\n\nfunc _ready() -> void:\n\tget_window().size = Vector2i(400, 300)\n\n\nfunc _draw() -> void:\n\tdraw_circle(Vector2(200, 100), 50, Color.RED)\n", "project.godot": settings})
        self.assertNotIn("other_window_size", codes(run("shot", path, "--at", "0.1")))
        self.assertIn("other_window_size", codes(run("shot", path, "--at", "0.1", "--size", "640x360")))

    def test_touch(self) -> None:
        script = """extends Node2D

var log := []
var down := {}
var clicks := 0
var phone := DisplayServer.is_touchscreen_available()
var far := 0.0


func _ready() -> void:
	add_to_group("agent")
	$Fire.pressed.connect(func() -> void: log.append("fire"))


func _input(event: InputEvent) -> void:
	event = make_input_local(event)
	if event is InputEventScreenTouch:
		log.append("%d %s %s" % [event.index, "down" if event.pressed else "up", event.position])
		if event.pressed:
			down[event.index] = event.position
		else:
			down.erase(event.index)
	elif event is InputEventScreenDrag:
		down[event.index] = event.position
		far += event.relative.length()
	elif event is InputEventMouseButton and event.pressed:
		clicks += 1


func agent_state() -> Dictionary:
	return {"log": log, "fingers": down.size(), "first": down.get(0, Vector2.ZERO), "clicks": clicks, "phone": phone, "far": far}
"""
        scene = """[gd_scene format=3]

[ext_resource type="Script" path="res://main.gd" id="1"]

[sub_resource type="CircleShape2D" id="2"]
radius = 20.0

[node name="Main" type="Node2D"]
script = ExtResource("1")

[node name="Fire" type="TouchScreenButton" parent="."]
position = Vector2(250, 100)
shape = SubResource("2")
"""
        settings = 'config_version=5\n\n[application]\n\nrun/main_scene="res://main.tscn"\n\n[display]\n\nwindow/size/viewport_width=320\nwindow/size/viewport_height=180\nwindow/stretch/mode="canvas_items"\n'
        path = self.write({"main.gd": script, "main.tscn": scene, "project.godot": settings, "tests/test_tap.gd": 'extends RefCounted\n\n\nfunc test_tap(t) -> void:\n\tvar main: Node = await t.scene("res://main.tscn")\n\tawait t.step({"touch": [{"x": 40, "y": 50}]})\n\tawait t.step({"frames": 4, "touch": [{"to": [80, 50]}]})\n\tt.near(main.far, 40.0, 0.01)\n\tawait t.step({})\n\tt.eq(main.log, ["0 down (40.0, 50.0)", "0 up (80.0, 50.0)"])\n'})
        steps = [{"touch": [{"x": 40, "y": 50}]}, {}, {"frames": 10, "touch": [{"x": 100, "y": 50, "to": [200, 50]}, {"x": 250, "y": 100}]}, {"touch": [None, {}]}, {"touch": [{"x": 1, "y": 1}, {}]}, {}]
        answer = run("play", path, "--size", "640x360", "--touch", "--steps", json.dumps(steps))
        self.assertEqual(answer["problems"], [], answer)
        states = [o["state"] for o in answer["data"]["observations"]]
        self.assertTrue(states[0]["phone"])
        self.assertEqual([s["fingers"] for s in states], [0, 1, 0, 2, 1, 2, 0])
        self.assertEqual((states[1]["first"], states[3]["first"]), ([40, 50], [200, 50]))
        self.assertEqual(states[-1]["log"], ["0 down (40.0, 50.0)", "0 up (40.0, 50.0)", "0 down (100.0, 50.0)", "fire", "1 down (250.0, 100.0)", "0 up (200.0, 50.0)", "0 down (1.0, 1.0)", "0 up (1.0, 1.0)", "1 up (250.0, 100.0)"])
        self.assertEqual((states[-1]["clicks"], round(states[-1]["far"])), (3, 100))
        self.assertFalse(run("play", path, "--steps", "[{}]")["data"]["observations"][0]["state"]["phone"])
        self.assertEqual(run("test", path)["problems"], [])
        for wrong in ({"touch": {"x": 1}}, {"touch": [{"x": "1"}]}, {"touch": [{"x": 1, "y": 2, "down": True}]}, {"touch": [{"to": [1]}]}):
            self.assertIn("touch is a list", wrong_step(wrong), wrong)

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_the_complete_template_fits_every_screen(self) -> None:
        path = self.new("complete")
        pad = lambda *names: [step for name in names for step in ({"frames": 1, "gamepad": {"buttons": [name]}}, {"frames": 2})]
        look = [{"frames": 8, "layout": True}]
        # The start, both pages of the settings, the credits, the game and its pause.
        steps = look + pad("dpad_down", "a") + look + pad("dpad_right") + look + pad("b", "dpad_down", "a") + look + pad("b", "dpad_up", "dpad_up", "a") + [{"frames": 20}] + look + pad("start") + look
        for size in ("1280x720", "390x844"):
            answer = run("play", path, "--window", "--size", size, "--steps", json.dumps(steps))
            self.assertEqual(answer["problems"], [], size)
            self.assertTrue(answer["data"]["observations"][-1]["state"]["paused"], (size, answer["data"]["observations"][-1]))

    def test_animations_in_an_observation(self) -> None:
        path = self.write({"main.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://main.gd" id="1"]\n\n[node name="Main" type="Node2D"]\nscript = ExtResource("1")\n\n[node name="Player" type="AnimationPlayer" parent="."]\n\n[node name="Tree" type="AnimationTree" parent="."]\n\n[node name="Sprite" type="AnimatedSprite2D" parent="."]\n', "main.gd": """extends Node2D


func _ready() -> void:
	var library := AnimationLibrary.new()
	for given: String in ["walk", "jump"]:
		var animation := Animation.new()
		animation.length = 1.0 if given == "walk" else 0.5
		animation.loop_mode = Animation.LOOP_LINEAR if given == "walk" else Animation.LOOP_NONE
		library.add_animation(given, animation)
	$Player.add_animation_library("", library)
	$Player.play("walk")
	var frames := SpriteFrames.new()
	frames.add_animation("spin")
	for i in 5:
		frames.add_frame("spin", PlaceholderTexture2D.new())
	$Sprite.sprite_frames = frames
	$Sprite.play("spin")
	$Tree.active = false


func _physics_process(_delta: float) -> void:
	if Input.is_action_just_pressed("ui_accept"):
		$Player.play("jump")
		$Sprite.stop()
	if Input.is_action_just_pressed("ui_cancel"):
		var machine := AnimationNodeStateMachine.new()
		for given: String in ["walk", "jump"]:
			var node := AnimationNodeAnimation.new()
			node.animation = given
			machine.add_node(given, node)
		$Tree.tree_root = machine
		$Tree.anim_player = NodePath("../Player")
		$Tree.active = true
		$Tree.get("parameters/playback").start("walk")
"""})
        answer = run("play", path, "--steps", '[{"frames": 30}, {"frames": 6, "actions": ["ui_accept"]}, {"frames": 60}, {"frames": 16, "actions": ["ui_cancel"]}, {"limit": 0}]')
        self.assertTrue(answer["ok"], answer)
        nodes = [{n["path"]: (n["type"], n["animation"], n["progress"]) for n in o["nodes"]} for o in answer["data"]["observations"]]
        for number, expected in ((1, {"Main/Player": ("AnimationPlayer", "walk", 0.5), "Main/Sprite": ("AnimatedSprite2D", "spin", 0.5)}), (2, {"Main/Player": ("AnimationPlayer", "jump", 0.15)}), (3, {}), (4, {"Main/Tree": ("AnimationTree", "walk", 0.25)}), (5, {})):
            self.assertEqual({k: v[:2] for k, v in nodes[number].items()}, {k: v[:2] for k, v in expected.items()}, nodes)
            for name, value in expected.items():
                self.assertAlmostEqual(nodes[number][name][2], value[2], delta=0.05, msg=str(nodes[number]))

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_mcp_with_small_pictures(self) -> None:
        path = Path(self.new("2d"))
        server = Server(path, None)

        def ask(tool: str, **arguments: object) -> dict:
            return server.answer({"id": 1, "method": "tools/call", "params": {"name": tool, "arguments": arguments}})["result"]["structuredContent"]

        try:
            session = ask("play_start", window=True, size="640x360", image_width=160, shapes=True, timeout=90)["data"]["session"]
            image = ask("play_step", session=session, image=True)["data"]["image"]
            self.assertEqual((image["width"], image["height"]), (160, 90))
            pictures = ask("shot", size="320x180,180x320", at=[0.1], timeout=90)["data"]["pictures"]
            self.assertEqual([p["size"] for p in pictures], ["320x180", "180x320"])
            self.assertEqual([p["code"] for p in ask("test", timeout=0.01)["problems"]][:1], ["timeout"])
            self.assertEqual([p["code"] for p in ask("check", timeout=0)["problems"]], ["usage"])
        finally:
            server.close()

    def test_bench(self) -> None:
        path = self.new("2d")
        answer = run("bench", path, "--headless", "--seconds", "1", "--warmup", "0.2")
        self.assertGreater(answer["data"]["measured"]["fps"], 300)  # No limit is in the way.
        saved = Path(answer["data"]["saved"])
        before = json.loads(saved.read_text(encoding="utf-8"))
        before["measured"]["frame_ms_median"] /= 100
        saved.with_name("before.json").write_text(json.dumps(before), encoding="utf-8")
        answer = run("bench", path, "--headless", "--seconds", "1", "--warmup", "0.2", "--baseline", str(saved.with_name("before.json")))
        self.assertIn("slower", codes(answer))
        self.assertEqual(codes(run("bench", path, "--headless", "--baseline", str(saved.with_name("nothing.json")))), ["baseline_unreadable"])
        self.assertEqual(codes(run("bench", path, "--compare", "nonsense")), ["feature_unknown"])
        if engine.kind_of(Path(engine.find()["path"])) == "godot":
            self.assertEqual(codes(run("graphics", path)), ["needs_bouldercat"])

    def test_bench_knows_limits_and_finds_stutters(self) -> None:
        path = Path(self.new("2d"))
        main = path / "main.gd"
        main.write_text(main.read_text(encoding="utf-8") + """

var _clock := 0.0


func _process(delta: float) -> void:
	_clock += delta
	if _clock > 0.6 and _clock - delta <= 0.6:
		for i in 500:
			add_child(Node.new())
		OS.delay_msec(60)
""", encoding="utf-8")
        answer = run("bench", str(path), "--headless", "--seconds", "1", "--warmup", "0.2", "--most", "nodes=400,memory_mb=5000")
        self.assertEqual([p["message"].split(" is ")[0] for p in answer["problems"] if p["code"] == "over_limit"], ["nodes"])
        made = [s for s in answer["data"]["stutters"] if "new_nodes" in s]  # A busy computer adds others.
        self.assertEqual([(s["new_nodes"], s["ms"] >= 60) for s in made], [(500, True)], answer["data"]["stutters"])
        for wrong in (["--most", "nodes"], ["--most", "nonsense=3", "--headless", "--seconds", "0.2"], ["--counts", "--headless"]):
            self.assertEqual(codes(run("bench", str(path), *wrong)), ["not_drawn", "usage"] if "0.2" in wrong else ["usage"], wrong)

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_counts_are_the_same_each_time(self) -> None:
        path = self.new("platformer")
        options = ("bench", path, "--counts", "--seconds", "2", "--warmup", "0.5", "--size", "320x180")
        saved = run(*options)["data"]["saved"]
        before = str(Path(saved).with_name("before.json"))
        shutil.copy(saved, before)
        answer = run(*options, "--baseline", before, "--tolerance", "1")
        self.assertTrue(answer["ok"], answer)
        self.assertEqual([answer["data"]["changes"][name]["percent"] for name in ("draw_calls", "primitives")], [0, 0])

    def test_adapting_finds_what_fits_and_stays_there(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n", "tests/test_adapt.gd": """extends RefCounted

const COSTS: Array[float] = [1.0, 0.75, 0.6, 0.45, 0.34, 0.25]


# A computer that needs full_ms at the best level. Half a second per step, as in the game.
func settle(side: BcAdapt._Half, full_ms: float, seconds := 120) -> int:
	var changes := 0
	for step in seconds * 2:
		changes += int(side.judge(full_ms * COSTS[side.level], 16.0, step * 0.5))
	return changes


func test_strong_and_weak(t) -> void:
	for full_ms: float in [2.0, 15.0, 17.0, 24.0, 40.0, 60.0, 500.0]:
		var side := BcAdapt._Half.new(COSTS)
		t.ok(settle(side, full_ms) <= 3, "it stays put with %s ms" % full_ms)
		t.ok(full_ms * COSTS[side.level] <= 16.0 or side.level == 5, "%s ms fits" % full_ms)
		t.ok(side.level == 0 or full_ms * COSTS[side.level - 1] > 16.0 * 0.8, "no more is given up than needed with %s ms" % full_ms)
		settle(side, 2.0)
		t.eq(side.level, 0, "back to the best once there is time")


func test_a_level_that_was_too_heavy_waits(t) -> void:
	var side := BcAdapt._Half.new(COSTS)
	side.level = 1
	var changes := 0
	for step in 1200: # Level 0 is far heavier than its cost says.
		changes += int(side.judge(30.0 if side.level == 0 else 8.0, 16.0, step * 0.5))
	t.ok(changes <= 12, "%d changes in ten minutes" % changes)
"""})
        shutil.copytree(REPO / "addons", Path(path) / "addons")
        answer = run("test", path)
        self.assertEqual((answer["problems"], answer["data"]["passed"]), ([], 2))

    @unittest.skipUnless(has_screen() or shutil.which("xvfb-run"), "no screen")
    def test_adapting_in_a_real_game(self) -> None:
        path = Path(self.new("3d"))
        options = ("--seconds", "6", "--warmup", "1", "--size", "640x360", "--renderer", "gl_compatibility")
        self.assertNotIn("adapt", run("bench", str(path), *options[:1], "1", *options[2:])["data"])
        main = path / "main.gd"
        text = main.read_text(encoding="utf-8")
        main.write_text(text.replace("func _ready() -> void:\n", "func _ready() -> void:\n\tAdapt.target_fps = 5000.0\n"), encoding="utf-8")
        answer = run("bench", str(path), *options, "--adapt")
        self.assertTrue(answer["ok"], answer)
        self.assertEqual(answer["data"]["adapt"]["detail"], 0.25)  # No processor makes 5,000 frames per second here.
        self.assertIn("cpu_ms_median", answer["data"]["measured"])
        self.assertIn("no_adapt", codes(run("bench", self.new("2d"), *options, "--adapt")))

    def test_building_blocks_of_the_add_on(self) -> None:
        for name, count in (("open_world", 54), ("gameplay", 39)):
            path = self.folder / name
            shutil.copytree(REPO / "tests" / "projects" / name, path)
            shutil.copytree(REPO / "addons", path / "addons")
            for command in ("check", "test"):
                answer = run(command, str(path))
                self.assertEqual(answer["problems"], [], (name, command))
            self.assertEqual(answer["data"]["passed"], count)

    def test_a_whole_game_is_saved_and_loaded(self) -> None:
        path = self.folder / "saving"
        shutil.copytree(REPO / "tests" / "projects" / "saving", path)
        shutil.copytree(REPO / "addons", path / "addons")
        self.assertEqual(run("check", str(path))["problems"], [])
        answer = run("test", str(path))
        self.assertEqual((answer["data"]["passed"], answer["data"]["failed"]), (8, 0), answer)
        self.assertEqual([p["message"].split("'")[1] for p in answer["problems"] if p["severity"] == "error"], ["colour", "target"], answer)
        self.assertTrue(all(p["message"].startswith("BcSave: ") for p in answer["problems"]), answer)

    def test_conversations(self) -> None:
        path = self.folder / "talking"
        shutil.copytree(REPO / "tests" / "projects" / "talking", path)
        shutil.copytree(REPO / "addons", path / "addons")
        found = [(p["code"], p["line"], p["severity"]) for p in run("check", str(path))["problems"]]
        self.assertEqual(sorted(found, key=lambda one: one[1]), [
            ("talk_leads_nowhere", 3, "error"), ("talk_unreachable", 6, "warning"), ("talk_unknown_value", 9, "warning"), ("talk_wrong", 11, "error"), ("talk_wrong", 12, "error"),
            ("talk_wrong", 13, "error"), ("talk_wrong", 14, "error"), ("talk_loose_end", 15, "warning"), ("talk_unreachable", 17, "warning"), ("talk_wrong", 21, "error"), ("talk_loose_end", 22, "warning")])
        answer = run("test", str(path))
        self.assertEqual((answer["problems"], answer["data"]["passed"]), ([], 6))

    def test_quests(self) -> None:
        path = self.folder / "quests"
        shutil.copytree(REPO / "tests" / "projects" / "quests", path)
        shutil.copytree(REPO / "addons", path / "addons")
        found = [(p["line"], p["code"], p["severity"]) for p in run("check", str(path))["problems"]]
        self.assertEqual(sorted(found), [
            (1, "quest_wrong", "error"), (3, "quest_never", "warning"), (3, "quest_wrong", "error"), (5, "quest_unknown_value", "warning"), (6, "quest_wrong", "error"), (7, "quest_wrong", "error"),
            (8, "quest_never", "warning"), (9, "quest_never", "warning"), (11, "quest_wrong", "error"), (12, "quest_wrong", "error"), (13, "quest_wrong", "error"), (15, "quest_wrong", "error"),
            (16, "quest_wrong", "error"), (18, "quest_never", "warning"), (19, "quest_wrong", "error"), (20, "quest_wrong", "error")])
        answer = run("test", str(path))
        self.assertEqual((answer["problems"], answer["data"]["passed"]), ([], 6))

    def test_scripts_do_what_they_do_in_godot(self) -> None:
        path = self.folder / "scripts"
        shutil.copytree(REPO / "tests" / "projects" / "scripts", path)
        subprocess.run([engine.find()["path"], "--headless", "--path", str(path), "--import"], capture_output=True, timeout=120)
        expected = (path / "expected.txt").read_text(encoding="utf-8").splitlines()
        for switch in ("1", "0"):
            done = subprocess.run([engine.find()["path"], "--headless", "--path", str(path)], env={**os.environ, "BOULDERCAT_FAST_SCRIPTS": switch}, capture_output=True, text=True, timeout=120)
            self.assertEqual([line for line in done.stdout.splitlines() if line.startswith("R ")], expected, f"fast_scripts={switch}")
            self.assertNotIn("SCRIPT ERROR", done.stdout + done.stderr)
            self.assertEqual(done.returncode, 0)

    @unittest.skipUnless(HAS_ENGINE and engine.kind_of(Path(engine.find()["path"])) == "bouldercat", "only in Bouldercat Engine")
    @unittest.skipUnless(sys.platform == "linux" and shutil.which("xvfb-run"), "no virtual screen")
    def test_skipping_hidden_objects_gives_the_same_picture(self) -> None:
        path = self.folder / "hidden"
        shutil.copytree(REPO / "tests" / "projects" / "hidden", path)
        pictures = {}
        for switch in ("1", "0"):
            with unittest.mock.patch.dict(os.environ, {"BOULDERCAT_HIDDEN": switch}):
                answer = run("shot", str(path), "--at", "0.05,0.19", "--size", "256x144", "--timeout", "400", "--output", str(self.folder / f"{switch}_%d.png"))
            pictures[switch] = [Path(p["path"]).read_bytes() for p in answer["data"]["pictures"]]
        self.assertEqual(len(pictures["1"]), 2)
        self.assertEqual(pictures["1"], pictures["0"])

    @unittest.skipUnless(HAS_ENGINE and engine.kind_of(Path(engine.find()["path"])) == "bouldercat", "only in Bouldercat Engine")
    @unittest.skipUnless(sys.platform == "linux" and shutil.which("xvfb-run"), "no virtual screen")
    def test_large_uploads_give_the_same_picture(self) -> None:
        path = self.write({"main.gd": """extends Node3D

var thread := Thread.new()


func make() -> Array: # A picture with mipmaps and a mesh, both far above 1 MB, and small ones in between.
	var result := []
	for size: int in [1024, 16, 1500, 8]:
		var bytes := PackedByteArray()
		bytes.resize(size * size * 4)
		for i in size * size:
			bytes.encode_u32(i * 4, 0xff000000 | (i * 2654435 & 0xffffff))
		var image := Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, bytes)
		image.generate_mipmaps()
		result.append(ImageTexture.create_from_image(image))
		var sphere := SphereMesh.new()
		sphere.radial_segments = mini(size, 300)
		sphere.rings = mini(size, 200)
		var mesh := ArrayMesh.new()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, sphere.get_mesh_arrays())
		result.append(mesh)
	return result


func _ready() -> void:
	var camera := Camera3D.new()
	camera.position.z = 3.0
	add_child(camera)
	thread.start(make)
	var made := make()
	while thread.is_alive(): # It asks the renderer for things, which this thread has to answer.
		RenderingServer.force_sync()
	made.append_array(thread.wait_to_finish())
	for i in made.size() / 2:
		var ball := MeshInstance3D.new()
		var material := StandardMaterial3D.new()
		material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		material.albedo_texture = made[i * 2]
		ball.mesh = made[i * 2 + 1]
		ball.material_override = material
		ball.position = Vector3(i % 4 - 1.5, i / 4 - 0.5, 0.0)
		add_child(ball)
""", "main.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://main.gd" id="1"]\n\n[node name="Main" type="Node3D"]\nscript = ExtResource("1")\n'})
        pictures = []
        for switch in ("1", "0"):
            with unittest.mock.patch.dict(os.environ, {"BOULDERCAT_LARGE_UPLOADS": switch}):
                answer = run("shot", path, "--at", "0.1", "--size", "256x144", "--output", str(self.folder / f"{switch}.png"))
            self.assertEqual(answer["problems"], [])
            pictures.append(Path(answer["data"]["pictures"][0]["path"]).read_bytes())
        self.assertEqual(*pictures)

    @unittest.skipUnless(HAS_ENGINE and engine.kind_of(Path(engine.find()["path"])) == "bouldercat", "only repaired in Bouldercat Engine")
    def test_particles_follow_a_camera_that_is_far_away(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n", "test_far.gd": """extends RefCounted


func test_far(t) -> void:
	var camera := Camera3D.new()
	t.tree.root.add_child(camera)
	var ground := GPUParticlesCollisionHeightField3D.new()
	ground.follow_camera_enabled = true
	t.tree.root.add_child(ground)
	for place: Array in [[0.5, 0.0], [1.5, 1.0], [-7.25, -7.0], [3.0e7, 3.0e7], [-5.0e9, -5.0e9], [0.0, 0.0]]:
		camera.position = Vector3(place[0], 5.0, -place[0])
		await t.frames(2)
		t.eq(ground.position, Vector3(place[1], 0.0, -place[1]))
"""})
        self.assertEqual(run("test", path, "--timeout", "30")["problems"], [])

    @unittest.skipUnless(HAS_ENGINE and engine.kind_of(Path(engine.find()["path"])) == "bouldercat", "only repaired in Bouldercat Engine")
    def test_a_sound_that_goes_round_stays_inside_its_data(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n", "test_round.gd": """extends RefCounted

const FRAMES := 100


func make(format: AudioStreamWAV.Format, stereo: bool) -> AudioStreamWAV:
	var qoa := format == AudioStreamWAV.FORMAT_QOA
	var stream := AudioStreamWAV.new()
	stream.format = AudioStreamWAV.FORMAT_16_BITS if qoa else format
	stream.stereo = stereo
	stream.mix_rate = int(AudioServer.get_mix_rate())
	var bits: int = {AudioStreamWAV.FORMAT_8_BITS: 8, AudioStreamWAV.FORMAT_IMA_ADPCM: 4}.get(format, 16)
	var data := PackedByteArray()
	for i in FRAMES * bits / 8 * (2 if stereo else 1):
		data.append((i + 1) * 167 & 255) # The first is not 0, which is what comes after the data.
	stream.data = data
	if qoa:
		stream.save_to_wav("user://round.wav")
		stream = AudioStreamWAV.load_from_file("user://round.wav", {"compress/mode": 2})
	return stream


func hear(stream: AudioStreamWAV, frames: int) -> PackedVector2Array:
	var playback := stream.instantiate_playback()
	playback.start()
	return playback.mix_audio(1.0, frames + 2).slice(2) # The first two are silence.


func order(mode: AudioStreamWAV.LoopMode, begin: int, end: int, frames: int) -> Array[int]: # Which frame is heard when.
	var last := mini(end, FRAMES - 1)
	var around: Array = range(begin + int(end < FRAMES), last + 1)
	var heard: Array[int] = []
	heard.assign(range(last + 1))
	if mode == AudioStreamWAV.LOOP_PINGPONG:
		around = range(last - 1, begin, -1) + range(begin, last + 1)
	elif mode == AudioStreamWAV.LOOP_BACKWARD:
		around = range(mini(end, FRAMES) - 1, begin - 1, -1)
		heard.assign([0] if begin == 0 else around.slice(begin - 1))
	while heard.size() < frames:
		heard.append_array(around)
	return heard.slice(0, frames)


func test_round(t) -> void:
	for format: int in [AudioStreamWAV.FORMAT_8_BITS, AudioStreamWAV.FORMAT_16_BITS, AudioStreamWAV.FORMAT_IMA_ADPCM, AudioStreamWAV.FORMAT_QOA]:
		for stereo: bool in [false, true]:
			var stream := make(format, stereo)
			var once := hear(stream, FRAMES)
			for mode: int in [AudioStreamWAV.LOOP_FORWARD, AudioStreamWAV.LOOP_PINGPONG, AudioStreamWAV.LOOP_BACKWARD]:
				if format == AudioStreamWAV.FORMAT_IMA_ADPCM and mode != AudioStreamWAV.LOOP_FORWARD:
					continue # Godot plays these only forward.
				for begin: int in [0, 10]:
					for end: int in [60, FRAMES - 1, FRAMES, FRAMES + 50]:
						if format == AudioStreamWAV.FORMAT_IMA_ADPCM and end < FRAMES:
							continue # Godot plays the first value of the loop twice.
						stream.loop_mode = mode
						stream.loop_begin = begin
						stream.loop_end = end
						var heard := hear(stream, 420)
						var wrong := 0
						var right := order(mode, begin, end, 420)
						for i in 420:
							wrong += int(i >= heard.size() or not heard[i].is_equal_approx(once[right[i]]))
						t.eq(wrong, 0, "format %d, stereo %s, mode %d, from %d to %d" % [format, stereo, mode, begin, end])
"""})
        answer = run("test", path, "--timeout", "30")
        self.assertEqual((answer["problems"], answer["data"].get("passed")), ([], 1))

    @unittest.skipUnless(HAS_ENGINE and engine.kind_of(Path(engine.find()["path"])) == "bouldercat", "only repaired in Bouldercat Engine")
    def test_waiting_for_a_thread_that_needs_the_main_thread(self) -> None:
        path = self.write({"main.gd": "extends Node2D\n", "test_wait.gd": """extends RefCounted

const FILE := "user://material.tres"

var mesh := ArrayMesh.new()
var lock := Mutex.new()
var done := 0


func _init() -> void:
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = PackedVector3Array([Vector3.ZERO, Vector3.RIGHT, Vector3.UP])
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = "shader_type spatial; uniform sampler2D t; void fragment() { ALBEDO = texture(t, UV).rgb; }"
	material.set_shader_parameter("t", GradientTexture2D.new())
	ResourceSaver.save(material, FILE)


func work(_number := 0) -> void: # Both wait for the main thread.
	mesh.surface_get_arrays(0)
	var good := ResourceLoader.load(FILE, "", ResourceLoader.CACHE_MODE_IGNORE) is ShaderMaterial
	lock.lock()
	done += int(good)
	lock.unlock()


func test_task(t) -> void:
	WorkerThreadPool.wait_for_task_completion(WorkerThreadPool.add_task(work))
	t.eq(done, 1)


func test_group(t) -> void:
	WorkerThreadPool.wait_for_group_task_completion(WorkerThreadPool.add_group_task(work, 50))
	t.eq(done, 50)


func test_thread(t) -> void:
	var thread := Thread.new()
	thread.start(work)
	thread.wait_to_finish()
	t.eq(done, 1)


func test_semaphore(t) -> void:
	var ready := Semaphore.new()
	var id := WorkerThreadPool.add_task(func() -> void: work(); ready.post())
	ready.wait()
	WorkerThreadPool.wait_for_task_completion(id)
	t.eq(done, 1)


func test_mutex(t) -> void:
	var held := Mutex.new()
	var ready := Semaphore.new()
	var id := WorkerThreadPool.add_task(func() -> void: held.lock(); ready.post(); work(); held.unlock())
	ready.wait()
	held.lock()
	t.eq(done, 1)
	held.unlock()
	WorkerThreadPool.wait_for_task_completion(id)


func test_loop(t) -> void:
	var id := WorkerThreadPool.add_task(work)
	while not WorkerThreadPool.is_task_completed(id):
		pass
	WorkerThreadPool.wait_for_task_completion(id)
	t.eq(done, 1)


func test_loading_one_file_many_times_at_once(t) -> void:
	var ids := []
	for i in 200:
		ids.append(WorkerThreadPool.add_task(work, true))
	for id: int in ids:
		WorkerThreadPool.wait_for_task_completion(id)
	t.eq(done, 200)
"""})
        answer = run("test", path, "--timeout", "30")
        self.assertEqual((answer["problems"], answer["data"].get("passed")), ([], 7))

    @unittest.skipUnless(os.environ.get("BOULDERCAT_TEMPLATE"), "needs a release template of this engine, see docs/engine/changing.md")
    def test_a_release_build_survives_wrong_objects(self) -> None:
        path = self.folder / "guards"
        shutil.copytree(REPO / "tests" / "projects" / "release_guards", path)
        self.assertTrue(run("check", str(path))["ok"])

        def case(name: str) -> subprocess.CompletedProcess[str]:
            return subprocess.run([os.environ["BOULDERCAT_TEMPLATE"], "--headless", "--path", str(path)], env={**os.environ, "CASE": name}, capture_output=True, text=True, timeout=60)

        names = re.search(r"^CASES (.*)$", case("").stdout, re.M)[1].split()
        self.assertGreater(len(names), 20)
        for name in names:
            done = case(name)
            self.assertEqual(done.returncode, 0, name)
            self.assertIn(f"RESULT {name} GOOD", done.stdout)
            self.assertEqual("ERROR" in done.stderr, name not in ("all_exists", "right_class", "freed_returned", "freed_cast"), name)

    @unittest.skipUnless(HAS_ENGINE and engine.kind_of(Path(engine.find()["path"])) == "bouldercat", "only repaired in Bouldercat Engine")
    def test_quitting_while_scripts_run_on_other_threads(self) -> None:
        path = self.write({"main.gd": """extends Node2D

var numbers := {}
var lock := Mutex.new()
var mesh := RenderingServer.mesh_create()
var thread := Thread.new()


func work(milliseconds: int) -> void:
	var start := Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < milliseconds:
		var own := {}
		for i in 200:
			own[get_instance_id() + i] = name.length() # Uses the node.
		lock.lock()
		numbers = own
		lock.unlock()


func ask() -> void:
	for i in 100:
		RenderingServer.mesh_get_surface_count(mesh)
		OS.delay_msec(4)


func _ready() -> void:
	for i in 5:
		await get_tree().process_frame
	match OS.get_environment("QUIT_WHILE"):
		"task":
			WorkerThreadPool.add_task(work.bind(600))
		"group":
			WorkerThreadPool.add_group_task(func(_i: int) -> void: work(300), 8)
		"queue":
			for i in 60:
				WorkerThreadPool.add_task(work.bind(30))
		"thread":
			thread.start(work.bind(600))
		"server":
			WorkerThreadPool.add_task(ask)
		"forever":
			WorkerThreadPool.add_task(work.bind(60000))
	for i in 3:
		await get_tree().process_frame
	get_tree().quit(7)
"""})
        started = {}
        for case in ("nothing", "task", "group", "queue", "thread", "server", "forever"):
            started[case] = subprocess.Popen([engine.find()["path"], "--headless", "--path", path], env={**os.environ, "QUIT_WHILE": case}, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        for case, process in started.items():
            text = process.communicate(timeout=60)[0]
            self.assertEqual(process.returncode, 7, (case, text[-2000:]))
            self.assertEqual("BCQUIT" in text, case != "nothing", (case, text[-2000:]))
            self.assertNotIn("SCRIPT ERROR", text)

    @unittest.skipUnless(HAS_ENGINE and engine.kind_of(Path(engine.find()["path"])) == "bouldercat", "only repaired in Bouldercat Engine")
    def test_quitting_with_low_priority_tasks_in_line(self) -> None:
        path = self.write({"main.gd": """extends Node2D


func _ready() -> void:
	for i in 40:
		WorkerThreadPool.add_task(func() -> void: OS.delay_msec(5 + i % 7))
	get_tree().quit(7)
"""})
        # Without quit_wait, because that empties the line before the threads are stopped. Godot 4.8 hangs here forever.
        games = [subprocess.Popen([engine.find()["path"], "--headless", "--path", path], env={**os.environ, "BOULDERCAT_QUIT_WAIT": "0"}, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) for _ in range(4)]
        try:
            self.assertEqual([game.wait(timeout=30) for game in games], [7] * 4)
        finally:
            for game in games:
                game.kill()
                game.wait()

    @unittest.skipUnless(HAS_ENGINE and engine.kind_of(Path(engine.find()["path"])) == "bouldercat", "only in Bouldercat Engine")
    @unittest.skipUnless(sys.platform == "linux" and shutil.which("xvfb-run"), "no virtual screen")
    def test_quitting_while_the_gpu_still_has_to_answer(self) -> None:
        path = self.write({"main.gd": """extends Node3D

var mesh := SphereMesh.new()
var count := 0


func _ready() -> void:
	var camera := Camera3D.new()
	camera.position.z = 30.0
	add_child(camera)


func _process(_delta: float) -> void:
	count += 1
	if count > 6:
		get_tree().quit(7) # In this last frame another group is added, and the engine asks the GPU where its instances are.
	var group := MultiMesh.new()
	group.transform_format = MultiMesh.TRANSFORM_3D
	group.mesh = mesh
	group.instance_count = 40
	var places := PackedFloat32Array()
	for i in 40:
		places.append_array([1.0, 0.0, 0.0, i % 8 * 3.0 - 10.0, 0.0, 1.0, 0.0, i / 8 * 3.0 - 6.0, 0.0, 0.0, 1.0, -count])
	group.buffer = places
	var instance := MultiMeshInstance3D.new()
	instance.multimesh = group
	add_child(instance)
""", "main.tscn": '[gd_scene format=3]\n\n[ext_resource type="Script" path="res://main.gd" id="1"]\n\n[node name="Main" type="Node3D"]\nscript = ExtResource("1")\n'})
        for thread in ("safe", "separate"):
            done = subprocess.run(["xvfb-run", "-a", engine.find()["path"], "--path", path, "--resolution", "320x180", "--audio-driver", "Dummy", "--render-thread", thread], capture_output=True, text=True, timeout=60)
            text = done.stdout + done.stderr
            self.assertEqual(done.returncode, 7, (thread, text[-2000:]))
            # Godot 4.8 refuses to clean up the device after a render thread of its own, and then doesn't save the pipelines.
            self.assertNotIn("(finalize)", text, thread)

    def test_env(self) -> None:
        env = Env(self.new("balance"), axes=["move_left:move_right"], observe=["x", "speed", "angle", "spin"])
        try:
            first, _ = env.reset(seed=5)
            self.assertEqual(len(first), 4)
            steps, done = 0, False
            while not done:
                observation, reward, done, _, _ = env.step([1.0])
                self.assertEqual(reward, 1.0)
                steps += 1
            self.assertLess(steps, 100)
            self.assertGreater(observation[1], 0)
            self.assertEqual(env.reset(seed=5)[0], first)
        finally:
            env.close()

    def test_train_and_play_inside_the_game(self) -> None:
        path = self.new("balance")
        answer = run("train", path, "--axes", "move_left:move_right", "--observe", "x,speed,angle,spin", "--hidden", "4", "--population", "10", "--generations", "2", "--episodes", "1", "--workers", "2")
        self.assertTrue(answer["ok"], answer)
        self.assertEqual(answer["data"]["sizes"], [4, 4, 1])
        texts = run("play", path, "--steps", '[{"frames": 5}]')["data"]["observations"][1]["texts"]
        self.assertIn("played by policy.json", texts[0]["text"])
        self.assertTrue(run("test", path)["ok"])

    def test_training_that_goes_on(self) -> None:
        path = self.new("balance")
        policy = Path(path, "policy.json")
        options = ["train", path, "--axes", "move_left:move_right", "--observe", "x,speed,angle,spin", "--population", "6", "--generations", "1", "--episodes", "1", "--max-steps", "50", "--workers", "2"]
        self.assertEqual(run(*options, "--hidden", "2", "--continue")["problems"][0]["code"], "nothing_to_continue")
        self.assertEqual(run(*options, "--hidden", "2")["data"]["generations_in_all"], 1)
        first = policy.read_bytes()
        answer = run(*options, "--hidden", "2", "--continue")
        self.assertEqual((answer["problems"], answer["data"]["generations"], answer["data"]["generations_in_all"]), ([], 1, 2))
        second = policy.read_bytes()
        self.assertNotEqual(first, second)
        for other in (["--hidden", "3"], ["--hidden", "2", "--frames", "2"], ["--hidden", "2", "--axes", "move_right:move_left"]):
            self.assertEqual(run(*options, *other, "--continue")["problems"][0]["code"], "policy_differs")
        answer = run(*options, "--hidden", "2", "--population", "3000", "--limit", "1")
        self.assertEqual(([p["code"] for p in answer["problems"]], answer["data"].get("ended_by")), (["nothing_learned"], "limit"), answer)
        self.assertEqual(policy.read_bytes(), second)  # Nothing was learned, so nothing is lost.
        self.assertEqual(Path(run(*options, "--hidden", "2")["data"]["before"]).read_bytes(), second)
        self.assertEqual(sorted(p.name for p in Path(path).glob("policy.*")), ["policy.before.json", "policy.json"])

    def test_learning_and_tasks_through_mcp(self) -> None:
        self.new("balance")
        server = Server(self.folder, None)

        def ask(tool: str, **arguments: object) -> dict:
            return server.answer({"id": 1, "method": "tools/call", "params": {"name": tool, "arguments": arguments}})["result"]["structuredContent"]

        game = next(p.parent.name for p in self.folder.glob("*/project.godot"))
        options = {"project": game, "axes": "move_left:move_right", "observe": "x,speed", "hidden": "", "population": 5}
        answer = ask("train", **options, goal=1)
        self.assertEqual((answer["problems"], answer["data"]["ended_by"], answer["data"]["generations_in_all"]), ([], "goal", 1))
        for _ in range(10):  # On a busy computer the games may only have started when the time is over.
            answer = ask("train", **options, limit=4, **{"continue": True})
            self.assertEqual((answer["problems"], answer["data"]["ended_by"]), ([], "limit"))
            if answer["data"]["generations_in_all"] > 1:
                break
        self.assertGreater(answer["data"]["generations_in_all"], 1)
        self.assertIn("inventory", [t["name"] for t in ask("task", action="list")["data"]["tasks"]])
        self.assertEqual(ask("task", action="score")["problems"][0]["code"], "usage")
        self.assertIn("#", ask("task", action="start", name="inventory", folder="try")["data"]["assignment"])
        self.assertFalse(ask("task", action="score", name="inventory", folder="try")["data"]["solved"])

    def test_examples_in_the_documentation(self) -> None:
        path = Path(self.new("balance"))
        (path / "policy.json").write_text('{"layers": [{"weights": [[1, 1]], "bias": [0]}]}', encoding="utf-8")
        for name in ("moss", "dirt", "rock"):  # As docs/open-worlds.md tells to do first.
            self.assertTrue(run("texture", str(path), f"tiles/{name}", "--make", name, "--pixels", "64")["ok"])
        count = 0
        for page in [REPO / "README.md", REPO / "AGENTS.md", *sorted((REPO / "docs").rglob("*.md"))]:
            for kind, code in re.findall(r"(?ms)^```(\w+)\n(.*?)^```", page.read_text(encoding="utf-8")):
                if page.name in ("csharp.md", "first-game.md") and kind == "gdscript":
                    continue  # Tests of their own run these with the game that they belong to.
                if kind in ("gdscript", "gdshader"):
                    (path / f"example_{page.stem.replace('-', '_')}_{count}.{'gd' if kind == 'gdscript' else 'gdshader'}").write_text(code, encoding="utf-8")
                    count += 1
                elif kind in ("talk", "quests"):
                    (path / f"example.{kind}").write_text(code, encoding="utf-8")
                elif kind == "json":
                    json.loads(code)
                elif kind == "python":
                    code = code.replace('"tools"', repr(str(REPO / "tools"))).replace('"balance_game"', repr(str(path)))
                    subprocess.run([sys.executable, "-c", code], check=True, timeout=120)
                elif kind == "sh":
                    begun = ""
                    for line in code.splitlines(keepends=True):
                        try:
                            begun, command = "", shlex.split(begun + line, comments=True)
                        except ValueError:  # What is between quotes goes on on the next line.
                            begun += line
                            continue
                        if command[:1] == ["./bouldercat"] or command[:2] == ["npx", "bouldercat"]:
                            parser().parse_args(command[2 if command[0] == "npx" else 1:])  # Fails when an option doesn't exist.
                    self.assertEqual(begun, "", page.name)
        self.assertGreater(count, 6)
        answer = run("check", str(path))
        self.assertEqual(answer["problems"], [])


if __name__ == "__main__":
    unittest.main()
