"""Tests of several games that play together, see docs/multiplayer.md."""

import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "tools"))
from bouldercat import engine  # noqa: E402
from bouldercat.cli import call  # noqa: E402
from bouldercat.mcp import Server  # noqa: E402
from bouldercat.network import ORDERED, RELIABLE, Network, wrong_step_of_players  # noqa: E402
from bouldercat.result import Stop  # noqa: E402

try:
    engine.find()
    HAS_ENGINE = True
except Stop:
    HAS_ENGINE = False


def run(*arguments: str) -> dict:
    return call(list(arguments))[0].as_dict()


def codes(answer: dict) -> list[str]:
    return [p["code"] for p in answer["problems"]]


class Wires(unittest.TestCase):
    """The network by itself, with one client."""

    def begin(self, **line: float) -> Network:
        network = Network(["1", "2"], 1, {"ping": 0.0, "jitter": 0.0, "loss": 0.0, **line})
        replies = network.pass_on({"1": {"opens": "server"}, "2": {"opens": "client"}})
        self.assertEqual((replies["1"]["id"], replies["2"]["id"]), (1, 2))
        return network

    def send(self, network: Network, frames: int, packets: dict[int, list]) -> list[tuple[int, str]]:
        """What the server gets when the client sends these packets in these frames, with the frame in which it comes."""
        result = []
        for frame in range(frames):
            network.frame += 1
            replies = network.pass_on({"1": {}, "2": {"out": [[1, *packet] for packet in packets.get(frame, [])]}})
            result += [(frame, packet[3]) for packet in replies["1"]["in"]]
        return result

    def test_a_connection_takes_time(self) -> None:
        network = self.begin(ping=100)
        news = {}
        for frame in range(1, 20):
            network.frame = frame
            for player, reply in network.pass_on({"1": {}, "2": {}}).items():
                news.update({(player, *item): frame for item in reply["news"]})
        self.assertEqual(news, {("2", "joined"): 5, ("1", "came", 2): 8})  # There and back is 6 frames, and one more way.

    def test_the_delay_is_half_the_ping(self) -> None:
        network = self.begin(ping=100)
        self.send(network, 30, {})
        self.assertEqual(self.send(network, 10, {2: [[0, 0, "a"]]}), [(4, "a")])  # Sent after the frame before: 3 frames.

    def test_only_what_may_be_lost_is_lost(self) -> None:
        many = {frame: [[0, 0, f"u{frame}"], [RELIABLE, 0, f"r{frame}"]] for frame in range(400)}
        network = self.begin(ping=60, jitter=50, loss=20)
        self.send(network, 60, {})
        came = [name for _, name in self.send(network, 600, many)]
        self.assertEqual([name for name in came if name[0] == "r"], [f"r{frame}" for frame in range(400)])  # All, and in order.
        loose = [name for name in came if name[0] == "u"]
        self.assertTrue(290 < len(loose) < 350, len(loose))
        self.assertNotEqual(loose, sorted(loose, key=lambda name: int(name[1:])))  # Some overtake others.

    def test_ordered_packets_never_go_back(self) -> None:
        network = self.begin(ping=60, jitter=80)
        self.send(network, 60, {})
        came = [int(name) for _, name in self.send(network, 400, {frame: [[ORDERED, 0, str(frame)]] for frame in range(300)})]
        self.assertEqual(came, sorted(came))
        self.assertLess(len(came), 300)  # What came too late is left out.

    def test_a_broken_wire(self) -> None:
        network = self.begin()
        self.send(network, 10, {})
        network.set({"loss": 100.0}, "2")
        self.assertEqual(self.send(network, 100, {5: [[0, 0, "gone"], [RELIABLE, 0, "kept"]]}), [])
        network.set({"loss": 0.0}, "2")
        self.assertEqual([name for _, name in self.send(network, 5, {})], ["kept"])
        network.set({"loss": 100.0}, "2")
        self.send(network, 400, {})
        self.assertFalse(network.links)

    def test_the_last_words_arrive(self) -> None:
        network = self.begin(ping=100, jitter=100, loss=30)
        self.send(network, 60, {})
        network.frame += 1
        network.pass_on({"1": {}, "2": {"out": [[1, RELIABLE, 0, "bye"]], "closed": True}})
        heard = []
        for _ in range(200):
            network.frame += 1
            reply = network.pass_on({"1": {}})["1"]
            heard += [packet[3] for packet in reply["in"]] + [item[0] for item in reply["news"]]
        self.assertEqual(heard, ["bye", "left"])

    def test_who_hosts_too(self) -> None:
        network = Network(["1", "2"], 1, {"ping": 0.0, "jitter": 0.0, "loss": 0.0})
        network.pass_on({"1": {"opens": "server"}, "2": {"opens": "server"}})
        self.assertEqual([p["code"] for p in network.problems], ["net_two_servers"])  # As a game that doesn't look at --join.
        network = self.begin()
        self.send(network, 5, {})
        replies = network.pass_on({"1": {}, "2": {"closed": True, "opens": "server"}})  # Somebody who pressed a button.
        self.assertEqual((network.problems, replies["2"]["id"], [item[0] for item in replies["1"]["news"]]), ([], 1, ["left"]))
        self.assertEqual(network.apart, {"2"})  # What it knows need not be the same anymore.
        network.pass_on({"1": {}, "2": {"closed": True, "opens": "client"}})
        self.assertEqual(network.apart, set())
        network.pass_on({"1": {"closed": True}, "2": {}})
        self.assertEqual(network.apart, {"1", "2"})  # Without a host everybody plays alone.

    def test_steps_are_looked_at(self) -> None:
        for step, why in (
            ({"players": {"1": {"frames": 3}}}, "The rest holds for all"), ({"players": [1]}, "object with what each does"), ({"players": {"2": {"actions": "jump"}}}, "actions and keys are lists"),
            ({"same": "score"}, "same is a list"), ({"net": {"lag": 3}}, "net is an object"), ({"net": {"loss": 101}}, "net is an object"), ({"join": 3}, "join is a list"), ({"fames": 3}, "Unknown: fames"),
        ):
            self.assertIn(why, wrong_step_of_players(step), step)
        self.assertEqual(wrong_step_of_players({"frames": 3, "players": {"1": {"actions": ["jump"], "net": {"ping": 3}, "until": {"score": 1}}}, "same": {"ball": 0.5}, "join": [3], "leave": ["server"], "net": {"loss": 5}}), "")


@unittest.skipUnless(HAS_ENGINE, "no engine: run ./bouldercat setup")
class Together(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.path = Path(temporary.name).resolve() / "together"
        shutil.copytree(REPO / "tests" / "projects" / "together", self.path)

    def play(self, *steps: dict, players: int = 3, more: tuple[str, ...] = ()) -> dict:
        return run("play", str(self.path), "--players", str(players), *more, "--steps", json.dumps(steps))

    def test_everybody_sees_the_same_after_a_while(self) -> None:
        steps = [
            {"until": {"heard": {"has": "came"}, "places:1": 0, "places:2": 0, "places:3": 0}},
            {"frames": 30, "nodes": False, "players": {"2": {"actions": ["right"]}, "3": {"actions": ["point"]}}},
            {"frames": 30, "expect": {"score": 1}, "same": ["score", "places"], "players": {"1": {"expect": {"net:connected": {"has": 3}}}}},
            {"cmd": "save", "name": "two_and_a_host"},
        ]
        answer = self.play(*steps)
        self.assertEqual(answer["problems"], [])
        first, connected, moving, still, saved = answer["data"]["observations"]
        self.assertEqual((first["frame"], list(first["players"]), "point" in first["actions"]), (1, ["1", "2", "3"], True))
        self.assertEqual([p["net"]["id"] for p in connected["players"].values()], [1, 2, 3])
        self.assertEqual([p["state"]["places"]["2"] < 30 for p in moving["players"].values()], [True, False, True])  # The others see it later.
        self.assertGreater(moving["players"]["1"]["net"]["sent"], 100)
        self.assertEqual(len({p["state"]["luck"] for p in still["players"].values()}), 3)  # Each has random numbers of its own.
        self.assertEqual(saved["steps"], 3)
        self.assertEqual(self.play(*steps[:3])["data"]["observations"], answer["data"]["observations"][:4])  # The same each time.

        kept = json.loads((self.path / "tests" / "two_and_a_host.play.json").read_text(encoding="utf-8"))
        self.assertEqual({k: kept[k] for k in ("players", "ping", "jitter", "loss")}, {"players": 3, "ping": 80, "jitter": 10, "loss": 1})
        answer = run("test", str(self.path))
        self.assertEqual((answer["problems"], answer["data"]["passed"], answer["data"]["tests"][0]["checks"]), ([], 1, 8))
        script = self.path / "main.gd"
        script.write_text(script.read_text(encoding="utf-8").replace("_set_score.rpc(score + 1)", "_set_score(score + 1)"), encoding="utf-8")
        answer = run("test", str(self.path))
        self.assertEqual((codes(answer), answer["data"]["failed"]), (["test_failed", "test_failed"], 1))
        self.assertIn("score is 0, expected 1", answer["problems"][0]["message"])

    def test_what_only_one_knows_is_found(self) -> None:
        answer = self.play({"frames": 40}, {"players": {"2": {"actions": ["mistake"]}}, "frames": 40, "same": ["score"]}, players=2)
        self.assertEqual(codes(answer), ["not_the_same"])
        self.assertIn("'score' is not the same everywhere: 0 for 1, 1 for 2.", answer["problems"][0]["message"])

    def test_coming_and_going(self) -> None:
        answer = self.play(
            {"frames": 40}, {"frames": 20, "players": {"1": {"actions": ["point"]}}},
            {"join": [3], "frames": 40, "expect": {"score": 1}},  # Late, and it still hears the score.
            {"leave": [1], "frames": 30},
            {"leave": ["server"], "frames": 30},
            players=2, more=("--server",))
        self.assertEqual(answer["problems"], [])
        late, left, alone = answer["data"]["observations"][3:]
        self.assertEqual(late["players"]["3"]["state"]["heard"], ["connected", "came 1", "came 2", "came 3"])
        self.assertEqual((left["players"]["1"]["event"], set(left["players"]["3"]["state"]["places"])), ("ended", {"3", "4"}))
        self.assertEqual(list(alone["players"]), ["server", "2", "3"])
        self.assertEqual(alone["players"]["2"]["state"]["heard"][-2:], ["left 1", "server gone"])
        self.assertEqual(alone["players"]["2"]["net"], {"id": 0, "connected": [], "sent": 0, "received": 0})

    def test_a_bad_connection(self) -> None:
        answer = self.play(
            {"frames": 40}, {"players": {"2": {"actions": ["point"], "net": {"loss": 100}}}, "frames": 60, "expect": {"score": 0}},
            {"net": {"loss": 0}, "frames": 40, "expect": {"score": 1}}, {"net": {"loss": 100}, "frames": 320}, {"join": [3], "frames": 330}, players=2)
        self.assertEqual(answer["problems"], [])
        heard = [p["state"]["heard"][-1] for p in answer["data"]["observations"][-1]["players"].values()]
        self.assertEqual(heard, ["left 2", "server gone", "failed"])

    def test_a_connection_that_has_ended_is_not_used(self) -> None:
        script = self.path / "main.gd"
        script.write_text(script.read_text(encoding="utf-8").replace("\tmultiplayer.multiplayer_peer = OfflineMultiplayerPeer.new()\n", "\tset_process(multiplayer.is_server())\n"), encoding="utf-8")
        answer = self.play({"frames": 40}, {"leave": [1], "frames": 40}, players=2)
        self.assertEqual((codes(answer), answer["problems"][0]["players"]), (["net_ended"], ["2"]))

    def test_playing_at_random_finds_what_differs(self) -> None:
        answer = run("fuzz", str(self.path), "--players", "2", "--minutes", "0.5")
        self.assertEqual(codes(answer), ["not_the_same"])
        steps = answer["data"]["found"][0]["steps"]
        self.assertLessEqual(len(steps), 5)
        self.assertIn("mistake", json.dumps(steps))
        self.assertNotIn("point", json.dumps(steps))
        self.assertEqual(steps[-1]["same"], True)
        answer = run("test", str(self.path))
        self.assertEqual((codes(answer), answer["data"]["failed"]), (["test_failed"], 1))
        script = self.path / "main.gd"
        script.write_text(script.read_text(encoding="utf-8").replace("score += 1 #", "_ask_for_a_point.rpc_id(1) #"), encoding="utf-8")
        self.assertEqual(run("test", str(self.path))["problems"], [])

    def test_wrong_use(self) -> None:
        for steps, why in (([{"players": {"7": {}}}], "There is no player 7"), ([{"leave": [5]}], "There is no player 5"), ([{"join": [2]}], "it plays already"), ([{"leave": [1, 2]}], "Nobody would be left")):
            answer = self.play(*steps, players=2)
            self.assertEqual(codes(answer), ["bad_step"])
            self.assertIn(why, answer["problems"][0]["message"])
        answer = run("play", str(self.path), "--steps", '[{"join": [2]}]')
        self.assertIn("--players 2", answer["problems"][0]["message"])
        self.assertEqual(codes(run("play", str(self.path), "--ping", "3")), ["usage"])

    def test_through_mcp(self) -> None:
        server = Server(self.path.parent, None)
        self.addCleanup(server.close)
        session = server.tool("play_start", {"project": "together", "players": 2, "net": {"ping": 0, "loss": 0}})["data"]["session"]
        server.tool("play_step", {"session": session, "frames": 30})
        answer = server.tool("play_step", {"session": session, "frames": 30, "players": {"2": {"actions": ["point"]}}, "expect": {"score": 1}, "same": ["score"]})
        self.assertEqual((answer["problems"], list(answer["data"]["players"])), ([], ["1", "2"]))
        answer = server.tool("play_step", {"session": session, "reset": 5})
        self.assertEqual((answer["problems"], answer["data"]["players"]["1"]["state"]["score"]), ([], 0))
        server.tool("play_stop", {"session": session})


@unittest.skipUnless(HAS_ENGINE, "no engine: run ./bouldercat setup")
class Moving(unittest.TestCase):
    """BcNet and BcSync: who moves doesn't wait for the server, and the server still decides."""

    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.path = Path(temporary.name).resolve() / "moving"
        shutil.copytree(REPO / "tests" / "projects" / "moving", self.path)
        shutil.copytree(REPO / "addons", self.path / "addons")

    def play(self, *steps: dict, players: int = 3, more: tuple[str, ...] = ()) -> list[dict[str, dict]]:
        """What each player knows after each step."""
        answer = run("play", str(self.path), "--players", str(players), *more, "--steps", json.dumps(steps))
        self.assertEqual(answer["problems"], [])
        return [{name: player["state"] for name, player in o["players"].items() if "state" in player} for o in answer["data"]["observations"]]

    def test_who_moves_does_not_wait(self) -> None:
        for more in (), ("--ping", "250", "--jitter", "40", "--loss", "5"):
            begin, first, _, _, still = self.play({"frames": 120}, {"frames": 8, "players": {"2": {"actions": ["right"]}}}, {"frames": 60, "players": {"2": {"actions": ["right", "jump"]}}},
                                                  {"frames": 60, "players": {"2": {"actions": ["left"]}, "3": {"actions": ["jump"]}}}, {"frames": 90, "same": True}, more=more)[1:]
            gone = [first[p]["places"]["2"][0] - begin[p]["places"]["2"][0] for p in "123"]
            self.assertGreater(gone[1], 15)
            self.assertLess(max(gone[0], gone[2]), gone[1] / 2)
            self.assertEqual([p["corrections"] for p in still.values()], [0, 0, 0])
            self.assertLess(max(p["jolt"]["2"] for p in still.values()), 21)  # As in a game for one: a jump begins with 10, and with 20 where the runner lands.

    def test_the_server_is_right_and_nobody_sees_a_jolt(self) -> None:
        for more, most in ((), 20), (("--ping", "200", "--jitter", "40", "--loss", "10"), 30):  # The push itself is 13.
            pushed = self.play({"frames": 120}, {"frames": 60, "players": {"2": {"actions": ["push"]}}}, {"frames": 60, "same": True}, more=more)[-1]
            self.assertLess(pushed["1"]["places"]["1"][0], 0)
            self.assertGreater(pushed["1"]["places"]["3"][0], 360)
            self.assertIn(pushed["3"]["corrections"], (1, 2))
            self.assertLess(pushed["3"]["jolt"]["3"], most)

    def test_a_shot_that_hits_on_the_screen_hits(self) -> None:
        seen = self.play({"frames": 120}, {"frames": 20, "players": {"3": {"actions": ["right"]}}}, {"frames": 30, "players": {"3": {"actions": ["right"]}, "2": {"actions": ["push"]}}})[-1]
        self.assertAlmostEqual(seen["1"]["saw"]["2"]["3"][0], seen["2"]["saw"]["2"]["3"][0], delta=0.5)
        self.assertGreater(seen["3"]["places"]["3"][0], seen["1"]["saw"]["2"]["3"][0] + 50)

    def test_the_line_is_out_for_a_moment(self) -> None:
        out, _, back = self.play({"frames": 120}, {"frames": 60, "net": {"loss": 100}, "players": {"3": {"actions": ["right"]}}}, {"frames": 40, "net": {"loss": 1}}, {"frames": 40, "same": True})[2:]
        self.assertEqual((out["1"]["places"]["3"][0], out["3"]["places"]["3"][0] > 380), (260, True))
        self.assertLess(back["3"]["tick"] - back["1"]["tick"], 8)  # Not slower from now on because of what piled up.

    def test_the_host_leaves(self) -> None:
        alone = self.play({"frames": 60}, {"frames": 30, "leave": ["server"]}, {"frames": 40, "actions": ["right"]}, players=2, more=("--server",))[-1]
        self.assertEqual([(p["over"], p["was"], p["places"]["1"][0] > 200) for p in alone.values()], [("the server left", 2, True), ("the server left", 3, True)])

    def test_what_comes_in_is_not_trusted(self) -> None:
        answer = run("test", str(self.path))
        self.assertEqual((answer["problems"], answer["data"]["passed"]), ([], 5))


if __name__ == "__main__":
    unittest.main()
