"""Several games of one project at the same time, for games with more than one player. See docs/multiplayer.md.

Every player is a program of its own, as on a computer of its own. They stand still together and go on together: in each
frame every game hands in what it sends, and Network decides when that arrives at the others, or that it doesn't. So the
same seed gives the same game each time, however busy the computer is. runtime/net.gd is the other end of this."""

from __future__ import annotations

import heapq
import itertools
import json
import math
import random
import re
import socket
import subprocess
from dataclasses import dataclass, field
from pathlib import Path
from typing import TYPE_CHECKING, Any

from .project import _LOOK, _SHAPES, FPS, NOT_KEPT, Game, Session, ensure_imported, has_screen, only_changes, output_folder, wrong_step
from .result import Result, Stop

if TYPE_CHECKING:
    from .coverage import Coverage

MOST = 16
LARGEST = 1392  # Bytes in one piece, as in ENet. What a game sends in a frame shares pieces, and a piece gets lost as a whole.
HEAD = 8  # Bytes before each packet in a piece.
GIVE_UP = 5 * FPS  # A connection without any answer ends after this many frames.
RELIABLE, ORDERED = 2, 1  # Of MultiplayerPeer.TransferMode.
USUAL = {"ping": 80.0, "jitter": 10.0, "loss": 1.0}  # A normal connection at home.
_WITH_PLAYERS = ("players", "same", "join", "leave", "net")
_ALONE = ("bot", "actions", "keys", "mouse", "touch", "gamepad", "type", "until", "expect", "strip", "record", "measure", *_LOOK)  # What one player can have for itself.


@dataclass
class _Link:
    """The way between one client and the server."""

    player: str
    number: int  # Of the client, in the game.
    asked: int  # The frame in which it wanted to join.
    open: bool = False
    silent: int = 0  # Frames in which nothing came through.
    ready: dict[str, int] = field(default_factory=dict)  # Nothing arrives before the connection does.
    last: dict[tuple[Any, ...], int] = field(default_factory=dict)  # When the last reliable packet arrives.
    newest: dict[tuple[Any, ...], int] = field(default_factory=dict)  # The last ordered packet that arrived.
    held: list[tuple[str, list[Any]]] = field(default_factory=list)  # Reliable packets that wait for a connection.


class Network:
    """Knows nothing of games: it takes what they send and gives back what is due."""

    def __init__(self, names: list[str], seed: int, line: dict[str, float]):
        self.random = random.Random(seed)
        self.names, self.line = names, line
        self.own: dict[str, dict[str, float]] = {}  # Players with another connection than the rest.
        self.frame = 0
        self.server, self.refuses = "", False
        self.links: dict[int, _Link] = {}
        self.used: set[int] = {1}
        self.due: dict[str, list[tuple[int, int, str, list[Any], Any]]] = {}
        self.order = itertools.count()
        self.numbers: dict[str, int] = {}  # What was given to a player that joins now.
        self.been: set[str] = set()  # Who hosted or joined before.
        self.apart: set[str] = set()  # Who has left the game of the others, and plays alone.
        self.problems: list[dict[str, Any]] = []

    def set(self, line: dict[str, float], player: str = "") -> None:
        if player:
            self.own[player] = {**self.own.get(player, {}), **line}
        else:
            self.line = {**self.line, **line}
            self.own = {name: {k: v for k, v in own.items() if k not in line} for name, own in self.own.items()}

    def of(self, link: _Link) -> dict[str, float]:
        return {**self.line, **self.own.get(link.player, {})}

    def pass_on(self, said: dict[str, dict[str, Any]]) -> dict[str, dict[str, Any]]:
        for player, message in said.items():
            self._hear(player, message)
        for link in list(self.links.values()):
            self._look_after(link)
        return {player: self._for(player) for player in said}

    def gone(self, player: str) -> None:
        """This game has ended, or closed its connection."""
        self.apart.add(player)
        if player == self.server:
            self.apart.update(link.player for link in self.links.values())
            for link in [link for link in self.links.values() if link.open]:
                self._end(link, client=True)
            self.server = ""
        for link in [link for link in self.links.values() if link.player == player]:
            self._end(link, server=True)
        self.due.pop(player, None)

    def _hear(self, player: str, message: dict[str, Any]) -> None:
        way = "down" if player == self.server else "up"
        for number, link in list(self.links.items()):
            if link.open and (way == "down" or link.player == player):
                to = number if way == "down" else 1
                self._send(link, way, [packet[1:] for packet in message.get("out", []) if int(packet[0]) == to])
        if player == self.server:
            self.refuses = bool(message.get("refuses"))
        for number in message.get("cut", []):
            if way == "up":
                self.gone(player)
            elif int(number) in self.links:
                self._end(self.links[int(number)], client=True)
        if message.get("closed"):
            self.gone(player)
        if message.get("opens") == "server":
            self.numbers[player] = 1
            if self.server and player in self.been:
                pass  # The others were left behind, for a game of its own. Nobody here joins that one.
            elif self.server:
                self.problems.append({"severity": "error", "code": "net_two_servers", "message": f"Player {player} hosts a game, but player {self.server} does already.", "hint": "Only the game that was started with --host may host. The others get --join. See docs/multiplayer.md."})
            else:
                self.server = player
                self.apart.discard(player)
        elif message.get("opens"):
            place = self.names.index(player) + 1 if player in self.names else 0
            number = place if place > 1 and place not in self.used else max(len(self.names), *self.used) + 1
            self.used.add(number)
            self.numbers[player] = number
            self.links[number] = _Link(player, number, self.frame)
            self.apart.discard(player)
        if message.get("opens"):
            self.been.add(player)

    def _look_after(self, link: _Link) -> None:
        if not link.open:
            if self.server and not self.refuses and self.of(link)["loss"] < 100:
                link.open = True
                there, back, again = self._late(link), self._late(link), self._late(link)
                link.ready = {"down": self.frame - 1 + there + back, "up": self.frame - 1 + there + back + again}
                self._give(link.player, link.ready["down"], "news", ["joined"])
                self._give(self.server, link.ready["up"], "news", ["came", link.number])
            elif self.frame - link.asked > GIVE_UP:
                self._end(link, client=True)
        elif self.of(link)["loss"] >= 100:
            link.silent += 1
            if link.silent > GIVE_UP:
                self._end(link, client=True, server=True)
        elif link.silent:
            link.silent = 0
            held, link.held = link.held, []
            for way, packet in held:
                self._send(link, way, [packet])

    def _end(self, link: _Link, client: bool = False, server: bool = False) -> None:
        """Whoever didn't end it hears of it, after everything that was sent before."""
        if self.links.pop(link.number, None) is None:
            return
        for wanted, way, player, item in ((client, "down", link.player, ["closed"]), (server, "up", self.server, ["left", link.number])):
            if wanted and player and (link.open or way == "down"):
                last = max([due for key, due in link.last.items() if key[0] == way] + [link.ready.get(way, 0)])
                end, sender = max(self.frame - 1 + self._late(link), last + 1), 1 if way == "down" else link.number
                waiting = self.due.get(player, [])
                waiting[:] = [e for e in waiting if not (e[2] == "in" and e[3][0] == sender and e[0] >= end)]
                heapq.heapify(waiting)
                self._give(player, end, "news", item)

    def _late(self, link: _Link) -> int:
        """Frames that something is on its way: at least one, also without any delay."""
        line = self.of(link)
        return self._frames(line["ping"] / 2 + self.random.random() * line["jitter"])

    @staticmethod
    def _frames(ms: float) -> int:
        return max(1, math.ceil(ms * FPS / 1000 - 1e-6))

    def _send(self, link: _Link, way: str, packets: list[list[Any]]) -> None:
        line = self.of(link)
        chance, again = line["loss"] / 100, line["ping"] + 4 * line["jitter"] + 1000 / FPS
        player, sender = (link.player, 1) if way == "down" else (self.server, link.number)
        room, lost, ms = 0, False, 0.0
        for mode, channel, data in packets:
            size = len(data) * 3 // 4 + HEAD
            if size > room:
                pieces = math.ceil(size / LARGEST)
                room = pieces * LARGEST
                drawn = [(self.random.random() < chance, self.random.random()) for _ in range(pieces)]
                lost, ms = any(d[0] for d in drawn), line["ping"] / 2 + max(d[1] for d in drawn) * line["jitter"]
            room -= size
            if chance >= 1 and mode == RELIABLE:
                link.held.append((way, [mode, channel, data]))
                continue
            late = ms
            if lost:
                if mode != RELIABLE:
                    continue
                late += again  # The sender notices that no answer came, and sends it once more.
                while self.random.random() < chance:
                    late += again
            due, key = max(self.frame - 1 + self._frames(late), link.ready[way]), (way, mode, channel)
            if mode == RELIABLE:  # Nothing overtakes these, so one that is late holds up the rest.
                due = link.last[key] = max(due, link.last.get(key, 0))
            self._give(player, due, "in", [sender, mode, channel, data], (link, key) if mode == ORDERED else None)

    def _give(self, player: str, due: int, kind: str, item: list[Any], ordered: Any = None) -> None:
        heapq.heappush(self.due.setdefault(player, []), (due, next(self.order), kind, item, ordered))

    def _for(self, player: str) -> dict[str, Any]:
        reply: dict[str, Any] = {"in": [], "news": []}
        if player in self.numbers:
            reply["id"] = self.numbers.pop(player)
        waiting = self.due.get(player, [])
        while waiting and waiting[0][0] <= self.frame:
            _, number, kind, item, ordered = heapq.heappop(waiting)
            if ordered:
                link, key = ordered
                if number < link.newest.get(key, 0):
                    continue  # A newer one was here first.
                link.newest[key] = number
            reply[kind].append(item)
        return reply


# --------------------------------------------------------------------------------------------------------------------------


def _wrong_line(line: Any) -> str:
    if not isinstance(line, dict) or set(line) - set(USUAL) or not all(isinstance(v, (int, float)) and not isinstance(v, bool) and 0 <= v <= 10000 for v in line.values()) or line.get("loss", 0) > 100:
        return 'net is an object such as {"ping": 200, "jitter": 30, "loss": 5}: milliseconds, milliseconds and percent.'
    return ""


def wrong_step_of_players(command: dict[str, Any]) -> str:
    """As wrong_step, with the fields that need several players."""
    if command.get("cmd", "step") != "step":
        return wrong_step(command)
    if wrong := wrong_step({k: v for k, v in command.items() if k not in _WITH_PLAYERS}) or _wrong_line(command.get("net", {})):
        return wrong
    parts = command.get("players", {})
    if not isinstance(parts, dict) or not all(isinstance(part, dict) for part in parts.values()):
        return 'players is an object with what each does, such as {"1": {"actions": ["jump"]}, "2": {}}.'
    for name, part in parts.items():
        if other := [k for k in part if k not in (*_ALONE, "net")]:
            return f"players, {name}: unknown: {', '.join(other)}. Known for one player: {', '.join(_ALONE)}, net. The rest holds for all, such as frames."
        if wrong := wrong_step({k: v for k, v in part.items() if k != "net"}) or _wrong_line(part.get("net", {})):
            return f"players, {name}: {wrong}"
    same = command.get("same", [])
    if not (isinstance(same, bool) or isinstance(same, list) and all(isinstance(name, str) for name in same) or isinstance(same, dict) and all(isinstance(v, (int, float)) and not isinstance(v, bool) for v in same.values())):
        return 'same is a list of names from agent_state(), such as ["score"], an object with how far apart they may be, such as {"ball": 0.5}, or true for what agent_same() names.'
    for name in ("join", "leave"):
        if not isinstance(command.get(name, []), list) or not all(isinstance(p, (str, int)) for p in command.get(name, [])):
            return f"{name} is a list of players, such as [2]."
    return ""


def _part_of(state: Any, name: str) -> Any:
    """Something from agent_state(), or a part of it: 'player:x'. None when it isn't there."""
    for part in name.split(":"):
        if isinstance(state, dict):
            state = state.get(part)
        elif isinstance(state, list):
            index = int(part) if part.isdigit() else "xyzw".find(part) if len(part) == 1 else -1
            state = state[index] if 0 <= index < len(state) else None
        else:
            return None
    return state


def _alike(a: Any, b: Any, margin: float) -> bool:
    if isinstance(a, (int, float)) and isinstance(b, (int, float)) and not isinstance(a, bool) and not isinstance(b, bool):
        return abs(a - b) <= margin + 0.0001
    if isinstance(a, list) and isinstance(b, list):
        return len(a) == len(b) and all(_alike(x, y, margin) for x, y in zip(a, b))
    if isinstance(a, dict) and isinstance(b, dict):
        return a.keys() == b.keys() and all(_alike(a[k], b[k], margin) for k in a)
    return type(a) is type(b) and a == b


def _free_port() -> int:
    """So that two of these can run next to each other. The game takes it, but nothing goes through it."""
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
            s.bind(("127.0.0.1", 0))
            return int(s.getsockname()[1])
    except OSError:
        return 7777


class Players:
    """A Session with several games in it, one for each player."""

    def __init__(self, engine: str, project: Path, *, players: int, server: bool = False, ping: float | None = None, jitter: float | None = None, loss: float | None = None, window: bool = False, size: str = "", scene: str = "", seed: int = 1, renderer: str = "", image_width: int = 0, shapes: bool = False, touch: bool = False, name: str = "", timeout: float = 60.0, coverage: Coverage | None = None):
        if not 1 <= players <= MOST:
            raise Stop("usage", f"--players goes from 1 to {MOST}.", exit_code=2)
        line = {**USUAL, **{k: float(v) for k, v in (("ping", ping), ("jitter", jitter), ("loss", loss)) if v is not None}}
        if wrong := _wrong_line(line):
            raise Stop("usage", wrong, exit_code=2)
        ensure_imported(engine, project, timeout)
        self.engine, self.project, self.timeout = engine, project, timeout
        self.start: dict[str, Any] = {"scene": scene, "seed": seed, "size": size, "touch": touch, "players": players, "server": server, **line}
        self.coverage = coverage
        self.window, self.shapes, self.renderer, self.image_width = window, shapes, renderer, image_width
        self.games: dict[str, Game] = {}
        self.picture = f"play_{name}_" if name else "play_"
        self._begin()

    def _begin(self) -> None:
        names = (["server"] if self.start["server"] else []) + [str(n + 1) for n in range(self.start["players"])]
        self.network = Network(names, self.start["seed"], {k: self.start[k] for k in USUAL})
        self.port = _free_port()
        self.frame = 1  # As in a game that plays alone.
        self.steps: list[dict[str, Any]] = []  # What was played since the start or the last reset, for save.
        self.went_wrong = ""
        self.told: dict[str, dict[str, Any]] = {}
        self.same: dict[str, float] = {}  # What agent_same() names.
        self.ended: dict[str, dict[str, Any]] = {}
        try:
            said = {}
            one_by_one = self.window and not has_screen()  # Two virtual screens that start at once can take the same number.
            for name in names:
                self._start_game(name)
                if one_by_one:
                    said[name] = self._next(name, "net")
            said = {name: said.get(name) or self._next(name, "net") for name in names}
            self._reply(said)
            self.first = self._look({})
        except BaseException:
            self.close()
            raise

    def _start_game(self, name: str) -> None:
        hosts = name == "server" or name == "1" and not self.start["server"]
        role = ["--server" if name == "server" else "--host" if hosts else "--join=127.0.0.1", f"--port={self.port}"]
        # Each player has random numbers of its own, as on another computer. What comes out the same only by luck doesn't here.
        seed = self.start["seed"] + 1000 * (0 if hosts else int(name))
        job = {"mode": "play", "net": True, "scene": self.start["scene"], "seed": seed, "output": str(output_folder(self.project) / f"{self.picture}{name}_%d.png"), "image_width": self.image_width, "touch": self.start["touch"]}
        self.games[name] = Game(self.engine, self.project, job, Result("play"), window=self.window, size=self.start["size"], renderer=self.renderer, arguments=[*(_SHAPES if self.shapes else []), "--", *role], coverage=self.coverage)

    def _next(self, name: str, wanted: str) -> dict[str, Any] | None:
        """What a game says next, or nothing when it has ended."""
        game, reason = self.games[name], ""
        for message in game.messages(self.timeout):
            if message.get("event") in (wanted, "error"):
                return message
            if message.get("event") in ("result", "quit", "fatal"):
                reason = message.get("reason") or message.get("message") or "the game quit by itself"
                break
        else:
            game._ended(False)
        self._remove(name, reason)
        return None

    def _remove(self, name: str, reason: str) -> None:
        game = self.games.pop(name)
        game.stop()
        self.network.gone(name)
        self.ended[name] = {"event": "ended", "reason": reason or "it stopped", "problems": game.result.problems}

    def _reply(self, said: dict[str, dict[str, Any] | None], waiting: list[str] | None = None) -> bool:
        """Tells every game what arrives, and whether the step ends here."""
        there = {name: message for name, message in said.items() if message is not None}
        stop = bool(waiting) and all(name not in said or there.get(name, {}).get("reached", True) for name in waiting or [])
        for name, reply in self.network.pass_on(there).items():
            text = json.dumps({**reply, "stop": stop})
            self._write(name, f"{len(text)} {text}")
        return stop

    def _write(self, name: str, text: str) -> None:
        stdin = self.games[name].process.stdin
        assert stdin
        try:
            stdin.write(text.encode() + b"\n")
            stdin.flush()
        except (OSError, ValueError):
            pass  # It has stopped; _next finds out.

    def _look(self, command: dict[str, Any]) -> dict[str, Any]:
        """Puts what all games tell in one observation."""
        players: dict[str, Any] = {}
        problems: list[tuple[str, list[dict[str, Any]]]] = []
        states: dict[str, Any] = {}
        for name in list(self.games):
            answer = self._next(name, "observation")
            if answer is None:
                continue
            game = self.games[name]
            problems.append((name, list(game.result.problems)))
            game.result.problems.clear()
            game.log.seen.clear()
            for field_name in ("event", "frame", "seconds"):
                answer.pop(field_name, None)
            if name not in self.network.apart:
                states[name] = answer["state"]
            told = self.told.get(name)
            self.told[name] = {**{k: told[k] for k in ("nodes", "texts") if told and k in told}, **answer}
            players[name] = only_changes(told, answer) if told and {**command, **command.get("players", {}).get(name, {})}.get("changes") else answer
        for name, end in self.ended.items():
            problems.append((name, end.pop("problems")))
            players[name] = end
        self.ended = {}
        result: dict[str, Any] = {"event": "observation" if self.games else "ended", "frame": self.frame, "seconds": round(self.frame / FPS, 4)}
        if not self.games:
            result["reason"] = "no player is left"
        for shared in ("actions", "size", "same"):  # The same in every game.
            told_by_all = [p.pop(shared) for p in players.values() if shared in p]
            if told_by_all and not command:
                result[shared] = told_by_all[0]
                if shared == "same":
                    self.same = told_by_all[0]
        result["players"] = dict(sorted(players.items(), key=lambda item: (item[0] != "server", len(item[0]), item[0])))
        pictures = [p["image"]["path"] for p in result["players"].values() if p.get("image")]
        if command.get("image") and len(pictures) > 1:
            first = next(iter(self.games))
            self.games[first].send({"cmd": "together", "pictures": pictures, "output": str(output_folder(self.project) / f"play_{self.frame}.png")})
            if answer := self._next(first, "together"):
                result["image"] = answer["image"]
        found = self._of_all(problems) + self._different(self.same if command.get("same") is True else command.get("same") or [], states) + self.network.problems
        self.network.problems = []
        if found:
            result["problems"] = found
        return result

    @staticmethod
    def _of_all(answers: list[tuple[str, list[dict[str, Any]]]]) -> list[dict[str, Any]]:
        """What goes wrong in several games is told once, with who had it."""
        found: dict[tuple[Any, ...], dict[str, Any]] = {}
        for name, problems in answers:
            for p in problems:
                key = (p["severity"], p["code"], p["message"], p.get("file"), p.get("line"))
                found.setdefault(key, {**p, "players": []})["players"].append(name)
        return [{**p, "message": f"{'Player ' if p['players'][0] != 'server' else 'The '}{p['players'][0]}: {p['message']}" if len(p["players"]) == 1 else p["message"]} for p in found.values()]

    @staticmethod
    def _different(same: Any, states: dict[str, Any]) -> list[dict[str, Any]]:
        result = []
        for name in same:
            values = {player: _part_of(state, name) for player, state in states.items()}
            margin = float(same[name]) if isinstance(same, dict) else 0.0
            first = next(iter(values.values()), None)
            if None in values.values():
                missing = [player for player, value in values.items() if value is None]
                result.append({"severity": "error", "code": "not_the_same", "message": f"There is no '{name}' in agent_state() of player {', '.join(missing)}.", "players": missing})
            elif not all(_alike(first, value, margin) for value in values.values()):
                told = ", ".join(f"{json.dumps(value)[:200]} for {player}" for player, value in values.items())
                result.append({"severity": "error", "code": "not_the_same", "message": f"'{name}' is not the same everywhere: {told}.", "hint": "Was there time for the last change to arrive? Give the step more frames without input. Otherwise something changes it in one game only: let the server do that, and send it to the others.", "players": list(values)})
        return result

    def ask(self, command: dict[str, Any]) -> dict[str, Any]:
        wrong = wrong_step_of_players(command)
        kind = command.get("cmd", "step")
        if command.get("same") is True and not self.same:
            wrong = 'same is true, but the game has no agent_same(). Give it one, or name what must be the same: ["score"].'
        if not wrong and kind == "step":
            wrong = self._wrong_names(command)
        if wrong:
            return {"event": "error", "message": wrong}
        if kind == "save":
            from .recording import save

            return save(self, str(command.get("name", "")), bool(command.get("replace")))
        if kind == "quit":
            self.close()
            return {"event": "ended", "reason": "asked to"}
        if kind == "reset":  # New programs, because a game on another computer doesn't remember either.
            self.close()
            self.start["seed"] = int(command.get("seed", self.start["seed"]))
            self._begin()
            answer = self.first
        else:
            if kind == "step":
                self._step(command)
            else:
                for name in self.games:
                    self.games[name].send(command)
            answer = self._look(command)
        errors = [p["message"] for p in answer.get("problems", []) if p["severity"] == "error"]
        if errors and not self.went_wrong:
            self.went_wrong = errors[0]
        return answer

    def _wrong_names(self, command: dict[str, Any]) -> str:
        there = set(self.games)
        for name in map(str, command.get("leave", [])):
            if name not in there:
                return f"There is no player {name} to leave. There are: {', '.join(self.games)}."
            there.discard(name)
        for name in map(str, command.get("join", [])):
            if name in there or not re.fullmatch(r"[1-9]\d?", name) or int(name) > MOST:
                return f"Player {name} can't join: {'it plays already' if name in there else f'a player is a number from 1 to {MOST}'}."
            there.add(name)
        if other := [name for name in command.get("players", {}) if name not in there]:
            return f"There is no player {', '.join(other)}. There are: {', '.join(sorted(there))}."
        return "" if there else "Nobody would be left."

    def _step(self, command: dict[str, Any]) -> None:
        for name in map(str, command.get("leave", [])):
            self.games[name].send({"cmd": "quit"})
            try:
                self.games[name].process.wait(5)
            except subprocess.TimeoutExpired:
                pass
            self._remove(name, "asked to")
        for name in map(str, command.get("join", [])):
            self.told.pop(name, None)
            self._start_game(name)
            self._reply({name: self._next(name, "net")})
            if name in self.games:
                self._next(name, "observation")
        self.network.set({k: float(v) for k, v in command.get("net", {}).items()})
        parts: dict[str, dict[str, Any]] = {}
        for name in self.games:
            own = dict(command.get("players", {}).get(name, {}))
            self.network.set({k: float(v) for k, v in own.pop("net", {}).items()}, name)
            all_do = {k: v for k, v in command.items() if k not in _WITH_PLAYERS and not (k == "bot" and set(own) & {"actions", "keys", "mouse", "gamepad", "type"})}
            parts[name] = {**all_do, **own}
            for conditions in ("until", "expect"):
                if conditions in command and conditions in own:
                    parts[name][conditions] = {**command[conditions], **own[conditions]}
        waiting = [name for name, part in parts.items() if "until" in part]
        frames = command.get("frames", 600 if waiting else 1)
        for name, part in parts.items():
            self.games[name].send({**part, "frames": frames})
        before = self.frame
        for _ in range(frames):
            if not self.games:
                break
            self.frame += 1
            self.network.frame += 1
            if self._reply({name: self._next(name, "net") for name in list(self.games)}, waiting):
                break
        kept = {k: v for k, v in command.items() if k not in NOT_KEPT}
        if "players" in kept:
            kept["players"] = {name: {k: v for k, v in part.items() if k not in NOT_KEPT} for name, part in kept["players"].items()}
        if waiting and "frames" not in kept:
            # A test must notice when something takes far longer than it did, but not fail over a small change.
            kept["frames"] = max(2 * (self.frame - before), self.frame - before + 30)
        self.steps.append(kept)

    def kill(self) -> None:
        for game in list(self.games.values()):
            game.kill()

    def close(self) -> None:
        if self.window:  # Asking nicely takes longer, and is only needed to keep the shaders that were built.
            for game in self.games.values():
                game.send({"cmd": "quit"})
            for game in self.games.values():
                try:
                    game.process.wait(5)
                except subprocess.TimeoutExpired:
                    pass
        for game in self.games.values():
            game.stop()
        self.games = {}


def begin(engine: str, project: Path, *, players: int = 0, server: bool = False, ping: float | None = None, jitter: float | None = None, loss: float | None = None, **options: Any) -> Session | Players:
    """One game, or several that play together."""
    if players:
        if options.pop("sound", False):
            raise Stop("usage", "--sound listens to one game, not to several players.", "Leave out --players.", 2)
        return Players(engine, project, players=players, server=server, ping=ping, jitter=jitter, loss=loss, **options)
    if server or any(value is not None for value in (ping, jitter, loss)):
        raise Stop("usage", "A server, ping, jitter and loss are for several players.", "Pass --players 2 as well.", 2)
    return Session(engine, project, **options)
