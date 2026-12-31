"""A game as an environment to learn in: reset() and step(), with the same meaning as in Gymnasium. Needs no packages.

    import sys; sys.path.insert(0, "tools")
    from bouldercat.env import Env

    env = Env("my_game", axes=["move_left:move_right"], observe=["x", "speed", "angle", "spin"])
    observation, info = env.reset(seed=1)
    observation, reward, terminated, truncated, info = env.step([0.5])

The game needs a node in the group "agent" with agent_state(), agent_reward(), agent_done() and agent_reset(seed).
"""

from __future__ import annotations

from typing import Any, Sequence

from .csharp import engine_for
from .project import Session, locate
from .result import Stop


def flat(value: Any) -> list[float]:
    """Numbers, booleans, vectors and lists of those as one list."""
    if isinstance(value, bool) or isinstance(value, (int, float)):
        return [float(value)]
    if isinstance(value, list):
        return [number for item in value for number in flat(item)]
    raise Stop("state_not_numbers", f"Can't learn from {value!r}: agent_state() must hold numbers, booleans or vectors.", "Name the usable ones with observe.", 2)


class Env:
    def __init__(self, project: str, axes: Sequence[str], observe: Sequence[str] = (), *, frames: int = 1, max_steps: int = 0, engine_path: str | None = None, image: bool = False, **options: Any):
        """axes: one entry per output of the network. "left:right" is an axis from -1 to 1, "jump" is pressed above 0.
        observe: names from agent_state(), in this order. Empty: all of them.
        frames: how many frames of 1/60 s one step takes. max_steps: truncate after this many steps (0: never)."""
        self.axes = [a.split(":") for a in axes]
        self.observe, self.frames, self.max_steps, self.image = list(observe), frames, max_steps, image
        self.steps = 0
        folder = locate(project)
        self.session = Session(engine_for(engine_path, folder), folder, window=image, environment={"BOULDERCAT_TRAINING": "1"}, **options)
        try:
            self._look(self.session.first)
        except Stop:
            self.close()
            raise

    def _look(self, answer: dict[str, Any]) -> list[float]:
        for problem in answer.get("problems", []):
            if problem["severity"] == "error":
                raise Stop(problem["code"], problem["message"], problem.get("hint", ""), 1)
        if answer["event"] != "observation":
            raise Stop("game_ended", answer.get("message", "The game stopped."), "./bouldercat run shows why.", 1)
        state = answer["state"]
        if not state:
            raise Stop("no_agent", "The game has nothing to learn from.", "Give a node agent_state(), agent_reward(), agent_done() and agent_reset(seed), and add it to the group 'agent'. See docs/playing.md.", 2)
        missing = [n for n in self.observe if n not in state]
        if missing:
            raise Stop("state_unknown", f"agent_state() has no {', '.join(missing)}.", f"It has: {', '.join(state)}.", 2)
        return flat([state[n] for n in self.observe or state])

    def reset(self, seed: int = 1) -> tuple[list[float], dict[str, Any]]:
        self.steps = 0
        answer = self.session.ask({"cmd": "reset", "seed": seed, "nodes": False, "image": self.image})
        return self._look(answer), answer

    def step(self, action: Sequence[float]) -> tuple[list[float], float, bool, bool, dict[str, Any]]:
        held: dict[str, float] = {}
        for names, value in zip(self.axes, action, strict=True):
            value = max(-1.0, min(1.0, float(value)))
            if len(names) == 1:
                held[names[0]] = 1.0 if value > 0 else 0.0
            else:
                held[names[0]], held[names[1]] = max(0.0, -value), max(0.0, value)
        answer = self.session.ask({"frames": self.frames, "actions": held, "nodes": False, "image": self.image})
        observation = self._look(answer)
        self.steps += 1
        return observation, float(answer.get("reward", 0.0)), bool(answer["done"]), bool(self.max_steps and self.steps >= self.max_steps), answer

    def close(self) -> None:
        self.session.close()
