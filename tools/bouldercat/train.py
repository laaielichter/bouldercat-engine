"""Trains a small network to play a game, with nothing but Python.

The method is the cross-entropy method: try a group of networks, keep the best, and search on around those. It is simple,
it runs on any processor, and it does well for up to a few hundred weights. For larger networks use Env with a library
such as Stable-Baselines3 or CleanRL. The result is a JSON file that addons/bouldercat/mlp.gd plays inside the game.
"""

from __future__ import annotations

import json
import math
import multiprocessing
import os
import random
import time
from multiprocessing.connection import Connection, wait
from pathlib import Path
from typing import Any, Callable, Sequence

from .engine import log
from .env import Env
from .result import REPO, Result, Stop, usable_cores


def layers(weights: Sequence[float], sizes: Sequence[int]) -> list[dict[str, Any]]:
    """The flat list of weights as the layers in the JSON file."""
    found, at = [], 0
    for inputs, outputs in zip(sizes, sizes[1:]):
        rows = [list(weights[at + r * inputs:at + (r + 1) * inputs]) for r in range(outputs)]
        at += inputs * outputs
        found.append({"weights": rows, "bias": list(weights[at:at + outputs])})
        at += outputs
    return found


def compute(network: list[dict[str, Any]], values: Sequence[float]) -> list[float]:
    """The same sum as BcMlp.run() in the game."""
    for number, layer in enumerate(network):
        values = [sum(w * v for w, v in zip(row, values)) + b for row, b in zip(layer["weights"], layer["bias"])]
        if number < len(network) - 1:
            values = [math.tanh(v) for v in values]
    return list(values)


def attempt(env: Env, network: list[dict[str, Any]], seed: int, stopped: Callable[[], bool]) -> float:
    observation, _ = env.reset(seed)
    total = 0.0
    while True:
        if stopped():
            raise EOFError
        observation, reward, terminated, truncated, _ = env.step(compute(network, observation))
        total += reward
        if terminated or truncated:
            return total


def _work(pipe: Connection, options: dict[str, Any]) -> None:
    """A process of its own with one game. Threads would take turns, because Python runs one of them at a time."""
    env = None
    try:
        env = Env(**options)
        while (task := pipe.recv()) is not None:
            network, seeds = task
            # Nothing is sent to a game that is busy, except that it has to stop.
            pipe.send(sum(attempt(env, network, s, pipe.poll) for s in seeds) / len(seeds))
    except Stop as stop:
        pipe.send((stop.code, stop.message, stop.hint, stop.exit_code))
    except (EOFError, OSError, KeyboardInterrupt):
        pass  # The program that asked has ended.
    finally:
        if env:
            env.close()


class Crew:
    """Several games next to each other. Whoever is done gets the next network."""

    def __init__(self, count: int, options: dict[str, Any]):
        context = multiprocessing.get_context("spawn")  # The same on every system, and safe next to threads.
        self.pipes: list[Connection] = []
        self.processes = []
        for _ in range(count):
            ours, theirs = context.Pipe()
            process = context.Process(target=_work, args=(theirs, options))
            process.start()
            theirs.close()
            self.pipes.append(ours)
            self.processes.append(process)

    def score(self, tasks: list[tuple[list[dict[str, Any]], list[int]]], until: float = math.inf) -> list[float] | None:
        """The mean of each network over its seeds. None when it is not done at that moment; then only close() is left."""
        scores = [0.0] * len(tasks)
        todo = list(enumerate(tasks))[::-1]
        busy: dict[Connection, int] = {}
        for pipe in self.pipes:
            self._next(pipe, todo, busy)
        while busy:
            left = until - time.monotonic()
            if left <= 0:
                return None
            for pipe in wait(list(busy), None if left == math.inf else left):
                try:
                    answer = pipe.recv()
                except (EOFError, OSError):
                    raise Stop("worker_stopped", "A game that was learning stopped.", "Out of memory? Try fewer --workers.", 1) from None
                if isinstance(answer, tuple):
                    raise Stop(*answer)
                scores[busy.pop(pipe)] = answer
                self._next(pipe, todo, busy)
        return scores

    @staticmethod
    def _next(pipe: Connection, todo: list[tuple[int, Any]], busy: dict[Connection, int]) -> None:
        if todo:
            number, task = todo.pop()
            busy[pipe] = number
            try:
                pipe.send(task)
            except OSError:
                pass  # It has stopped; reading tells why.

    def close(self) -> None:
        for pipe in self.pipes:
            try:
                pipe.send(None)
            except OSError:
                pass
        for pipe, process in zip(self.pipes, self.processes):
            process.join(15)
            if process.is_alive():
                process.terminate()
            pipe.close()


class Policy:
    """The file with the network. It also holds where the search is, so that learning can go on from it."""

    def __init__(self, path: Path, about: dict[str, Any]):
        self.path, self.about = path, about
        self.middle: list[float] = []
        self.spread: list[float] = []
        self.generations = 0
        self.before: Path | None = None  # Where an earlier network went. It can be hours of learning.

    def begin(self, sizes: list[int]) -> None:
        count = sum((a + 1) * b for a, b in zip(sizes, sizes[1:]))
        self.sizes, self.middle, self.spread = sizes, [0.0] * count, [1.0] * count

    def read(self, sizes: list[int]) -> None:
        try:
            there = json.loads(self.path.read_text(encoding="utf-8"))
            learned = there["learned"]
            middle = [float(w) for layer in there["layers"] for row, bias in ((layer["weights"], layer["bias"]),) for w in (*(w for r in row for w in r), *bias)]
            spread, generations = [float(s) for s in learned["spread"]], int(learned["generations"])
        except FileNotFoundError:
            raise Stop("nothing_to_continue", f"There is no {self.path}.", "Leave out --continue to begin anew.", 2) from None
        except (OSError, ValueError, KeyError, TypeError):
            raise Stop("nothing_to_continue", f"{self.path} does not tell where the learning was.", "Only a file that train wrote can go on. Leave out --continue to begin anew.", 2) from None
        now = {**self.about, "sizes": sizes}
        before = {**{k: there.get(k) for k in self.about}, "sizes": learned.get("sizes")}
        if other := [k for k in now if now[k] != before[k]]:
            names = {"inputs": "--observe", "outputs": "--axes", "sizes": "--hidden or agent_state()"}
            raise Stop("policy_differs", "; ".join(f"{names.get(k, '--' + k)}: {before[k]} in the file, {now[k]} now" for k in other) + ".", "Learning can only go on with the same network. Use the same options, or leave out --continue to begin anew.", 2)
        self.begin(sizes)
        if len(middle) != len(self.middle) or len(spread) != len(self.spread) or not all(map(math.isfinite, (*middle, *spread))):
            raise Stop("nothing_to_continue", f"The weights in {self.path} don't fit together.", "Leave out --continue to begin anew.", 2)
        self.middle, self.spread, self.generations = middle, spread, generations

    def write(self) -> None:
        """In two steps, so that there is a whole file at every moment."""
        network = [{"weights": [[round(w, 6) for w in row] for row in layer["weights"]], "bias": [round(b, 6) for b in layer["bias"]]} for layer in layers(self.middle, self.sizes)]
        learned = {"generations": self.generations, "sizes": self.sizes, "spread": [round(s, 6) for s in self.spread]}
        half = self.path.with_name(f"{self.path.name}.{os.getpid()}")
        half.write_text(json.dumps({"activation": "tanh", **self.about, "layers": network, "learned": learned}), encoding="utf-8")
        if self.generations == 1 and self.path.is_file():
            self.before = self.path.with_name(f"{self.path.stem}.before{self.path.suffix}")
            os.replace(self.path, self.before)
        os.replace(half, self.path)


def train(result: Result, engine_path: str | None, project: str, *, axes: list[str], observe: list[str], hidden: list[int], population: int, generations: int, episodes: int, goal: float, frames: int, max_steps: int, workers: int, seed: int, scene: str, output: str, timeout: float, go_on: bool = False, limit: float = 0.0) -> None:
    if not axes:
        raise Stop("usage", "Name what the network controls with --axes.", "For example --axes move_left:move_right,jump", 2)
    path = Path(output).expanduser().resolve() if output else Path(project).expanduser().resolve() / "policy.json"
    path.parent.mkdir(parents=True, exist_ok=True)  # Now, and not after all the work is done.
    policy = Policy(path, {"inputs": observe, "outputs": axes, "frames": frames})
    began = time.monotonic()
    until = began + limit if limit > 0 else math.inf
    options: dict[str, Any] = {"project": project, "axes": axes, "observe": observe, "frames": frames, "max_steps": max_steps, "engine_path": engine_path, "scene": scene, "timeout": timeout}
    first = Env(**options)  # Finds what is wrong with the game before the others start.
    try:
        sizes = [len(first.reset(seed)[0]), *hidden, len(axes)]
    finally:
        first.close()
    if go_on:
        policy.read(sizes)
    else:
        policy.begin(sizes)
    count, done = len(policy.middle), policy.generations
    chance = random.Random(f"{seed} {done}" if done else seed)  # Going on must not try the same steps again.
    history: list[dict[str, float]] = []
    trials = 20
    final: list[float] | None = None
    ended = "generations"
    workers = min(workers if workers > 0 else usable_cores(), population)
    crew = Crew(workers, options)
    try:
        for generation in range(done, done + generations):
            candidates = [[chance.gauss(m, s) for m, s in zip(policy.middle, policy.spread)] for _ in range(population)]
            seeds = [chance.randrange(1 << 30) for _ in range(episodes)]
            scores = crew.score([(layers(c, sizes), seeds) for c in candidates], until)
            if scores is None:
                ended = "limit"
                break
            best = sorted(range(population), key=lambda i: -scores[i])[:max(2, population // 5)]
            policy.middle = middle = [sum(candidates[i][w] for i in best) / len(best) for w in range(count)]
            # The extra bit of spread keeps the search from standing still too early.
            extra = 0.3 * (1.0 - generation / (done + generations))
            policy.spread = [math.sqrt(sum((candidates[i][w] - middle[w]) ** 2 for i in best) / len(best)) + extra for w in range(count)]
            policy.generations = generation + 1
            policy.write()
            history.append({"mean": round(sum(scores) / population, 3), "best": round(max(scores), 3)})
            log(f"generation {generation + 1}: mean {history[-1]['mean']}, best {history[-1]['best']}")
            if goal and history[-1]["mean"] >= goal:
                ended = "goal"
                break
        if ended != "limit":
            # Starts that were not used for training, for the middle of the search.
            final = crew.score([(layers(policy.middle, sizes), [(1 << 30) + i]) for i in range(trials)], until)
    except KeyboardInterrupt:
        ended = "interrupted"
    except Stop as stop:
        if policy.generations:
            stop.hint = f"{stop.hint} What was learned until generation {policy.generations} is in {path}: the same command with --continue goes on from there.".strip()
        raise
    finally:
        crew.close()
    result.data.update({"policy": str(path) if policy.generations else None, "sizes": sizes, "weights": count, "generations": len(history), "generations_in_all": policy.generations, "ended_by": ended, "history": history, "workers": workers, "seconds": round(time.monotonic() - began, 1)})
    if policy.before:
        result.data["before"] = str(policy.before)
    if final:
        result.data["trial_scores"] = {"attempts": trials, "mean": round(sum(final) / trials, 3), "worst": round(min(final), 3)}
    if not policy.generations:
        result.problem("nothing_learned", "It was stopped before the first generation was done.", hint="Give it more time, or a smaller --population, fewer --episodes or fewer --max-steps.")
        return
    if ended in ("limit", "interrupted"):
        result.next.append("The same command with --continue goes on where this stopped.")
    if not (Path(project) / "addons" / "bouldercat" / "mlp.gd").is_file():
        result.next.append(f'Copy "{REPO / "addons" / "bouldercat"}" to addons/ in the game, and use the network as in docs/neural-networks.md.')
    if goal and final and sum(final) / trials < goal:
        result.problem("goal_not_reached", f"The mean of {trials} new attempts is {sum(final) / trials:.1f}, the goal was {goal:g}.", severity="warning", hint="Go on with --continue, try a larger --population, or a reward that comes earlier. With few numbers to see, --hidden \"\" often learns faster.")
