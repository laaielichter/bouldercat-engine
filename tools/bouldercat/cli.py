"""The command line. Every command prints one JSON object (schemas/result.schema.json), or text for people with --text."""

from __future__ import annotations

import argparse
import json
import math
import os
import platform
import shutil
import signal
import sys
import traceback
from pathlib import Path
from typing import Any

from . import __version__, actions, api, browser, connect, docs, edit, engine, export, project, tasks
from .result import EXIT_USAGE, REPO, Result, Stop, usable_cores


class Parser(argparse.ArgumentParser):
    def error(self, message: str) -> None:  # type: ignore[override]
        raise Stop("usage", message, f"./bouldercat {self.prog.split()[-1]} --help" if " " in self.prog else "./bouldercat --help", EXIT_USAGE)


def above_zero(text: str) -> float:
    value = float(text)
    if not (math.isfinite(value) and value > 0):
        raise argparse.ArgumentTypeError(f"expected a number above 0, found {text}")
    return value


def from_zero(text: str) -> float:
    return above_zero(text) if float(text) else 0.0


def count(text: str) -> int:
    value = int(text)
    if value < 1:
        raise argparse.ArgumentTypeError(f"expected a whole number from 1, found {text}")
    return value


def parser() -> Parser:
    top = Parser(prog="bouldercat", description="Build, run, test, look at, measure and play games. Answers in JSON; --text is for people.")
    top.add_argument("--version", action="version", version=__version__)
    commands = top.add_subparsers(dest="command", required=True, parser_class=Parser)

    def add(name: str, help: str, with_project: bool = False) -> argparse.ArgumentParser:
        p = commands.add_parser(name, help=help, description=help)
        p.add_argument("--text", action="store_true", help="readable text instead of JSON")
        if with_project:
            p.add_argument("project", nargs="?", default=".", help="folder with project.godot (default: this folder)")
            p.add_argument("--engine", help="path of the engine (default: what setup or build left behind, or BOULDERCAT_ENGINE)")
            p.add_argument("--timeout", type=above_zero, default=120.0, help="seconds before the run is stopped (default 120)")
        return p

    p = add("doctor", "What is there and what is missing on this computer.")
    p.add_argument("--engine", help="path of the engine")
    add("setup", "Download the official Godot 4.8 editor, checked by checksum. Enough for every command except build and bench --compare.")
    p = add("build", "Build Bouldercat Engine from source. 30 to 90 minutes the first time.")
    p.add_argument("--target", choices=["editor", "template_debug", "template_release"], default="editor")
    p.add_argument("--jobs", type=int, default=usable_cores())
    p.add_argument("--march", default="", help="build for one kind of processor, for example native or x86-64-v3; the result may not start on others")
    p.add_argument("--reset", action="store_true", help="throw away changes in .bouldercat/source")
    p.add_argument("--prepare-only", action="store_true", help="only make the source tree")
    p.add_argument("scons", nargs="*", help="more options for SCons, after --")
    add("engine-save", "Write changes made in .bouldercat/source back to engine/.")
    p = add("new", "Make a project from a template.")
    p.add_argument("folder")
    p.add_argument("--template", default="2d", help="a folder in templates/ (default 2d)")
    add("check", "Import the project and load every script, scene and resource. Reports errors with file and line, also what the engine leaves out of a scene in silence.", True)
    p = add("tree", "Show the nodes of a scene in a few lines, or everything of one node. Needs no engine.")
    p.add_argument("project", nargs="?", default=".", help="folder with project.godot (default: this folder)")
    p.add_argument("scene", nargs="?", default="", help="such as main.tscn (default: the main scene)")
    p.add_argument("--node", default="", help="everything of this node, such as Player/Shape")
    p.add_argument("--open", action="store_true", help="also show what is inside other scenes that are used here")
    p = add("scene", "Change a scene, or make a new one: add, change, move, remove and connect nodes. All changes happen or none.")
    p.add_argument("project", help="folder with project.godot")
    p.add_argument("scene", help="such as main.tscn")
    p.add_argument("--edit", required=True, help='JSON list of changes, for example [{"add":"Sprite2D","name":"Hat","parent":"Player"}]; - reads it from stdin')
    p.add_argument("--dry-run", action="store_true", help="show what would change and write nothing")
    p.add_argument("--engine", help="path of the engine")
    p.add_argument("--timeout", type=above_zero, default=120.0, help="seconds before it is stopped (default 120)")
    p = add("input", "List the input actions of a project, or write one: keys, mouse and gamepad. Needs no engine.")
    p.add_argument("project", nargs="?", default=".", help="folder with project.godot (default: this folder)")
    p.add_argument("action", nargs="?", default="", help="such as jump")
    p.add_argument("--keys", default="", help="such as Space,W,Up; by their place on an American keyboard")
    p.add_argument("--mouse", default="", help="such as left,wheel_up")
    p.add_argument("--gamepad", default="", help="such as a,dpad_left,left_stick_left,right_trigger")
    p.add_argument("--deadzone", type=from_zero, default=0.2, help="of a stick (default 0.2)")
    p.add_argument("--remove", action="store_true", help="take the action out")
    p = add("move", "Move or rename a file or folder of a game, and repair every path that leads to it. Needs no engine.")
    p.add_argument("project", help="folder with project.godot")
    p.add_argument("source", help="such as player.gd, or a folder")
    p.add_argument("target", help="the new place, such as actors/player.gd or actors/")
    p.add_argument("--dry-run", action="store_true", help="show what would change and write nothing")
    p = add("run", "Run the game without a window and report every error.", True)
    p.add_argument("--seconds", type=above_zero, default=2.0, help="game time (default 2)")
    p.add_argument("--window", action="store_true", help="with drawing, so that shaders are checked too")
    p = add("test", "Run the test_* functions in test_*.gd.", True)
    p.add_argument("--filter", default="", help="only tests with this text in 'file:function'")
    p.add_argument("--seeds", type=count, default=1, metavar="NUMBER", help="run every test with this many seeds, beginning at --seed, and tell which ones fail")
    p.add_argument("--junit", default="", metavar="FILE", help="also write a report in the XML that GitHub and other CI programs read")
    p = add("shot", "Make pictures of the game.", True)
    p.add_argument("--at", default="1", help="moments in seconds, separated by commas (default 1)")
    p.add_argument("--strip", action="store_true", help="put all moments in one picture, to see movement")
    p.add_argument("--shapes", action="store_true", help="also draw the collision shapes")
    p.add_argument("--touch", action="store_true", help="as on a phone: the game is told that there is a touch screen")
    p.add_argument("--describe", action="store_true", help="also tell in words what can be seen, where, how large and in which color, and what would make it look better")
    p.add_argument("--baseline", default="", metavar="PICTURE", help="an earlier picture; whatever changed becomes a problem, with the place and the node")
    p.add_argument("--tolerance", type=from_zero, default=0.1, help="with --baseline: percent of the picture that may differ (default 0.1)")
    p.add_argument("--output", default="", help="path of the picture; several get a number, at %%d if that is in it")
    p.add_argument("--renderer", default="", choices=["", "forward_plus", "mobile", "gl_compatibility"])
    p = add("bench", "Measure frame times. Compares with an earlier measurement, or one engine switch on and off.", True)
    p.add_argument("--seconds", type=above_zero, default=10.0)
    p.add_argument("--warmup", type=from_zero, default=3.0)
    p.add_argument("--rounds", type=count, default=1)
    p.add_argument("--compare", default="", metavar="SWITCH", help="measure this switch on and off in turns (see features)")
    p.add_argument("--baseline", default="", help="an earlier bench.json; whatever got worse becomes a problem")
    p.add_argument("--tolerance", type=float, default=10.0, help="percent (default 10)")
    p.add_argument("--most", default="", metavar="LIMITS", help="what is too much, such as draw_calls=500,frame_ms_p99=16.7")
    p.add_argument("--output", default="", help="where to save (default <project>/.bouldercat/bench.json)")
    p.add_argument("--renderer", default="", choices=["", "forward_plus", "mobile", "gl_compatibility"])
    p.add_argument("--headless", action="store_true", help="without drawing: scripts and physics only")
    p.add_argument("--counts", action="store_true", help="the same moments on every computer: for draw calls, triangles, nodes and memory, not for times")
    p.add_argument("--adapt", action="store_true", help="let addons/bouldercat/adapt.gd fit the game to this computer while measuring")
    p = add("graphics", "Turn on DLSS, FSR, XeSS, extra frames or ray tracing, and see what really runs, and why not.", True)
    p.add_argument("--set", default="", metavar="CHOICES", help="write in project.godot, such as rays=on,upscaler=quality,extra_frames=1,low_latency=on; auto lets the engine choose")
    p.add_argument("--seconds", type=above_zero, default=2.0, help="game time before looking (default 2)")
    p = add("play", "Play the game step by step: the game stands still between steps.", True)
    p.add_argument("--steps", default="", help='JSON list, for example [{"frames":30,"actions":["move_right"],"image":true}]')
    p.add_argument("--stdio", action="store_true", help="one JSON step per line on stdin, one observation per line on stdout")
    p.add_argument("--window", action="store_true", help="needed for pictures; on by itself when a step asks for one")
    p.add_argument("--shapes", action="store_true", help="draw the collision shapes in pictures")
    p.add_argument("--touch", action="store_true", help="as on a phone: the game is told that there is a touch screen")
    p.add_argument("--image-width", type=int, default=0, help="make pictures smaller")
    p.add_argument("--renderer", default="", choices=["", "forward_plus", "mobile", "gl_compatibility"])
    p = add("debug", "Stop the game at a line: what every variable is there, who called it, and what the next lines change. Also stops at a script error.", True)
    p.add_argument("--at", default="", metavar="PLACES", help="where to stop: player.gd:42, or player.gd:jump for the beginning of a function; several with commas (default: only at a script error)")
    p.add_argument("--when", default="", metavar="CONDITION", help="only stop when this holds, such as 'health < 1 and state == \"run\"'")
    p.add_argument("--watch", default="", metavar="NAMES", help="what else to tell, such as velocity.x,target.name")
    p.add_argument("--hits", type=count, default=1, help="how many times to stop (default 1)")
    p.add_argument("--trace", type=int, default=0, metavar="LINES", help="after each stop, go on line by line and tell what each line changed")
    p.add_argument("--into", action="store_true", help="with --trace: also follow the functions that are called")
    p.add_argument("--steps", default="", help="play the game like this meanwhile: a JSON list as for play")
    p.add_argument("--test", default="", help="run the tests with this text in 'file:function' meanwhile, to see why one fails")
    p.add_argument("--seconds", type=above_zero, default=5.0, help="game time without --steps or --test (default 5)")
    p = add("fuzz", "Play the game at random to find mistakes, and keep the shortest way to each one as a test.", True)
    p.add_argument("--minutes", type=above_zero, default=5.0, help="of game time, which passes faster than a clock (default 5)")
    p.add_argument("--no-keep", action="store_true", help="put what is found in .bouldercat/found instead of tests")
    p = add("export", "Make a finished game that runs on its own, for Windows, Linux, macOS or a web page.", True)
    p.add_argument("--platform", default="", choices=["", *export.PLATFORMS], help="default: this computer")
    p.add_argument("--output", default="", help="a new folder (default <project>/.bouldercat/export/<platform>)")
    p.add_argument("--include", default="", help="more files to take along, such as '*.bin,levels/*'; json, txt, csv and cfg go along by themselves")
    p = add("train", "Let a small neural network learn to play the game. Writes a policy that runs inside the game.", True)
    p.add_argument("--axes", default="", help="what the network controls, for example move_left:move_right,jump")
    p.add_argument("--observe", default="", help="names from agent_state(), separated by commas (default: all)")
    p.add_argument("--hidden", default="8", help="sizes of the hidden layers, for example 16,16; empty for none (default 8)")
    p.add_argument("--population", type=int, default=40)
    p.add_argument("--generations", type=int, default=30)
    p.add_argument("--episodes", type=int, default=2, help="attempts per network (default 2)")
    p.add_argument("--goal", type=float, default=0.0, help="stop when the mean reward of a generation reaches this")
    p.add_argument("--frames", type=count, default=1, help="frames of 1/60 s per decision (default 1)")
    p.add_argument("--max-steps", type=count, default=1000, help="decisions in one attempt (default 1000)")
    p.add_argument("--workers", type=int, default=0, help="games next to each other (default: one per processor thread that may be used)")
    p.add_argument("--output", default="", help="default: <project>/policy.json. Written after every generation")
    p.add_argument("--continue", dest="go_on", action="store_true", help="go on from what is in that file, with the same --axes, --observe, --hidden and --frames")
    p.add_argument("--limit", type=float, default=0.0, help="seconds after which it stops and keeps what it has (default: none)")
    for name in ("play", "fuzz"):
        p = commands.choices[name]
        p.add_argument("--players", type=count, default=0, help="so many games at once that play together, over a network made by this command")
        p.add_argument("--server", action="store_true", help="with --players: one more, which is only the server")
        p.add_argument("--ping", type=float, default=None, help="with --players: milliseconds to the server and back (default 80)")
        p.add_argument("--jitter", type=float, default=None, help="with --players: milliseconds that something is later at most (default 10)")
        p.add_argument("--loss", type=float, default=None, help="with --players: percent that gets lost (default 1)")
    for name in ("run", "shot", "bench", "graphics", "play", "debug", "fuzz", "train"):
        commands.choices[name].add_argument("--scene", default="", help="res:// path (default: the main scene)")
    for name in ("run", "test", "shot", "bench", "graphics", "play", "debug", "fuzz", "train"):
        commands.choices[name].add_argument("--seed", type=int, default=1, help="seed of the random numbers (default 1)")
    for name, size in (("shot", "1280x720"), ("bench", "1920x1080"), ("graphics", "1280x720"), ("play", ""), ("debug", ""), ("fuzz", "")):
        commands.choices[name].add_argument("--size", default="" if name == "shot" else size, help=f"of the window (default {size or 'the size in project.godot'})" + ("; several, such as 1280x720,390x844, are looked at one by one" if name == "shot" else ""))
    p = add("task", "Small jobs of making a game, with a score, to compare agents, models and people.")
    p.add_argument("action", nargs="?", default="list", choices=["list", "start", "score", "run", "results"])
    p.add_argument("name", nargs="?", default="", help="of the task; for run: one or more separated by commas, or none for all; for results: result.json files, or none for those in results/")
    p.add_argument("folder", nargs="?", default="", help="for start and score: where the project is")
    p.add_argument("--agent", default="", help="for run: a command that gets the assignment as its last argument, such as 'claude -p'")
    p.add_argument("--model", default="", help="for run: name and version of the model, kept with the result")
    p.add_argument("--output", default="bouldercat_tasks", help="for run: a new folder for the projects, logs and result.json. A run that was stopped goes on in its own folder")
    p.add_argument("--tries", type=int, default=1, help="for run: how often each task is done (default 1)")
    p.add_argument("--limit", type=float, default=1800.0, help="for run: seconds the agent gets for each task (default 1800)")
    p.add_argument("--timeout", type=float, default=120.0, help="seconds before the scoring of a task is stopped (default 120)")
    p.add_argument("--engine", help="path of the engine")
    p = add("features", "The switches of the engine: what each does, its default, and whether it changes the image.")
    p.add_argument("name", nargs="?", default="")
    p = add("docs", "Search the documentation. Without words: the list of sections.")
    p.add_argument("words", nargs="*")
    p.add_argument("--limit", type=int, default=3)
    p = add("api", "Look up a class, function, property or signal of Godot, or search them. Works offline.")
    p.add_argument("words", nargs="+", help="CharacterBody2D, Node.add_child, move_and_slide, or words such as: play sound")
    p.add_argument("--limit", type=int, default=8)
    p.add_argument("--engine", help="path of the engine")
    p = add("connect", "Make a game known to the program of an agent: AGENTS.md, and the MCP server in the file of that program.")
    p.add_argument("project", nargs="?", default=".", help="folder with project.godot (default: this folder)")
    p.add_argument("programs", nargs="*", help=f"one or more of: {', '.join(connect.PROGRAMS)}. Without a name: the list, and what to give another program")
    p.add_argument("--engine", default="", help="path of the engine, when the server should use another than setup or build left behind")
    p = add("mcp", "Start the MCP server on stdin and stdout.")
    p.add_argument("--root", default=".", help="the only folder the server may touch (default: this folder)")
    p.add_argument("--engine", help="path of the engine")
    return top


def doctor(result: Result, path: str | None) -> None:
    result.data.update({"bouldercat": __version__, "system": f"{platform.system()} {platform.machine()}", "python": platform.python_version()})
    try:
        found = engine.find(path)
        result.data["engine"] = {**found, "version": engine.version(found["path"])}
        result.next.append("./bouldercat new my_game")
    except Stop as stop:
        result.data["engine"] = None
        result.next.append("./bouldercat setup")
        if stop.code != "engine_not_found" or path or os.environ.get("BOULDERCAT_ENGINE"):
            result.problem(stop.code, stop.message, hint=stop.hint)
    screen = project.has_screen()
    result.data["screen"] = "yes" if screen else "virtual" if shutil.which("xvfb-run") else "no"
    if result.data["screen"] == "no":
        result.problem("no_screen", "Without a screen or xvfb there are no pictures: shot, bench and play --window don't work.", severity="warning", hint="Debian and Ubuntu: apt-get install xvfb mesa-vulkan-drivers")
    result.data["browser"] = next(iter(browser.find()), None)
    result.data["processor"] = {"threads": os.cpu_count() or 1, "usable": usable_cores()}
    result.data["build_tools"] = {name: bool(shutil.which(name)) for name in ("git", "scons", "ccache")}


def features(result: Result, name: str) -> None:
    known = json.loads((REPO / "engine" / "features.json").read_text(encoding="utf-8"))["features"]
    if name:
        known = [f for f in known if f["name"] == name]
        if not known:
            raise Stop("feature_unknown", f"There is no switch '{name}'.", "./bouldercat features", EXIT_USAGE)
    result.data["features"] = known
    result.data["how"] = "Environment variable BOULDERCAT_<NAME>=1 or 0, or a line name=on or name=off in bouldercat.cfg next to the executable."


def execute(a: argparse.Namespace, result: Result) -> None:
    if a.command == "doctor":
        doctor(result, a.engine)
    elif a.command == "setup":
        engine.setup(result)
    elif a.command == "build":
        if a.prepare_only:
            engine.prepare(result, reset=a.reset)
        else:
            engine.build(result, target=a.target, jobs=a.jobs, reset=a.reset, optimize_for=a.march, extra=a.scons)
    elif a.command == "engine-save":
        engine.save(result)
    elif a.command == "new":
        project.new(result, a.folder, a.template)
    elif a.command == "features":
        features(result, a.name)
    elif a.command == "docs":
        docs.docs(result, " ".join(a.words), a.limit)
    elif a.command == "task":
        if a.action == "list":
            tasks.overview(result)
        elif a.action == "run":
            tasks.run(result, engine.find(a.engine)["path"], agent=a.agent, model=a.model, chosen=words(a.name), output=a.output, limit=a.limit, timeout=a.timeout, tries=a.tries)
        elif a.action == "results":
            tasks.results(result, words(a.name))
        elif not a.name or not a.folder:
            raise Stop("usage", f"task {a.action} needs the name of a task and a folder.", f"./bouldercat task {a.action} <name> <folder>", EXIT_USAGE)
        elif a.action == "start":
            tasks.start(result, a.name, a.folder)
        else:
            tasks.score_one(result, engine.find(a.engine)["path"], a.name, a.folder, a.timeout)
    elif a.command == "tree":
        edit.tree(result, project.locate(a.project), a.scene, node=a.node, open_all=a.open)
    elif a.command == "scene":
        edit.scene(result, engine.find(a.engine)["path"], project.locate(a.project), a.scene, changes(a.edit), dry_run=a.dry_run, timeout=a.timeout)
    elif a.command == "connect":
        connect.connect(result, project.locate(a.project), a.programs, engine=a.engine)
    elif a.command == "move":
        from .move import move

        move(result, project.locate(a.project), a.source, a.target, dry_run=a.dry_run)
    elif a.command == "input":
        actions.actions(result, project.locate(a.project), a.action, given={"keys": words(a.keys), "mouse": words(a.mouse), "gamepad": words(a.gamepad)}, deadzone=a.deadzone, remove=a.remove)
    elif a.command == "api":
        api.api(result, engine.find(a.engine)["path"], " ".join(a.words), max(1, a.limit))
    else:
        folder = project.locate(a.project)
        path = engine.find(a.engine)["path"]
        if a.command == "check":
            project.check(result, path, folder, a.timeout)
        elif a.command == "run":
            project.run(result, path, folder, seconds=a.seconds, scene=a.scene, seed=a.seed, window=a.window, timeout=a.timeout)
        elif a.command == "test":
            from .testing import test

            test(result, path, folder, filter=a.filter, seed=a.seed, seeds=a.seeds, junit=a.junit, timeout=a.timeout)
        elif a.command == "shot":
            project.shot(result, path, folder, moments=moments(a.at), strip=a.strip, shapes=a.shapes, touch=a.touch, describe=a.describe, baseline=a.baseline, tolerance=a.tolerance, output=a.output, size=a.size, scene=a.scene, seed=a.seed, renderer=a.renderer, timeout=a.timeout)
        elif a.command == "bench":
            project.bench(result, path, folder, rounds=a.rounds, compare=a.compare, output=a.output, baseline=a.baseline, tolerance=a.tolerance, most=a.most, seconds=a.seconds, warmup=a.warmup, scene=a.scene, size=a.size, renderer=a.renderer, window=not a.headless, adapt=a.adapt, counts=a.counts, seed=a.seed, timeout=a.timeout)
        elif a.command == "graphics":
            from .graphics import graphics

            graphics(result, path, folder, set=a.set, seconds=a.seconds, scene=a.scene, size=a.size, seed=a.seed, timeout=a.timeout)
        elif a.command == "play":
            project.play(result, path, folder, steps(a.steps), window=a.window, size=a.size, scene=a.scene, seed=a.seed, renderer=a.renderer, image_width=a.image_width, shapes=a.shapes, touch=a.touch, timeout=a.timeout, **of_players(a))
        elif a.command == "debug":
            from .debug import debug

            debug(result, path, folder, at=words(a.at), when=a.when, watch=words(a.watch), hits=a.hits, trace=max(0, a.trace), into=a.into, steps=steps(a.steps), test=a.test, seconds=a.seconds, scene=a.scene, seed=a.seed, size=a.size, timeout=a.timeout)
        elif a.command == "fuzz":
            from .fuzz import fuzz

            fuzz(result, path, folder, minutes=a.minutes, seed=a.seed, scene=a.scene, size=a.size, keep=not a.no_keep, timeout=min(a.timeout, 30.0), **of_players(a))
        elif a.command == "export":
            platform_name = a.platform or engine.host()
            if platform_name not in export.PLATFORMS:
                raise Stop("usage", f"There is no export for {platform_name} yet.", f"Pass --platform with one of: {', '.join(export.PLATFORMS)}.", EXIT_USAGE)
            export.export(result, path, folder, platform=platform_name, output=a.output, include=a.include, timeout=a.timeout)
        elif a.command == "train":
            from .train import train

            train(result, path, str(folder), axes=words(a.axes), observe=words(a.observe), hidden=[int(n) for n in numbers(a.hidden, ordered=False)], population=max(5, a.population), generations=max(1, a.generations), episodes=max(1, a.episodes), goal=a.goal, frames=a.frames, max_steps=a.max_steps, workers=a.workers, seed=a.seed, scene=a.scene, output=a.output, timeout=a.timeout, go_on=a.go_on, limit=a.limit)


def of_players(a: argparse.Namespace) -> dict[str, Any]:
    return {name: getattr(a, name) for name in ("players", "server", "ping", "jitter", "loss")}


def words(text: str) -> list[str]:
    return [w.strip() for w in text.split(",") if w.strip()]


def numbers(text: str, ordered: bool = True) -> list[float]:
    try:
        found = [float(t) for t in words(text)]
        return sorted(found) if ordered else found
    except ValueError:
        raise Stop("usage", f"Expected numbers separated by commas, found '{text}'.", exit_code=EXIT_USAGE) from None


def moments(text: str) -> list[float]:
    found = numbers(text)
    if not found or not all(math.isfinite(m) and m >= 0 for m in found):
        raise Stop("usage", f"--at needs one or more moments in seconds, from 0, found '{text}'.", "For example --at 1,3", EXIT_USAGE)
    return found


def changes(text: str) -> Any:
    try:
        return json.loads(sys.stdin.read() if text == "-" else text)
    except ValueError as e:
        raise Stop("usage", f"--edit is not valid JSON: {e}", exit_code=EXIT_USAGE) from None


def steps(text: str) -> list[dict[str, Any]]:
    try:
        found = json.loads(text or "[]")
    except ValueError as e:
        raise Stop("usage", f"--steps is not valid JSON: {e}", exit_code=EXIT_USAGE) from None
    if not isinstance(found, list) or not all(isinstance(s, dict) for s in found):
        raise Stop("usage", "--steps must be a JSON list of objects.", exit_code=EXIT_USAGE)
    return found


def stdio(a: argparse.Namespace) -> int:
    from .network import begin

    session = begin(engine.find(a.engine)["path"], project.locate(a.project), window=a.window, size=a.size, scene=a.scene, seed=a.seed, renderer=a.renderer, image_width=a.image_width, shapes=a.shapes, touch=a.touch, timeout=a.timeout, **of_players(a))
    try:
        print(json.dumps(session.first), flush=True)
        for line in sys.stdin:
            if not line.strip():
                continue
            try:
                command = json.loads(line)
            except ValueError:
                command = None
            answer = session.ask(command) if isinstance(command, dict) else {"event": "error", "message": "Expected one JSON object per line."}
            print(json.dumps(answer), flush=True)
            if answer["event"] == "ended":
                break
    finally:
        session.close()
    return 0


def call(arguments: list[str]) -> tuple[Result, bool]:
    """Runs one command. Also used by the MCP server."""
    text = "--text" in arguments
    result = Result(next((x for x in arguments if not x.startswith("-")), ""))
    try:
        a = parser().parse_args(arguments)
        result.command = a.command
        execute(a, result)
    except Stop as stop:
        result.problem(stop.code, stop.message, hint=stop.hint)
        result.exit_code = stop.exit_code
    except OSError as e:  # A folder without rights, a full disk.
        result.problem("system_error", f"{type(e).__name__}: {e}")
    except Exception as e:  # Whatever happens, the answer keeps its shape.
        result.problem("internal_error", f"{type(e).__name__}: {e}", hint="This is a mistake in Bouldercat itself. Please report it with data.traceback.")
        result.data["traceback"] = traceback.format_exc().splitlines()[-12:]
    return result, text


def _stopped(number: int, _frame: Any) -> None:
    raise SystemExit(128 + number)  # So that every game that still runs is stopped on the way out.


def main() -> int:
    for stream in (sys.stdout, sys.stdin):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")
    for name in ("SIGTERM", "SIGHUP"):
        if hasattr(signal, name):
            signal.signal(getattr(signal, name), _stopped)
    try:
        code = _main(sys.argv[1:] or ["--help"])
        sys.stdout.flush()
        return code
    except KeyboardInterrupt:
        return 130
    except BrokenPipeError:  # Whoever reads has enough, such as `| head`.
        os.dup2(os.open(os.devnull, os.O_WRONLY), sys.stdout.fileno())
        return 141


def _main(arguments: list[str]) -> int:
    if arguments[0] == "mcp" and "--help" not in arguments:
        from .mcp import serve

        try:
            a = parser().parse_args(arguments)
            if not Path(a.root).is_dir():
                raise Stop("root_not_found", f"There is no folder {a.root}.", "Give --root a folder that exists.", EXIT_USAGE)
        except Stop as stop:
            # Standard output is for the protocol, so this goes where programs show the log of a server.
            print(f"{stop.message} {stop.hint}", file=sys.stderr)
            return stop.exit_code
        return serve(Path(a.root), a.engine)
    if arguments[0] == "play" and "--stdio" in arguments:
        tasks.count("play")
        try:
            return stdio(parser().parse_args(arguments))
        except Stop as stop:
            print(json.dumps({"event": "ended", "problems": [{"severity": "error", "code": stop.code, "message": stop.message, "hint": stop.hint}]}))
            return stop.exit_code
    tasks.count(arguments[0])
    result, text = call(arguments)
    print(result.as_text() if text else result.as_json())
    return result.code
