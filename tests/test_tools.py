"""Tests of the command line, the MCP server and the documentation, with a real engine.

They use whatever engine `./bouldercat doctor` finds and are skipped when there is none.
"""

import hashlib
import io
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import unittest.mock
import zipfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from xml.etree import ElementTree

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "tools"))
from bouldercat import actions, api, browser, engine, graphics, hints, tasks  # noqa: E402
from bouldercat.cli import call, parser  # noqa: E402
from bouldercat.debug import Place, only_looks  # noqa: E402
from bouldercat.env import Env  # noqa: E402
from bouldercat.mcp import Server  # noqa: E402
from bouldercat.project import Log, Saves, compare_with, has_screen, wrong_step  # noqa: E402
from bouldercat.result import Result, Stop  # noqa: E402
from bouldercat.scenes import parse  # noqa: E402
from bouldercat.train import compute  # noqa: E402

try:
    engine.find()
    HAS_ENGINE = True
except Stop:
    HAS_ENGINE = False


def run(*arguments: str) -> dict:
    return call(list(arguments))[0].as_dict()


def codes(answer: dict) -> list[str]:
    return [p["code"] for p in answer["problems"]]


class WithoutEngine(unittest.TestCase):
    def test_a_driver_that_draws_the_same_is_no_problem(self) -> None:
        for message, expected in (("Your video card drivers seem not to support the required OpenGL 3.3 version, switching to ANGLE.", []), ("Virtual Machine detected, switching to ANGLE.", []), ("Your video card drivers seem not to support Vulkan, switching to OpenGL 3.", ["no_graphics_card"])):
            result = Result("run")
            log = Log(result, REPO)
            for line in ("ERROR: Can't create an instance.", "   at: create (drivers/some/file.cpp:12)", f"WARNING: {message}", "   at: DisplayServer (platform/some/file.cpp:3)"):
                log.feed(line)
            log.close()
            self.assertEqual([p["code"] for p in result.problems], expected)

    def test_new_games_start_with_our_logo(self) -> None:
        with tempfile.TemporaryDirectory() as folder:
            for template in ("2d", "platformer", "racing", "shooter", "multiplayer", "complete", "3d", "world", "balance"):
                game = Path(folder) / template
                self.assertTrue(run("new", str(game), "--template", template)["ok"])
                picture = re.search(r'^boot_splash/image="res://(.+)"$', (game / "project.godot").read_text(encoding="utf-8"), re.M)
                self.assertTrue(picture and (game / picture[1]).is_file(), template)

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
            self.assertEqual(codes(run("setup")), ["download_failed"])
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
                answer = run("setup")
                self.assertTrue(answer["ok"], answer)
                made = Path(answer["data"]["engine"]["path"])
                self.assertTrue(made.as_posix().endswith(program), made)
                self.assertIn({"Linux": "linux.arm64", "Windows": "win64", "Darwin": f"macos.{machine}"}[system], asked.call_args[0][0])
                self.assertTrue(os.name == "nt" or os.access(made, os.X_OK))
                self.assertEqual([p.name for p in (Path(folder) / "godot").iterdir()], [made.relative_to(Path(folder) / "godot").parts[0]])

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
                for tool, name in (("check", "project"), ("new", "folder"), ("play_start", "project"), ("train", "project"), ("task", "folder")):
                    more = {"train": {"axes": "jump"}, "task": {"action": "start", "name": "inventory"}}.get(tool, {})
                    answer = server.answer({"id": 1, "method": "tools/call", "params": {"name": tool, "arguments": {**more, name: path}}})
                    self.assertEqual(answer["result"]["structuredContent"]["problems"][0]["code"], "outside_root", (tool, path))
            for value in ("--output=/tmp/x", "; ls", "$(ls)"):
                answer = server.answer({"id": 1, "method": "tools/call", "params": {"name": "docs", "arguments": {"words": value}}})
                self.assertEqual(answer["result"]["structuredContent"]["command"], "docs")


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
        self.assertEqual(run("check", str(path))["problems"], [])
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
        answer = run("export", str(path), "--platform", "web", "--output", str(self.folder / "web"))
        self.assertTrue(answer["ok"], answer)
        self.assertTrue({"index.html", "index.pck", "index.wasm"} <= set(answer["data"]["files"]))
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
            "speling": "print(speeed)", "no_class": "var a: Enemmy = null", "waits": "var a := later()", "old_call": "move_and_slide(velocity, Vector2.UP)",
            "anything": "for one: Variant in [1]: var a := one", "no_kind": "var a := null", "old_class": "var a := KinematicBody2D.new()", "old_function": "var a := OS.get_unix_time()",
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

    def test_mistakes_are_found_by_playing_at_random(self) -> None:
        path = str(self.folder / "mistakes")
        shutil.copytree(REPO / "tests" / "projects" / "mistakes", path)
        self.assertEqual(codes(run("run", path)), [])  # Nothing to see when nobody plays.
        answer = run("fuzz", path, "--minutes", "3")
        self.assertEqual(sorted(codes(answer)), ["falls_forever", "rule_broken", "script_error"])
        found = {f["message"].split(" ")[0]: f for f in answer["data"]["found"]}
        self.assertTrue(all(f["repeats"] for f in found.values()), found)
        self.assertLessEqual(len(found["Broken"]["steps"]), 3)  # Buying twice.
        self.assertLessEqual(len(found["Out"]["steps"]), 7)  # Jumping, pausing in the air, going on, and jumping again.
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
        self.assertNotIn("pixel art", " ".join(run("shot", str(path), "--describe")["data"]["pictures"][0]["advice"]))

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
        for name, count in (("open_world", 32), ("gameplay", 28)):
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
        answer = ask("train", **options, limit=4, **{"continue": True})
        self.assertEqual((answer["problems"], answer["data"]["ended_by"]), ([], "limit"))
        self.assertGreater(answer["data"]["generations_in_all"], 1)
        self.assertIn("inventory", [t["name"] for t in ask("task", action="list")["data"]["tasks"]])
        self.assertEqual(ask("task", action="score")["problems"][0]["code"], "usage")
        self.assertIn("#", ask("task", action="start", name="inventory", folder="try")["data"]["assignment"])
        self.assertFalse(ask("task", action="score", name="inventory", folder="try")["data"]["solved"])

    def test_examples_in_the_documentation(self) -> None:
        path = Path(self.new("balance"))
        (path / "policy.json").write_text('{"layers": [{"weights": [[1, 1]], "bias": [0]}]}', encoding="utf-8")
        count = 0
        for page in [REPO / "README.md", REPO / "AGENTS.md", *sorted((REPO / "docs").rglob("*.md"))]:
            for kind, code in re.findall(r"(?ms)^```(\w+)\n(.*?)^```", page.read_text(encoding="utf-8")):
                if kind in ("gdscript", "gdshader"):
                    (path / f"example_{page.stem.replace('-', '_')}_{count}.{'gd' if kind == 'gdscript' else 'gdshader'}").write_text(code, encoding="utf-8")
                    count += 1
                elif kind == "talk":
                    (path / "example.talk").write_text(code, encoding="utf-8")
                elif kind == "json":
                    json.loads(code)
                elif kind == "python":
                    code = code.replace('"tools"', repr(str(REPO / "tools"))).replace('"balance_game"', repr(str(path)))
                    subprocess.run([sys.executable, "-c", code], check=True, timeout=120)
                elif kind == "sh":
                    for line in code.splitlines():
                        command = shlex.split(line, comments=True)
                        if command[:1] == ["./bouldercat"] or command[:2] == ["npx", "bouldercat"]:
                            parser().parse_args(command[2 if command[0] == "npx" else 1:])  # Fails when an option doesn't exist.
        self.assertGreater(count, 6)
        answer = run("check", str(path))
        self.assertEqual(answer["problems"], [])


if __name__ == "__main__":
    unittest.main()
