"""Measures Bouldercat Engine on this computer, most important first.

    python measure.py <repo> <engine> <new folder for results> [minutes=35] [quick] [only=name,name] [godot=<official Godot>]

Needs the engine of `setup` too, to import the projects. Writes only in the results folder, and after every run, so it can be
stopped at any time. Nothing new is started when it wouldn't be ready within `minutes`."""
import json
import os
import shutil
import statistics
import subprocess
import sys
import time
from pathlib import Path

words = dict(a.split("=", 1) for a in sys.argv[4:] if "=" in a)
quick = "quick" in sys.argv
repo, exe, out = (Path(p).resolve() for p in sys.argv[1:4])
only = words["only"].split(",") if "only" in words else []
end = time.monotonic() + float(words.get("minutes", 1000)) * 60
SIZE = "320x180" if quick else "2560x1440"
SECONDS, WARMUP, ROUNDS = ("1", "1", 1) if quick else ("6", "3", 3)

out.mkdir(parents=True)
PROJECTS = {"scene": repo / "tests" / "measure" / "scene", "hidden": repo / "tests" / "projects" / "hidden", "racing": repo / "templates" / "racing"}
for name, source in PROJECTS.items():
    folder = out / name
    shutil.copytree(source, folder, ignore=shutil.ignore_patterns(".godot", ".bouldercat"))
    if not (folder / "addons").exists():
        shutil.copytree(repo / "addons", folder / "addons")
    shutil.copy(repo / "tests" / "measure" / "tour.gd", folder)
    settings = (folder / "project.godot").read_text(encoding="utf-8")
    line = 'Tour="*res://tour.gd"\n'
    settings = settings.replace("[autoload]\n", "[autoload]\n\n" + line, 1) if "[autoload]" in settings else settings + "\n[autoload]\n\n" + line
    (folder / "project.godot").write_text(settings, encoding="utf-8")
    subprocess.run([sys.executable, str(repo / "bouldercat"), "check", str(folder)], check=not quick, stdout=subprocess.DEVNULL)

features = json.loads((repo / "engine" / "features.json").read_text(encoding="utf-8"))["features"]
OFF = {f"BOULDERCAT_{f['name'].upper()}": "0" for f in features if f["default"] and not f["name"].startswith(("dlss", "dlaa", "framegen", "reflex", "nvidia", "fsr", "xess", "quit_wait", "help_wait"))}
NONE = {"BOULDERCAT_DLSS": "0"}  # Without anything of NVIDIA.
rows = []


def left():
    return end - time.monotonic()


def bench(name, number, env, project="scene", adapt=False, seconds=SECONDS, engine=exe):
    note = out / f"{name}_{number}"
    command = [sys.executable, str(repo / "bouldercat"), "bench", str(out / project), "--engine", str(engine), "--seconds", seconds, "--warmup", WARMUP, "--size", SIZE, "--output", f"{note}_bench.json", "--timeout", "60"] + (["--adapt"] if adapt else [])
    began = time.monotonic()
    done = subprocess.run(command, capture_output=True, text=True, encoding="utf-8", errors="replace", env={**os.environ, **env, "NOTE": str(note)})
    try:
        answer = json.loads(done.stdout)
    except ValueError:
        answer = {"ok": False, "problems": [{"message": done.stdout[-1500:] + done.stderr[-1500:]}]}
    data = answer.get("data", {})
    rows.append({"name": name, "round": number, "ok": answer.get("ok"), "took": round(time.monotonic() - began, 1), "problems": [p.get("message", "")[:600] for p in answer.get("problems", [])][:6], **data})
    m = data.get("measured") or {}
    print(f"{name:16} {number}  {m.get('fps')} fps  low {m.get('fps_1_percent_low')}  median {m.get('frame_ms_median')} ms  gpu {m.get('gpu_ms_median')}  cpu {m.get('cpu_ms_median')}  {data.get('limited_by')}  took {rows[-1]['took']} s  {rows[-1]['problems'] or ''}", flush=True)
    (out / "bench.json").write_text(json.dumps(rows, indent=1), encoding="utf-8")


def turns(*sides):
    """Every side once per round, the other way around in every second round. Round 0 builds shaders and doesn't count."""
    sides = [s for s in sides if not only or s["name"] in only]
    longest = 0.0
    for number in range(ROUNDS + 1):
        for side in (sides if number % 2 else sides[::-1]):
            if left() < max(longest, 15):
                print(f"{side['name']} {number}: no time left", flush=True)
                return
            began = time.monotonic()
            bench(number=number, **side)
            longest = max(longest, time.monotonic() - began)


def tour(name, steps, project="scene", settle=1.0, seconds=4.0, rounds=3, env=None):
    if only and name not in only:
        return
    if quick:
        settle, seconds, rounds = 0.5, 1.0, 1
    needs = len(steps) * ((settle + seconds) * rounds + settle + 1) + 15
    if left() < needs * 0.6:
        print(f"{name}: no time left", flush=True)
        return
    job = out / f"{name}_job.json"
    job.write_text(json.dumps({"out": (out / name).as_posix(), "settle": settle, "seconds": seconds, "rounds": rounds, "steps": steps}), encoding="utf-8")
    user = out / "user"
    user.mkdir(exist_ok=True)
    command = [str(exe), "--path", str(out / project), "--resolution", SIZE, "--windowed", "--disable-vsync", "--audio-driver", "Dummy"]
    log = out / f"{name}.log"
    with log.open("w", encoding="utf-8") as output:
        game = subprocess.Popen(command, stdout=output, stderr=subprocess.STDOUT, env={**os.environ, **(env or {}), "APPDATA": str(user), "BOULDERCAT_ADAPT": "0", "TOUR": job.as_posix()})
        try:
            game.wait(1000 if quick else min(needs * 2 + 30, max(left(), 20)))
            ended = f"exit code {game.returncode}"
        except subprocess.TimeoutExpired:
            game.kill()
            game.wait()
            ended = "stopped: out of time"
    found = out / f"{name}.json"
    print(f"\n{name}: {ended}", flush=True)
    if found.is_file():
        table(json.loads(found.read_text(encoding="utf-8"))["rows"])


def table(measured):
    for name in dict.fromkeys(r["name"] for r in measured):
        runs = [r for r in measured if r["name"] == name and r["round"] > 0]
        if runs:
            fps = [r["fps"] for r in runs]
            print(f"  {name:16} {statistics.median(fps):8.1f} fps ({min(fps):.1f} to {max(fps):.1f})  gpu {statistics.median(r['gpu_ms'] for r in runs):.3f} ms  p99 {max(r['frame_ms_p99'] for r in runs):.2f} ms  shown {runs[-1].get('fps_shown')}  dlss {runs[-1].get('dlss')} at {runs[-1].get('dlss_scale')}  extra {runs[-1].get('framegen')}  {runs[-1]['triangles'] / 1e6:.1f} M triangles  extra frames: {runs[-1].get('framegen_reason')}", flush=True)


# 1. The same heavy picture at native resolution and with DLSS. Effects of the kind of Lumen are on, and the pixels cost much.
heavy = {"ssao": True, "ssil": True, "sdfgi": True, "fog": True, "weight": 4000}
tour("dlss", [{"name": "native", **heavy}, {"name": "dlaa", **heavy, "dlss": 1}, {"name": "quality", **heavy, "dlss": 2}, {"name": "balanced", **heavy, "dlss": 3}, {"name": "performance", **heavy, "dlss": 4}, {"name": "fsr2_quality", **heavy, "scaling": 2, "scale": 0.667}])
# 2. Extra frames, in a run of its own: changing the number makes a new swap chain. The window has to be in front.
tour("extra_frames", [{"name": "none", **heavy, "dlss": 2, "framegen": 0}, {"name": "one", **heavy, "dlss": 2, "framegen": 1}, {"name": "three", **heavy, "dlss": 2, "framegen": 3}], settle=2.0)
# 2b. Pictures only: which model or effect draws thin lines in the Quality mode. Models: 11 is K, 12 is L, 13 is M.
tour("lines", [{"name": "plain", "dlss": 2}, {"name": "ssao", "dlss": 2, "ssao": True}, {"name": "ssil", "dlss": 2, "ssil": True}, {"name": "sdfgi", "dlss": 2, "sdfgi": True}, {"name": "fog", "dlss": 2, "fog": True}] + [{"name": f"quality_{n}", **heavy, "weight": 0, "dlss": 2, "model": m} for n, m in (("k", 11), ("l", 12), ("m", 13))] + [{"name": f"performance_{n}", **heavy, "weight": 0, "dlss": 4, "model": m} for n, m in (("k", 11), ("m", 13))], settle=1.5, rounds=0, env=NONE)
# 3. All switches of the engine off and on, and the official Godot when it is given.
sides = [{"name": "forest_off", "env": {**NONE, **OFF}}, {"name": "forest_on", "env": NONE}]
if "godot" in words:
    sides.append({"name": "forest_godot", "env": NONE, "engine": Path(words["godot"]).resolve()})
turns(*sides)
# 4. What each effect costs by itself.
tour("effects", [{"name": "plain"}, {"name": "sdfgi", "sdfgi": True}, {"name": "ssil", "ssil": True}, {"name": "ssao", "ssao": True}, {"name": "ssr", "ssr": True}, {"name": "fog", "fog": True}, {"name": "taa", "taa": True}, {"name": "msaa4", "msaa": 2}], settle=1.5, seconds=3.0, env=NONE)
# 4b. The same three effects from the picture and from rays. Pictures too, because rays should look better.
tour("rays", [{"name": f"{n}_{side}", **which, "rays": side == "rays"} for n, which in (("ssao", {"ssao": True}), ("ssil", {"ssil": True}), ("ssr", {"ssr": True}), ("all", {"ssao": True, "ssil": True, "ssr": True})) for side in ("screen", "rays")], settle=2.0, seconds=3.0, env={**NONE, "BOULDERCAT_RAYS": "1"})
# 5. Skipping what is hidden: the part of Nanite that is there.
turns({"name": "hidden_off", "env": {**NONE, **OFF}, "project": "hidden"}, {"name": "hidden_on", "env": NONE, "project": "hidden"})
# 6. How many triangles the card can take, to know what clusters as in Nanite would gain.
tour("triangles", [{"name": "none", "spheres": 0}] + [{"name": f"{n * 40 // 1000}_million", "spheres": n} for n in ((1, 2) if quick else (100, 500, 1250, 2500))], seconds=2.0, env=NONE)
# 6b. The same spheres whole, in clusters, and in clusters that also get coarser. These switches need a start each.
for name, env in (("whole", {"BOULDERCAT_CLUSTERS": "0"}), ("clusters", {"BOULDERCAT_CLUSTERS": "1", "BOULDERCAT_CLUSTER_DETAIL": "0"}), ("cluster_detail", {"BOULDERCAT_CLUSTERS": "1", "BOULDERCAT_CLUSTER_DETAIL": "1"})):
    tour(name, [{"name": name, "spheres": 1 if quick else 500}], settle=3.0, env={**NONE, **env})
# 7. The visual styles, on the starting line of the racing template.
tour("looks", [{"name": n, "style": i} for i, n in ((0, "none"), (1, "film"), (3, "toon"), (4, "comic"), (6, "paint"), (7, "pixel"))], project="racing", seconds=2.0, env=NONE)
# 8. Adapting, with more to do than fits in a frame of a 240 Hz screen.
turns({"name": "adapt_no", "env": {**NONE, "HEAVY": "1", "TARGET": "240"}}, {"name": "adapt_yes", "env": {**NONE, "HEAVY": "1", "TARGET": "240"}, "adapt": True, "seconds": "2" if quick else "12"})

print()
for name in dict.fromkeys(r["name"] for r in rows):
    values = [r["measured"]["fps"] for r in rows if r["name"] == name and r["round"] > 0 and r.get("measured")]
    if values:
        print(f"{name:16} median {statistics.median(values):.1f} fps, range {min(values):.1f} to {max(values):.1f}")
