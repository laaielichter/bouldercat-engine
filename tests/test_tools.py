"""Tests of the command line, the MCP server and the documentation, with a real engine.

They use whatever engine `./bouldercat doctor` finds and are skipped when there is none.
"""

import json
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "tools"))
from bouldercat import engine  # noqa: E402
from bouldercat.cli import call, parser  # noqa: E402
from bouldercat.env import Env  # noqa: E402
from bouldercat.mcp import Server  # noqa: E402
from bouldercat.project import has_screen  # noqa: E402
from bouldercat.result import Stop  # noqa: E402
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
    def test_wrong_use_is_explained(self) -> None:
        for arguments in (["nonsense"], ["shot", "--at", "x", "."], ["new"], ["features", "nonsense"]):
            result, _ = call(arguments)
            self.assertFalse(result.ok, arguments)
            self.assertIn(result.code, (2, 3), arguments)

    def test_docs_are_found(self) -> None:
        self.assertIn("docs/engine/instance-culling.md", run("docs", "trees", "in", "the", "wind")["data"]["sections"][0]["id"])

    def test_network(self) -> None:
        network = [{"weights": [[1.0, 2.0]], "bias": [0.5]}, {"weights": [[2.0]], "bias": [-1.0]}]
        self.assertAlmostEqual(compute(network, [0.1, -0.2])[0], 2 * 0.197375 - 1, places=5)

    def test_mcp_versions(self) -> None:
        server = Server(REPO, None)
        old = server.answer({"id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18"}})
        self.assertEqual(old["result"]["protocolVersion"], "2025-06-18")
        new = server.answer({"id": 2, "method": "tools/list", "params": {"_meta": {"io.modelcontextprotocol/protocolVersion": "2026-07-28"}}})
        self.assertEqual(new["result"]["resultType"], "complete")
        self.assertEqual(server.answer({"id": 3, "method": "nonsense"})["error"]["code"], -32601)
        self.assertIsNone(server.answer({"method": "notifications/initialized"}))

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
                for tool, name in (("check", "project"), ("new", "folder"), ("play_start", "project")):
                    answer = server.answer({"id": 1, "method": "tools/call", "params": {"name": tool, "arguments": {name: path}}})
                    self.assertEqual(answer["result"]["structuredContent"]["problems"][0]["code"], "outside_root", (tool, path))
            for value in ("--output=/tmp/x", "; ls", "$(ls)"):
                answer = server.answer({"id": 1, "method": "tools/call", "params": {"name": "docs", "arguments": {"words": value}}})
                self.assertEqual(answer["result"]["structuredContent"]["command"], "docs")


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
        for template in ("2d", "3d", "balance"):
            path = self.new(template)
            for command in ("check", "run", "test"):
                answer = run(command, path)
                self.assertEqual(answer["problems"], [], (template, command))
            self.assertGreater(answer["data"]["passed"], 0)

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
        self.assertIn({"severity": "error", "code": "test_failed", "message": "test_wrong: one: expected 2, got 1", "file": "res://tests/test_wrong.gd", "line": 5}, answer["problems"])

    def test_endless_loop_is_stopped(self) -> None:
        path = Path(self.new("2d"))
        (path / "main.gd").write_text("extends Node2D\n\n\nfunc _ready() -> void:\n\twhile true:\n\t\tpass\n", encoding="utf-8")
        answer = run("run", str(path), "--timeout", "8")
        self.assertIn("timeout", codes(answer))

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
    def test_shot(self) -> None:
        path = self.new("2d")
        answer = run("shot", path, "--at", "0.1,0.5", "--size", "320x180")
        self.assertTrue(answer["ok"], answer)
        self.assertEqual([p["width"] for p in answer["data"]["pictures"]], [320, 320])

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

    def test_examples_in_the_documentation(self) -> None:
        path = Path(self.new("balance"))
        (path / "policy.json").write_text('{"layers": [{"weights": [[1, 1]], "bias": [0]}]}', encoding="utf-8")
        count = 0
        for page in [REPO / "README.md", REPO / "AGENTS.md", *sorted((REPO / "docs").rglob("*.md"))]:
            for kind, code in re.findall(r"(?ms)^```(\w+)\n(.*?)^```", page.read_text(encoding="utf-8")):
                if kind in ("gdscript", "gdshader"):
                    (path / f"example_{page.stem.replace('-', '_')}_{count}.{'gd' if kind == 'gdscript' else 'gdshader'}").write_text(code, encoding="utf-8")
                    count += 1
                elif kind == "json":
                    json.loads(code)
                elif kind == "python":
                    code = code.replace('"tools"', repr(str(REPO / "tools"))).replace('"balance_game"', repr(str(path)))
                    subprocess.run([sys.executable, "-c", code], check=True, timeout=120)
                elif kind == "sh":
                    for line in code.splitlines():
                        command = shlex.split(line, comments=True)
                        if command[:1] == ["./bouldercat"]:
                            parser().parse_args(command[1:])  # Fails when an option doesn't exist.
        self.assertGreater(count, 6)
        answer = run("check", str(path))
        self.assertEqual(answer["problems"], [])


if __name__ == "__main__":
    unittest.main()
