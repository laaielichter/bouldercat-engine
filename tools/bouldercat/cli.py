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

from . import __version__, actions, api, browser, connect, csharp, docs, edit, engine, export, outline, progress, project, tasks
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
    p = add("setup", "Download the engine, checked by checksum: Bouldercat Engine where it is ready-made, otherwise the official Godot 4.8.")
    p.add_argument("--official", action="store_true", help="the official Godot 4.8, without our changes")
    p.add_argument("--dotnet", action="store_true", help="the .NET version, for games with scripts in C#")
    p = add("build", "Build Bouldercat Engine from source. 30 to 90 minutes the first time.")
    p.add_argument("--target", choices=["editor", "template_debug", "template_release"], default="editor")
    p.add_argument("--platform", choices=["windows", "linux", "macos"], default="", help="default: this computer; another one needs a compiler for it")
    p.add_argument("--jobs", type=int, default=usable_cores())
    p.add_argument("--march", default="", help="build for one kind of processor, for example native or x86-64-v3; the result may not start on others")
    p.add_argument("--reset", action="store_true", help="throw away changes in .bouldercat/source")
    p.add_argument("--prepare-only", action="store_true", help="only make the source tree")
    p.add_argument("scons", nargs="*", help="more options for SCons, after --")
    add("engine-save", "Write changes made in .bouldercat/source back to engine/.")
    p = add("new", "Make a project from a template.")
    p.add_argument("folder")
    p.add_argument("--template", default="2d", help="a folder in templates/ (default 2d)")
    p = add("check", "Import the project and load every script, scene and resource. Reports errors with file and line, also what the engine leaves out of a scene in silence.", True)
    p.add_argument("--fix", action="store_true", help="repair what can only have been meant in one way, such as a typing error or a line of Godot 3")
    p.add_argument("--unused", action="store_true", help="also list the files that no setting, scene or script leads to")
    p = add("format", "Give scripts the style of the Godot guide: spaces, empty lines, quotes. They do exactly the same afterwards. Needs no engine.")
    p.add_argument("project", nargs="?", default=".", help="folder with project.godot (default: this folder)")
    p.add_argument("files", nargs="*", help="only these scripts or folders (default: all, without addons/)")
    p.add_argument("--dry-run", action="store_true", help="only tell what would change")
    p = add("tree", "Show the nodes of a scene in a few lines, or everything of one node. Needs no engine.")
    p.add_argument("project", nargs="?", default=".", help="folder with project.godot (default: this folder)")
    p.add_argument("scene", nargs="?", default="", help="such as main.tscn (default: the main scene)")
    p.add_argument("--node", default="", help="everything of this node, such as Player/Shape")
    p.add_argument("--open", action="store_true", help="also show what is inside other scenes that are used here")
    p = add("outline", "A whole game in few words: its scripts, scenes, settings and what they are for. Or everything in one script. Needs no engine.")
    p.add_argument("project", nargs="?", default=".", help="folder with project.godot (default: this folder)")
    p.add_argument("file", nargs="?", default="", help="a script, a scene or a class, such as player.gd (default: the whole game)")
    p = add("find", "Where a function, variable, signal, class, node, group, input action or file is made, and who uses it. Needs no engine.")
    p.add_argument("project", help="folder with project.godot")
    p.add_argument("name", help="such as hurt, Player, jump or coin.tscn")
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
    p = add("sound", "Make a sound or music for a game, or tell in words how its sounds sound. Making needs no engine.", True)
    p.add_argument("file", nargs="?", default="", help="such as sounds/jump.wav (default: list all sounds)")
    made = p.add_mutually_exclusive_group()
    made.add_argument("--make", default="", metavar="KIND", help="such as jump, coin, explosion, click or rain; without a file, all kinds are listed")
    made.add_argument("--music", default="", metavar="MOOD", help="music that goes round: calm, happy, sad, tense, battle, mystery, adventure or retro")
    made.add_argument("--recipe", default="", help="a sound of your own, as JSON or a file with JSON")
    p.add_argument("--seed", type=int, default=1, help="another number gives another one of the same kind")
    p.add_argument("--count", type=count, default=1, help="make so many that differ a little, as _1, _2 and so on")
    p.add_argument("--higher", type=above_zero, default=1.0, metavar="TIMES", help="2 is an octave up, 0.5 an octave down")
    p.add_argument("--seconds", type=above_zero, default=0.0, help="how long about (default: what fits the kind; 40 for music)")
    p.add_argument("--tempo", type=int, default=0, help="music: beats in a minute (default: what fits the mood)")
    p.add_argument("--parts", action="store_true", help="music: base, lead and drums each in a file, to turn them on and off in the game")
    p = add("texture", "Make a material for a game, such as brick, grass or metal: pictures without a seam, and the file that the engine uses.", True)
    p.add_argument("file", nargs="?", default="", help="such as textures/wall, for textures/wall.tres and its pictures (default: list what can be made)")
    made = p.add_mutually_exclusive_group()
    made.add_argument("--make", default="", metavar="KIND", help="such as grass, brick, planks, metal or fabric; without a file, all kinds are listed")
    made.add_argument("--recipe", default="", help="a material of your own, as JSON or a file with JSON")
    made.add_argument("--ground", default="", metavar="KINDS", help="one material of up to four kinds, for flat ground, steep ground, high up and patches: grass,rock,snow,dirt")
    p.add_argument("--seed", type=int, default=1, help="another number gives another one of the same kind")
    p.add_argument("--color", default="", help="the same in another color, such as '#c9b28a'")
    p.add_argument("--size", type=int, default=512, choices=(64, 128, 256, 512, 1024, 2048), help="points along a side (default 512)")
    p.add_argument("--moves", action="store_true", help="for something that moves or is turned: the pictures stick to it, and not to the world")
    p.add_argument("--pixels", type=int, default=0, choices=(8, 16, 32, 64), help="instead, a tile for a 2D game with large points, so many wide")
    p.add_argument("--colors", type=int, default=8, choices=range(2, 33), metavar="2..32", help="with --pixels: how many colors (default 8)")
    p = add("model", "Make a 3D thing for a game, such as a tree, a crate or a house, or a person or an animal that walks: a scene with its mesh and all it needs.", True)
    p.add_argument("file", nargs="?", default="", help="such as models/oak, for models/oak.tscn and models/oak.res (default: list what can be made)")
    made = p.add_mutually_exclusive_group()
    made.add_argument("--make", default="", metavar="KIND", help="such as tree, rock, crate, house, person or dog; without a file, all kinds are listed")
    made.add_argument("--recipe", default="", help="a thing of your own, from boxes, tubes and other parts, as JSON or a file with JSON")
    p.add_argument("--seed", type=int, default=1, help="another number gives another one of the same kind")
    p.add_argument("--count", type=count, default=1, help="make so many that differ, as _1, _2 and so on, for example for a forest")
    p.add_argument("--color", default="", help="another main color, such as '#c23b2a': the leaves of a tree, the wood of a crate, the walls of a house")
    p.add_argument("--use", default="", metavar="NAME=FILE", help="materials of the game on parts of it, such as wall=textures/wall.tres,roof=textures/roof.tres")
    p.add_argument("--moves", action="store_true", help="a RigidBody3D that falls and can be pushed, instead of a StaticBody3D")
    p.add_argument("--clip", default="", metavar="NAME", help="the picture shows six moments of this movement of a person or an animal, such as walk")
    p = add("sprite", "Make a sprite for a 2D game: a hero, an animal, a coin or an explosion that moves, or what you draw as text. Needs no engine.")
    p.add_argument("project", nargs="?", default=".", help="folder with project.godot (default: this folder)")
    p.add_argument("file", nargs="?", default="", help="such as sprites/hero, for sprites/hero.tscn with its picture and animations (default: list what can be made)")
    made = p.add_mutually_exclusive_group()
    made.add_argument("--make", default="", metavar="KIND", help="such as hero, person, cat, slime, coin, chest, tree or explosion; without a file, all kinds are listed")
    made.add_argument("--recipe", default="", help="a sprite of your own, drawn as text or made of parts, as JSON or a file with JSON")
    made.add_argument("--read", action="store_true", help="give a .png back as a drawing in text, to look at or to change")
    p.add_argument("--clips", default="", metavar="NAMES", help="only these, such as idle,walk,jump (default: all it has)")
    p.add_argument("--view", choices=["side", "above", "corner"], default="side", help="side: looks to the right. above: walk_down, walk_right, walk_up and walk_left, as in an adventure. corner: eight ways, isometric (default side)")
    p.add_argument("--pixels", type=int, default=32, choices=range(12, 129), metavar="12..128", help="how high a person is, in points (default 32). Other things have their size next to it")
    p.add_argument("--seed", type=int, default=1, help="another number gives another one of the same kind")
    p.add_argument("--count", type=count, default=1, help="make so many that differ, as _1, _2 and so on")
    p.add_argument("--color", default="", help="another main color, such as '#c23b2a': the shirt of a person, the coat of an animal")
    p.add_argument("--palette", default="", metavar="COLORS", help="only these colors, such as '#0f380f,#306230,#8bac0f,#9bbc0f'")
    p.add_argument("--outline", default="dark", help="dark, none or a color (default dark)")
    p.add_argument("--frame", default="", metavar="16x16", help="with --read: the size of one frame, when there are several in the picture")
    p = add("move", "Move or rename a file or folder of a game, and repair every path that leads to it. Needs no engine.")
    p.add_argument("project", help="folder with project.godot")
    p.add_argument("source", help="such as player.gd, or a folder")
    p.add_argument("target", help="the new place, such as actors/player.gd or actors/")
    p.add_argument("--dry-run", action="store_true", help="show what would change and write nothing")
    p = add("rename", "Give a function, variable, signal, constant or enum of a script another name, everywhere it is used: in scripts, scenes and animations. All changes or none.", True)
    p.add_argument("script", help="the script that has it, such as player.gd")
    p.add_argument("old", help="the name now")
    p.add_argument("new", help="the new name")
    p.add_argument("--dry-run", action="store_true", help="show what would change and write nothing")
    p = add("run", "Run the game without a window and report every error.", True)
    p.add_argument("--seconds", type=above_zero, default=2.0, help="game time (default 2). From 10 on it also tells what is never freed")
    p.add_argument("--window", action="store_true", help="with drawing, so that shaders are checked too")
    p.add_argument("--sound", action="store_true", help="also tell in words how it sounds, and what is too loud, silent or cut off")
    p = add("test", "Run the test_* functions in test_*.gd.", True)
    p.add_argument("--filter", default="", help="only tests with this text in 'file:function'")
    p.add_argument("--seeds", type=count, default=1, metavar="NUMBER", help="run every test with this many seeds, beginning at --seed, and tell which ones fail")
    p.add_argument("--coverage", action="store_true", help="also tell which functions no test ever called, and which lines never ran")
    p.add_argument("--junit", default="", metavar="FILE", help="also write a report in the XML that GitHub and other CI programs read")
    p = add("shot", "Make pictures of the game.", True)
    p.add_argument("--at", default="", help="moments in seconds, separated by commas (default 1); with --until or --steps they count from there (default 0)")
    p.add_argument("--until", default="", metavar="JSON", help='wait until this holds, for at most a minute of the game, such as {"score": 3}: the same as in a step of play')
    p.add_argument("--steps", default="", metavar="JSON", help="play these steps first, as in play")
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
    p.add_argument("--profile", action="store_true", help="measure a second time to find what takes the time: which functions of scripts, and which parts of drawing")
    p.add_argument("--adapt", action="store_true", help="let addons/bouldercat/adapt.gd fit the game to this computer while measuring")
    p = add("graphics", "Turn on DLSS, FSR, XeSS, extra frames or ray tracing, and see what really runs, and why not.", True)
    p.add_argument("--set", default="", metavar="CHOICES", help="write in project.godot, such as rays=on,upscaler=quality,extra_frames=1,low_latency=on; auto lets the engine choose")
    p.add_argument("--seconds", type=above_zero, default=2.0, help="game time before looking (default 2)")
    p = add("play", "Play the game step by step: the game stands still between steps.", True)
    p.add_argument("--steps", default="", help='JSON list, for example [{"frames":30,"actions":["move_right"],"image":true}]')
    p.add_argument("--stdio", action="store_true", help="one JSON step per line on stdin, one observation per line on stdout")
    p.add_argument("--window", action="store_true", help="needed for pictures; on by itself when a step asks for one")
    p.add_argument("--shapes", action="store_true", help="draw the collision shapes in pictures")
    p.add_argument("--sound", action="store_true", help="at the end also tell in words how it sounded, and what was too loud, silent or cut off")
    p.add_argument("--touch", action="store_true", help="as on a phone: the game is told that there is a touch screen")
    p.add_argument("--image-width", type=int, default=0, help="make pictures smaller")
    p.add_argument("--renderer", default="", choices=["", "forward_plus", "mobile", "gl_compatibility"])
    p = add("debug", "Stop the game at a line: what every variable is there, who called it, and what the next lines change. Also stops at a script error.", True)
    p.add_argument("--at", default="", metavar="PLACES", help="where to stop: player.gd:42, or player.gd:jump for the beginning of a function; several with commas (default: only at a script error)")
    p.add_argument("--when", default="", metavar="CONDITION", help="only stop when this holds, such as 'health < 1 and state == \"run\"'")
    p.add_argument("--watch", default="", metavar="NAMES", help="with --at: what else to tell, such as velocity.x,target.name. Without: how these go in time, as a table, such as Player:velocity.y,Enemy:health")
    p.add_argument("--every", type=count, default=1, metavar="FRAMES", help="for the table: look once in so many frames (default 1)")
    p.add_argument("--all", action="store_true", help="for the table: also the rows in which nothing changed")
    p.add_argument("--changes", default="", metavar="NAME", help="which line changes this: Player:health, 'Player:health < 1' for the moment that begins, or Player for who removes it")
    p.add_argument("--hits", type=count, default=1, help="how many times to stop, or how many changes to tell (default 1)")
    p.add_argument("--trace", type=int, default=0, metavar="LINES", help="after each stop, go on line by line and tell what each line changed")
    p.add_argument("--into", action="store_true", help="with --trace: also follow the functions that are called")
    p.add_argument("--steps", default="", help="play the game like this meanwhile: a JSON list as for play")
    p.add_argument("--test", default="", help="run the tests with this text in 'file:function' meanwhile, to see why one fails")
    p.add_argument("--seconds", type=above_zero, default=5.0, help="game time without --steps or --test (default 5)")
    p = add("why", "Why something can't be seen, clicked or heard, why its script doesn't run, or why two things never touch.", True)
    p.add_argument("words", nargs="*", metavar="node", help="a node, and then maybe seen, runs, clicked, heard, or: touches <other node>. Such as: Player touches Coin")
    p.add_argument("--at", type=above_zero, default=1.0, metavar="SECONDS", help="look after so much game time (default 1)")
    p.add_argument("--steps", default="", help="or play the game like this first: a JSON list as for play")
    p = add("fuzz", "Play the game at random to find mistakes, and keep the shortest way to each one as a test.", True)
    p.add_argument("--minutes", type=above_zero, default=10.0, help="of game time, which passes faster than a clock (default 10)")
    p.add_argument("--no-keep", action="store_true", help="put what is found in .bouldercat/found instead of tests")
    p = add("same", "Play an earlier version of the game and this one with the same input, and tell the first difference. For cleaning up code.", True)
    p.add_argument("--before", default="HEAD", metavar="COMMIT", help="the earlier version: a commit, a branch, a tag, or a folder (default HEAD, the last commit)")
    p.add_argument("--minutes", type=above_zero, default=5.0, help="of game time to play at random, after the games that were kept as tests (default 5)")
    p.add_argument("--steps", default="", help="play exactly this instead: a JSON list as for play")
    p.add_argument("--ignore", default="", metavar="NAMES", help="what may be different, such as score,Main/Hud")
    p.add_argument("--tolerance", type=from_zero, default=0.001, help="how far apart two numbers may be (default 0.001)")
    p = add("tune", "Try other numbers in the game: it plays itself with each of them many times, and tells what came out.", True)
    p.add_argument("--set", action="append", default=[], required=True, metavar="PLACE=VALUES", help="such as player.gd:SPEED=200,240 or enemy.tscn:Enemy:speed=x0.8,x1.2 (times what it is now) or weapons.gd:31=8,12 for the number on that line. More than once: every combination")
    p.add_argument("--skill", default="1,0.8", metavar="NUMBERS", help="how well agent_play() plays, from 0 to 1 (default 1,0.8)")
    p.add_argument("--tries", type=count, default=5, help="games with each value, with seeds that go up from --seed (default 5)")
    p.add_argument("--seconds", type=above_zero, default=120.0, help="the most time for one game (default 120)")
    p.add_argument("--steps", default="", help="play exactly this instead of agent_play(): a JSON list as for play")
    p.add_argument("--measure", default="", metavar="NAMES", help="also tell the least and the most of these during the game, such as player:y")
    p = add("ready", "Is this game finished? Looks at everything in one go, and tells the worst first.", True)
    p.add_argument("--only", default="", metavar="PARTS", help="such as test,sound: only these of check, play, test, fuzz, pictures, sound, speed and player")
    p.add_argument("--minutes", type=above_zero, default=5.0, help="of the game, to play at random (default 5)")
    p.add_argument("--seconds", type=above_zero, default=180.0, help="the most time in which the game plays itself to the end (default 180)")
    p.add_argument("--sizes", default="1280x720,390x844,2560x1080", help="of the window, for the pictures (default 1280x720,390x844,2560x1080)")
    p = add("export", "Make a finished game that runs on its own, for Windows, Linux, macOS, Android or a web page.", True)
    p.add_argument("--platform", default="", choices=["", *export.PLATFORMS], help="default: this computer")
    p.add_argument("--output", default="", help="a new folder (default <project>/.bouldercat/export/<platform>)")
    p.add_argument("--install", action="store_true", help="android: put it on the phone or emulator that is connected, play it for a few seconds and look")
    p.add_argument("--key", default="", metavar="FILE", help="android: sign with the key in this file, which is made when it isn't there")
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
    for name in ("run", "shot", "bench", "graphics", "play", "debug", "why", "fuzz", "same", "tune", "ready", "train"):
        commands.choices[name].add_argument("--scene", default="", help="res:// path (default: the main scene)")
    for name in ("run", "test", "shot", "bench", "graphics", "play", "debug", "why", "fuzz", "same", "tune", "ready", "train"):
        commands.choices[name].add_argument("--seed", type=int, default=1, help="seed of the random numbers (default 1)")
    for name, size in (("shot", "1280x720"), ("bench", "1920x1080"), ("graphics", "1280x720"), ("play", ""), ("debug", ""), ("why", ""), ("fuzz", ""), ("same", ""), ("tune", "")):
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
        if a.dotnet:
            csharp.setup(result)
        else:
            engine.setup(result, a.official)
    elif a.command == "build":
        if a.prepare_only:
            engine.prepare(result, reset=a.reset)
        else:
            engine.build(result, target=a.target, system=a.platform, jobs=a.jobs, reset=a.reset, optimize_for=a.march, extra=a.scons)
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
    elif a.command == "outline":
        outline.outline(result, project.locate(a.project), a.file)
    elif a.command == "find":
        outline.find(result, project.locate(a.project), a.name)
    elif a.command == "format":
        from .format import format

        format(result, project.locate(a.project), a.files, dry_run=a.dry_run)
    elif a.command == "tree":
        edit.tree(result, project.locate(a.project), a.scene, node=a.node, open_all=a.open)
    elif a.command == "scene":
        folder = project.locate(a.project)
        edit.scene(result, csharp.engine_for(a.engine, folder), folder, a.scene, changes(a.edit), dry_run=a.dry_run, timeout=a.timeout)
    elif a.command == "connect":
        connect.connect(result, project.locate(a.project), a.programs, engine=a.engine)
    elif a.command == "sprite":
        from .sprite import sprite

        sprite(result, project.locate(a.project), a.file, make=a.make, recipe=a.recipe, read=a.read, clips=words(a.clips), view=a.view, seed=a.seed, count=a.count, size=a.pixels, color=a.color, palette=a.palette, outline=a.outline, frame=a.frame)
    elif a.command == "move":
        from .move import move

        move(result, project.locate(a.project), a.source, a.target, dry_run=a.dry_run)
    elif a.command == "sound":
        from .sound import sound

        sound(result, project.locate(a.project), a.file, make=a.make, tune=a.music, recipe=a.recipe, seed=a.seed, seconds=a.seconds, higher=a.higher, count=a.count, tempo=a.tempo, parts=a.parts, given=a.engine, timeout=a.timeout)
    elif a.command == "texture":
        from .texture import texture

        texture(result, project.locate(a.project), a.file, make=a.make, recipe=a.recipe, ground=a.ground, seed=a.seed, size=a.size, color=a.color, pixels=a.pixels, colors=a.colors, moves=a.moves, given=a.engine, timeout=a.timeout)
    elif a.command == "model":
        from .model import model

        model(result, project.locate(a.project), a.file, make=a.make, recipe=a.recipe, seed=a.seed, count=a.count, color=a.color, use=a.use, moves=a.moves, clip=a.clip, given=a.engine, timeout=a.timeout)
    elif a.command == "input":
        actions.actions(result, project.locate(a.project), a.action, given={"keys": words(a.keys), "mouse": words(a.mouse), "gamepad": words(a.gamepad)}, deadzone=a.deadzone, remove=a.remove)
    elif a.command == "api":
        api.api(result, engine.find(a.engine)["path"], " ".join(a.words), max(1, a.limit))
    else:
        folder = project.locate(a.project)
        path = csharp.engine_for(a.engine, folder)
        if a.command == "check":
            def check() -> Result:
                answer = Result("check")
                project.check(answer, path, folder, a.timeout)
                if any(p["code"] == "script_error" for p in answer.problems):
                    from .hints import improve

                    improve(answer, path, folder)
                return answer

            from . import fix

            answer = fix.fix(path, folder, check) if a.fix else check()
            result.data, result.problems, result.next = answer.data, answer.problems, answer.next
            if not a.fix and answer.problems and fix.certain_ones(path, folder, answer.problems):
                result.next.insert(0, f'./bouldercat check "{folder}" --fix')
            if a.unused:
                from .unused import unused

                result.data.update(unused(folder))
                if result.data["unused"]:
                    result.next.append("Nothing leads to the files in data.unused. Nothing was removed: look at them first, and run check and test after you remove some.")
        elif a.command == "rename":
            from .rename import rename

            rename(result, path, folder, a.script, a.old, a.new, dry_run=a.dry_run, timeout=a.timeout)
        elif a.command == "run":
            project.run(result, path, folder, seconds=a.seconds, scene=a.scene, seed=a.seed, window=a.window, sound=a.sound, timeout=a.timeout)
        elif a.command == "test":
            from .testing import test

            test(result, path, folder, filter=a.filter, seed=a.seed, seeds=a.seeds, junit=a.junit, coverage=a.coverage, timeout=a.timeout)
        elif a.command == "shot":
            first = [*steps(a.steps), *([{"until": condition(a.until), "frames": 3600}] if a.until else [])]
            project.shot(result, path, folder, moments=moments(a.at or ("0" if first else "1")), steps=first, strip=a.strip, shapes=a.shapes, touch=a.touch, describe=a.describe, baseline=a.baseline, tolerance=a.tolerance, output=a.output, size=a.size, scene=a.scene, seed=a.seed, renderer=a.renderer, timeout=a.timeout)
        elif a.command == "bench":
            project.bench(result, path, folder, rounds=a.rounds, compare=a.compare, output=a.output, baseline=a.baseline, tolerance=a.tolerance, most=a.most, seconds=a.seconds, warmup=a.warmup, scene=a.scene, size=a.size, renderer=a.renderer, window=not a.headless, adapt=a.adapt, counts=a.counts, profile=a.profile, seed=a.seed, timeout=a.timeout)
        elif a.command == "graphics":
            from .graphics import graphics

            graphics(result, path, folder, set=a.set, seconds=a.seconds, scene=a.scene, size=a.size, seed=a.seed, timeout=a.timeout)
        elif a.command == "play":
            project.play(result, path, folder, steps(a.steps), window=a.window, size=a.size, scene=a.scene, seed=a.seed, renderer=a.renderer, image_width=a.image_width, shapes=a.shapes, touch=a.touch, sound=a.sound, timeout=a.timeout, **of_players(a))
        elif a.command == "why":
            from .why import why

            why(result, path, folder, a.words, at=a.at, steps=steps(a.steps), scene=a.scene, seed=a.seed, size=a.size, timeout=a.timeout)
        elif a.command == "debug":
            from .debug import debug

            debug(result, path, folder, at=words(a.at), when=a.when, watch=words(a.watch), hits=a.hits, trace=max(0, a.trace), into=a.into, changes=a.changes, every=a.every, everything=a.all, steps=steps(a.steps), test=a.test, seconds=a.seconds, scene=a.scene, seed=a.seed, size=a.size, timeout=a.timeout)
        elif a.command == "fuzz":
            from .fuzz import fuzz

            fuzz(result, path, folder, minutes=a.minutes, seed=a.seed, scene=a.scene, size=a.size, keep=not a.no_keep, timeout=min(a.timeout, 30.0), **of_players(a))
        elif a.command == "same":
            from .same import same

            same(result, path, folder, before=a.before, minutes=a.minutes, steps=steps(a.steps), ignore=words(a.ignore), tolerance=a.tolerance, seed=a.seed, scene=a.scene, size=a.size, timeout=min(a.timeout, 60.0))
        elif a.command == "export":
            platform_name = a.platform or engine.host()
            if platform_name not in export.PLATFORMS:
                raise Stop("usage", f"There is no export for {platform_name} yet.", f"Pass --platform with one of: {', '.join(export.PLATFORMS)}.", EXIT_USAGE)
            export.export(result, path, folder, platform=platform_name, output=a.output, include=a.include, timeout=a.timeout, key=a.key, install=a.install)
        elif a.command == "tune":
            from .tune import tune

            tune(result, path, folder, sets=a.set, skills=numbers(a.skill, ordered=False), tries=a.tries, seconds=a.seconds, steps=steps(a.steps), measure=words(a.measure), scene=a.scene, seed=a.seed, size=a.size, timeout=a.timeout)
        elif a.command == "ready":
            from .ready import ready

            ready(result, path, folder, only=words(a.only), minutes=a.minutes, sizes=a.sizes, seconds=a.seconds, scene=a.scene, seed=a.seed, timeout=a.timeout)
        elif a.command == "train":
            from .train import train

            train(result, path, str(folder), axes=words(a.axes), observe=words(a.observe), hidden=[int(n) for n in numbers(a.hidden, ordered=False)], population=max(5, a.population), generations=max(1, a.generations), episodes=max(1, a.episodes), goal=a.goal, frames=a.frames, max_steps=a.max_steps, workers=a.workers, seed=a.seed, scene=a.scene, output=a.output, timeout=a.timeout, go_on=a.go_on, limit=a.limit)
        if a.command != "check" and any(p["code"] == "script_error" for p in result.problems):
            from .hints import improve

            improve(result, path, folder)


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


def condition(text: str) -> Any:
    try:
        return json.loads(text)
    except ValueError as e:
        raise Stop("usage", f"--until is not valid JSON: {e}", 'For example --until \'{"score": 3}\'', EXIT_USAGE) from None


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

    folder = project.locate(a.project)
    session = begin(csharp.engine_for(a.engine, folder), folder, window=a.window, size=a.size, scene=a.scene, seed=a.seed, renderer=a.renderer, image_width=a.image_width, shapes=a.shapes, touch=a.touch, sound=a.sound, timeout=a.timeout, **of_players(a))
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
    if a.sound:
        result = Result("play")
        session.listen(result)
        print(json.dumps({"event": "sound", **result.data.get("sound", {}), "problems": result.problems}), flush=True)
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
        result.problems += stop.problems
        result.exit_code = stop.exit_code
    except OSError as e:  # A folder without rights, a full disk.
        result.problem("system_error", f"{type(e).__name__}: {e}")
    except Exception as e:  # Whatever happens, the answer keeps its shape.
        result.problem("internal_error", f"{type(e).__name__}: {e}", hint="This is a mistake in Bouldercat itself. Please report it with data.traceback.")
        result.data["traceback"] = traceback.format_exc().splitlines()[-12:]
    return result, text


def _stopped(number: int, _frame: Any) -> None:
    progress.now().cancel()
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


def _show(done: float, of: float, what: str) -> None:
    """One line that changes, for a person who waits."""
    print(f"\r\033[K{f'{min(done / of, 1):4.0%}  ' if of else ''}{what[:100]}", end="", file=sys.stderr, flush=True)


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
            print(json.dumps({"event": "ended", "problems": stop.problems}))
            return stop.exit_code
    tasks.count(arguments[0])
    with progress.doing(progress.Job(_show if sys.stderr.isatty() else None)):
        result, text = call(arguments)
    if sys.stderr.isatty():
        print("\r\033[K", end="", file=sys.stderr, flush=True)
    print(result.as_text() if text else result.as_json())
    return result.code
