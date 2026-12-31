"""Runs the tests of a game: with one seed or many, and with a report for other programs."""

from __future__ import annotations

import re
import shlex
from contextlib import nullcontext
from pathlib import Path
from typing import Any
from xml.etree import ElementTree

from . import recording
from .coverage import Coverage
from .csharp import used
from .progress import Pool, quiet, tell
from .project import Game, ensure_imported
from .result import Result, Stop, together, usable_cores

_NOT_IN_XML = re.compile("[\x00-\x08\x0b\x0c\x0e-\x1f\ud800-\udfff\ufffe\uffff]")


def test(result: Result, engine: str, project: Path, *, filter: str = "", seed: int = 1, seeds: int = 1, junit: str = "", coverage: bool = False, timeout: float) -> None:
    report = Path(junit).expanduser().resolve() if junit else None
    if report and report.is_dir():
        raise Stop("usage", f"{junit} is a folder.", "Give the name of a file, such as report.xml.", exit_code=2)
    if coverage and seeds > 1:
        raise Stop("usage", "--coverage goes with one seed.", exit_code=2)
    ensure_imported(engine, project, timeout)
    job = {"mode": "test", "filter": filter}
    with Coverage(project) if coverage else nullcontext() as covered:
        if seeds == 1:
            result.data.update(Game(engine, project, {**job, "seed": seed}, result, coverage=covered).finish(timeout))
        else:
            _with_seeds(result, engine, project, job, range(seed, seed + seeds), timeout)
        recording.test(result, engine, project, filter=filter, timeout=timeout, coverage=covered)  # These have a seed of their own.
        if covered:
            covered.tell(result)
            if used(project):
                result.problem("coverage_without_csharp", "Only lines of GDScript are counted, not those in C#.", severity="warning")
    if result.ok and not result.data.get("tests"):
        result.problem("no_tests", "There are no tests.", hint="Make res://tests/test_something.gd with functions that begin with test_ and take one argument, or save a game you played. See docs/testing.md.")
    failed = next((p for p in result.problems if p["code"] == "test_failed" and p.get("line") and p.get("test")), None)
    if failed:
        place = f"{failed['file'].removeprefix('res://')}:{failed['line']}"
        result.next.append(f'./bouldercat debug "{project}" --seed {seed} --test {shlex.quote(failed["test"])} --at {shlex.quote(place)}')
    if report:
        report.parent.mkdir(parents=True, exist_ok=True)
        ElementTree.ElementTree(_as_junit(result, project.name)).write(report, encoding="utf-8", xml_declaration=True)
        result.data["report"] = str(report)


def _with_seeds(result: Result, engine: str, project: Path, job: dict[str, Any], seeds: range, timeout: float) -> None:
    """Several games at once. What goes wrong with more than one seed is told once."""
    games: list[Game] = []
    done: list[int] = []
    stopped = False

    def run(seed: int) -> Result:
        one = Result("test")
        if not stopped:
            game = Game(engine, project, {**job, "seed": seed}, one)
            games.append(game)
            with quiet():
                one.data = game.finish(timeout) | one.data
            done.append(seed)
            tell(len(done), len(seeds), f"{len(done)} of {len(seeds)} seeds")
        return one

    with Pool(usable_cores()) as pool:
        try:
            answers = dict(zip(seeds, pool.map(run, seeds)))
        except BaseException:
            stopped = True
            for game in games:
                game.stop()
            raise
    tests: dict[tuple[str, str], dict[str, Any]] = {}
    for seed, answer in answers.items():
        for t in answer.data.get("tests", []):
            known = tests.setdefault((t["file"], t["name"]), {**t, "failed_with": []})
            if not t["ok"]:
                known.update(ok=False)
                known["failed_with"].append(seed)
        if "log_tail" in answer.data:
            result.data.setdefault("log_tail", answer.data["log_tail"])
    result.problems += together([(seed, answer.problems) for seed, answer in answers.items()], "seed")
    for t in tests.values():
        if t["ok"]:
            del t["failed_with"]
    good = sum(t["ok"] for t in tests.values())
    result.data.update({"seeds": [seeds[0], seeds[-1]], "tests": list(tests.values()), "passed": good, "failed": len(tests) - good})
    for t in [t for t in tests.values() if not t["ok"]][:3]:
        result.next.append(f'./bouldercat test "{project}" --seed {t["failed_with"][0]} --filter {shlex.quote(Path(t["file"]).name + ":" + t["name"])}')


def _as_junit(result: Result, name: str) -> ElementTree.Element:
    """There is no official description of this format. This is the part that all programs understand."""

    def clean(text: Any) -> str:
        return _NOT_IN_XML.sub("\ufffd", str(text))

    def tell(parent: ElementTree.Element, kind: str, found: list[dict[str, Any]]) -> None:
        if found[0].get("line"):
            parent.set("line", str(found[0]["line"]))
        lines = [f"{p.get('file', '')}{':' + str(p['line']) if p.get('line') else ''}: {p['message']}{chr(10) + p['hint'] if p.get('hint') else ''}".removeprefix(": ") for p in found]
        ElementTree.SubElement(parent, kind, message=clean(found[0]["message"]), type=clean(found[0]["code"])).text = clean("\n".join(lines))

    errors = [p for p in result.problems if p["severity"] == "error"]
    top = ElementTree.Element("testsuites", name=clean(name))
    suites: dict[str, ElementTree.Element] = {}
    counts: dict[str, list[int]] = {}

    def case(file: str, name: str) -> ElementTree.Element:
        if file not in suites:
            suites[file], counts[file] = ElementTree.SubElement(top, "testsuite", name=clean(file)), [0, 0, 0]
        counts[file][0] += 1
        return ElementTree.SubElement(suites[file], "testcase", classname=clean(file.removeprefix("res://")), name=clean(name), file=clean(file.removeprefix("res://")))

    told = set()
    for t in result.data.get("tests", []):
        key = f"{t['file']}:{t['name']}"
        told.add(key)
        one = case(t["file"], t["name"])
        if not t["ok"]:
            counts[t["file"]][1] += 1
            tell(one, "failure", [p for p in errors if p.get("test") == key] or [{"code": "script_error", "message": "A script error that an earlier test had too."}])
    others = [p for p in errors if p.get("test") not in told]  # Such as a script that can't be loaded, or a test that never ended.
    for p in others:
        file = p.get("file") or "project.godot"
        one = case(file, p["test"].rpartition(":")[2] if p.get("test") else p["code"])
        counts[file][2] += 1
        tell(one, "error", [p])
    for number, key in enumerate(("tests", "failures", "errors")):
        top.set(key, str(sum(c[number] for c in counts.values())))
        for file, suite in suites.items():
            suite.set(key, str(counts[file][number]))
    return top
