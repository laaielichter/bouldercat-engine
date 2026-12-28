"""Measures Bouldercat Engine on this computer. python measure.py <repo> <exe> <new folder for results> [quick] [only=name,name]
Needs the engine of `setup` too, to import the projects. Writes only in the results folder."""
import json
import os
import shutil
import statistics
import subprocess
import sys
from pathlib import Path

repo, exe, out = (Path(p).resolve() for p in sys.argv[1:4])
quick = "quick" in sys.argv
out.mkdir(parents=True)
scene, hidden = out / "scene", out / "hidden"
shutil.copytree(repo / "tests" / "measure" / "scene", scene)
shutil.copytree(repo / "addons", scene / "addons")
shutil.copytree(repo / "tests" / "projects" / "hidden", hidden)
for project in (scene, hidden):
    subprocess.run([sys.executable, str(repo / "bouldercat"), "check", str(project)], check=True, stdout=subprocess.DEVNULL)
features = json.loads((repo / "engine" / "features.json").read_text(encoding="utf-8"))["features"]
OFF = {f"BOULDERCAT_{f['name'].upper()}": "0" for f in features if f["default"] and not f["name"].startswith(("dlss", "dlaa", "framegen", "reflex", "nvidia", "fsr", "xess", "quit_wait", "help_wait"))}
SIZE = "640x360" if quick else "2560x1440"
SECONDS, WARMUP, ROUNDS = ("1", "1", 1) if quick else ("8", "4", 3)


def bench(name, number, env, project=scene, adapt=False, size=SIZE, seconds=SECONDS):
    note = out / f"{name}_{number}"
    command = [sys.executable, str(repo / "bouldercat"), "bench", str(project), "--engine", str(exe), "--seconds", seconds, "--warmup", WARMUP, "--size", size, "--output", f"{note}_bench.json", "--timeout", "400"] + (["--adapt"] if adapt else [])
    done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", env={**os.environ, **env, "NOTE": str(note)})
    try:
        answer = json.loads(done.stdout)
    except ValueError:
        answer = {"ok": False, "problems": [{"message": done.stdout[-1500:] + done.stderr[-1500:]}]}
    data = answer.get("data", {})
    extra = Path(f"{note}.json")
    row = {"name": name, "round": number, "ok": answer.get("ok"), "problems": [p.get("message", "")[:600] for p in answer.get("problems", [])][:6], **data, "note": json.loads(extra.read_text(encoding="utf-8")) if extra.is_file() else None}
    m = data.get("measured") or {}
    print(f"{name:22} {number}  {m.get('fps')} fps  low {m.get('fps_1_percent_low')}  median {m.get('frame_ms_median')} ms  p99 {m.get('frame_ms_p99')}  gpu {m.get('gpu_ms_median')}  cpu {m.get('cpu_ms_median')}  {data.get('limited_by')}  {row['problems'] or ''}", flush=True)
    return row


# In turns: every side once per round, and the order turned around in every second round. Round 0 builds shaders and doesn't count.
def turns(sides):
    sides = [s for s in sides if not only or s["name"] in only]
    for number in range(0, ROUNDS + 1):
        for side in (sides if number % 2 else sides[::-1]):
            rows.append(bench(number=number, **side))
            (out / "all.json").write_text(json.dumps(rows, indent=1), encoding="utf-8")


rows = []
only = next((a[5:].split(",") for a in sys.argv if a.startswith("only=")), [])
none = {"BOULDERCAT_DLSS": "0"}  # Without anything of NVIDIA.
turns([{"name": "forest_off", "env": {**none, **OFF}}, {"name": "forest_on", "env": none}])
turns([{"name": "hidden_off", "env": {**none, **OFF}, "project": hidden}, {"name": "hidden_on", "env": none, "project": hidden}])
heavy = {"HEAVY": "1"}
turns([{"name": "heavy_" + name, "env": {**heavy, "DLSS": mode, "FRAMEGEN": frames}} for name, mode, frames in (("native", "0", "0"), ("dlaa", "1", "0"), ("quality", "2", "0"), ("performance", "4", "0"), ("quality_fg", "2", "1"))])
turns([{"name": "adapt_no", "env": {**heavy, **none, "TARGET": "240"}}, {"name": "adapt_yes", "env": {**heavy, **none, "TARGET": "240"}, "adapt": True, "seconds": "2" if quick else "15"}])

print()
for name in dict.fromkeys(r["name"] for r in rows):
    values = [r["measured"]["fps"] for r in rows if r["name"] == name and r["round"] > 0 and r.get("measured")]
    if values:
        print(f"{name:22} median {statistics.median(values):.1f} fps, range {min(values):.1f} to {max(values):.1f}")
