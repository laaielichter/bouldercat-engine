"""Plays the game through "play": looks at the state, decides, sends a step. From the main folder:

python3 examples/downhill/agent.py            # or with a folder, to keep a picture of every step
"""
import json
import shutil
import subprocess
import sys
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
pictures = Path(sys.argv[1]) if len(sys.argv) > 1 else None
command = [sys.executable, str(REPO / "bouldercat"), "play", str(Path(__file__).parent), "--stdio"]
game = subprocess.Popen(command + (["--window"] if pictures else []), stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True)
seen = json.loads(game.stdout.readline())
steps, heavy = 0, True
while not seen["done"] and steps < 1500:
    step = {"frames": 4, "actions": ["dive"] if heavy else [], "nodes": False, "image": bool(pictures)}
    game.stdin.write(json.dumps(step) + "\n")
    game.stdin.flush()
    seen = json.loads(game.stdout.readline())
    if pictures:
        pictures.mkdir(parents=True, exist_ok=True)
        shutil.copy(seen["image"]["path"], pictures / f"{steps:04}.png")
    # The whole strategy: heavy on the way down, light on the way up.
    state = seen["state"]
    heavy = state["slope"] > 0 if state["on_ground"] else state["slope_ahead"] > 0.1
    steps += 1
game.communicate('{"cmd": "quit"}\n')
print(json.dumps(seen["state"]))
