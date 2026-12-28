"""Trains a small network to play a game, with nothing but Python.

The method is the cross-entropy method: try a group of networks, keep the best, and search on around those. It is simple,
it runs on any processor, and it does well for up to a few hundred weights. For larger networks use Env with a library
such as Stable-Baselines3 or CleanRL. The result is a JSON file that addons/bouldercat/mlp.gd plays inside the game.
"""

from __future__ import annotations

import json
import math
import multiprocessing
import random
import time
from multiprocessing.connection import Connection, wait
from pathlib import Path
from typing import Any, Sequence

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


def attempt(env: Env, network: list[dict[str, Any]], seed: int) -> float:
    observation, _ = env.reset(seed)
    total = 0.0
    while True:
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
            pipe.send(sum(attempt(env, network, s) for s in seeds) / len(seeds))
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

    def score(self, networks: list[list[dict[str, Any]]], seeds: list[int]) -> list[float]:
        scores = [0.0] * len(networks)
        todo = list(enumerate(networks))[::-1]
        busy: dict[Connection, int] = {}
        for pipe in self.pipes:
            self._next(pipe, todo, busy, seeds)
        while busy:
            for pipe in wait(list(busy)):
                try:
                    answer = pipe.recv()
                except (EOFError, OSError):
                    raise Stop("worker_stopped", "A game that was learning stopped.", "Out of memory? Try fewer --workers.", 1) from None
                if isinstance(answer, tuple):
                    raise Stop(*answer)
                scores[busy.pop(pipe)] = answer
                self._next(pipe, todo, busy, seeds)
        return scores

    @staticmethod
    def _next(pipe: Connection, todo: list[tuple[int, Any]], busy: dict[Connection, int], seeds: list[int]) -> None:
        if todo:
            number, network = todo.pop()
            busy[pipe] = number
            try:
                pipe.send((network, seeds))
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


def train(result: Result, engine_path: str | None, project: str, *, axes: list[str], observe: list[str], hidden: list[int], population: int, generations: int, episodes: int, goal: float, frames: int, max_steps: int, workers: int, seed: int, scene: str, output: str, timeout: float) -> None:
    if not axes:
        raise Stop("usage", "Name what the network controls with --axes.", "For example --axes move_left:move_right,jump", 2)
    path = Path(output).expanduser().resolve() if output else Path(project).expanduser().resolve() / "policy.json"
    path.parent.mkdir(parents=True, exist_ok=True)  # Now, and not after all the work is done.
    chance = random.Random(seed)
    began = time.monotonic()
    options: dict[str, Any] = {"project": project, "axes": axes, "observe": observe, "frames": frames, "max_steps": max_steps, "engine_path": engine_path, "scene": scene, "timeout": timeout}
    first = Env(**options)  # Finds what is wrong with the game before the others start.
    crew = None
    try:
        inputs = len(first.reset(seed)[0])
        sizes = [inputs, *hidden, len(axes)]
        count = sum((a + 1) * b for a, b in zip(sizes, sizes[1:]))
        middle, spread = [0.0] * count, [1.0] * count
        history: list[dict[str, float]] = []
        workers = min(workers if workers > 0 else usable_cores(), population)
        crew = Crew(workers, options)
        for generation in range(generations):
            candidates = [[chance.gauss(m, s) for m, s in zip(middle, spread)] for _ in range(population)]
            seeds = [chance.randrange(1 << 30) for _ in range(episodes)]
            scores = crew.score([layers(c, sizes) for c in candidates], seeds)
            best = sorted(range(population), key=lambda i: -scores[i])[:max(2, population // 5)]
            middle = [sum(candidates[i][w] for i in best) / len(best) for w in range(count)]
            # The extra bit of spread keeps the search from standing still too early.
            extra = 0.3 * (1.0 - generation / generations)
            spread = [math.sqrt(sum((candidates[i][w] - middle[w]) ** 2 for i in best) / len(best)) + extra for w in range(count)]
            history.append({"mean": round(sum(scores) / population, 3), "best": round(max(scores), 3)})
            log(f"generation {generation + 1}: mean {history[-1]['mean']}, best {history[-1]['best']}")
            if goal and history[-1]["mean"] >= goal:
                break
        # Starts that were not used for training, for the middle of the search.
        trials = 20
        final = [attempt(first, layers(middle, sizes), (1 << 30) + i) for i in range(trials)]
    finally:
        if crew:
            crew.close()
        first.close()
    network = [{"weights": [[round(w, 6) for w in row] for row in layer["weights"]], "bias": [round(b, 6) for b in layer["bias"]]} for layer in layers(middle, sizes)]
    path.write_text(json.dumps({"activation": "tanh", "inputs": observe, "outputs": axes, "frames": frames, "layers": network}), encoding="utf-8")
    result.data.update({"policy": str(path), "sizes": sizes, "weights": count, "generations": len(history), "history": history, "trial_scores": {"attempts": trials, "mean": round(sum(final) / trials, 3), "worst": round(min(final), 3)}, "workers": workers, "seconds": round(time.monotonic() - began, 1)})
    if not (Path(project) / "addons" / "bouldercat" / "mlp.gd").is_file():
        result.next.append(f'Copy "{REPO / "addons" / "bouldercat"}" to addons/ in the game, and use the network as in docs/neural-networks.md.')
    if goal and sum(final) / trials < goal:
        result.problem("goal_not_reached", f"The mean of {trials} new attempts is {sum(final) / trials:.1f}, the goal was {goal:g}.", severity="warning", hint="Try more --generations or --population, or a reward that comes earlier. With few numbers to see, --hidden \"\" often learns faster.")
