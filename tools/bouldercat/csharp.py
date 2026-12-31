"""Games with scripts in C#: they need the .NET version of Godot, and a compiler that runs before the game does."""

from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import uuid
from pathlib import Path
from typing import TYPE_CHECKING, Any

from . import engine
from .others import snake
from .result import Result, Stop
from .scripts import ACTIONS, Script

if TYPE_CHECKING:
    from collections.abc import Iterator

SDK = 10  # What Godot 4.8 needs. A newer one is fine too.
_INSTALL = {
    "windows": f"winget install Microsoft.DotNet.SDK.{SDK}", "macos": "brew install dotnet-sdk", "linux": f"Debian and Ubuntu: apt-get install dotnet-sdk-{SDK}.0",
}
_LINE = re.compile(r"^\s*(?:(?P<file>[^\s].*?)(?:\((?P<line>\d+)(?:,\d+)*\))?\s*: )?(?P<severity>error|warning) (?P<code>[A-Z]+\d+)\s*: (?P<message>.*?)(?: \[[^\[\]]*proj[^\[\]]*\])?$")
_PROJECT = """<Project Sdk="Godot.NET.Sdk/{version}">
  <PropertyGroup>
    <TargetFramework>net{sdk}.0</TargetFramework>
    <EnableDynamicLoading>true</EnableDynamicLoading>
    <RootNamespace>{space}</RootNamespace>
  </PropertyGroup>
</Project>
"""
_UNKNOWN = re.compile(r"'(?P<type>[\w.<>]+)' does not contain a definition for '(?P<name>\w+)'|The name '(?P<bare>\w+)' does not exist")


def used(project: Path) -> bool:
    """An add-on for both languages has scripts in C# too. Only those of the game itself count."""
    from .scenes import _walk

    return any(project.glob("*.csproj")) or any(path.suffix == ".cs" and "addons" not in path.relative_to(project).parts for path in _walk(project))


_FOLDER = engine.STATE / "godot_dotnet" / engine.UPSTREAM["godot"]["tag"]


def _pin() -> dict[str, str] | None:
    return engine.UPSTREAM["godot"]["downloads_dotnet"].get(f"{engine.host()}-{engine.machine()}")


def is_there() -> bool:
    """Whether 'setup --dotnet' was done."""
    pin = _pin()
    return pin is not None and (_FOLDER / pin["executable"]).is_file()


def setup(result: Result) -> None:
    """Downloads the official .NET version of Godot. It is only used for games with scripts in C#."""
    pin = _pin()
    if pin is None:
        raise Stop("no_download", f"There is no pinned download for {engine.host()} {engine.machine()}.", "Install the .NET version of Godot 4.8 yourself and set BOULDERCAT_ENGINE to its path.")
    target = engine.fetch(pin, _FOLDER, "engine/upstream.json")
    result.data["engine"] = {"path": str(target), "kind": "godot", "version": engine.version(target)}
    result.data["dotnet"] = sdk()
    try:
        engine.find()
    except Stop:
        engine.remember("godot", target)  # It runs every other game too.
    if result.data["dotnet"] is None:
        result.problems += missing_sdk().problems


def engine_for(given: str | None, project: Path) -> str:
    """The engine that can run this game: --engine and the like, or for a game in C# the one of 'setup --dotnet'."""
    if not used(project):
        return engine.find(given)["path"]
    try:
        chosen = engine.find(given)["path"]
        if ".mono." in engine.version(chosen):
            return chosen
    except Stop as stop:
        if stop.code != "engine_not_found" or given:
            raise
    found = _pin()
    if found and (target := _FOLDER / found["executable"]).is_file():
        return str(target)
    raise Stop("dotnet_engine_missing", "This game has scripts in C#, and only the .NET version of Godot can run those.", "./bouldercat setup --dotnet" if found else "Install the .NET version of Godot 4.8 yourself and set BOULDERCAT_ENGINE to its path.")


def sdk() -> str | None:
    """The newest .NET SDK of this computer that is new enough."""
    try:
        listed = _dotnet("--list-sdks", timeout=60).stdout
    except (OSError, subprocess.TimeoutExpired):
        return None
    versions = [line.split(" ")[0] for line in listed.splitlines() if line[:1].isdigit()]
    fitting = [v for v in versions if int(v.split(".")[0]) >= SDK]
    return max(fitting, key=lambda v: [int(n) for n in re.findall(r"\d+", v)[:3]]) if fitting else None


def missing_sdk() -> Stop:
    return Stop("dotnet_missing", f"Scripts in C# are compiled with the .NET SDK {SDK} or newer, and it isn't on this computer.", f"It is free: {_INSTALL.get(engine.host(), _INSTALL['linux'])}. Or see https://dotnet.microsoft.com/download")


def environment(path: str = "") -> dict[str, str]:
    """For the compiler: no reports to its maker, messages in English, no process that stays, and the packages of this engine."""
    source = _packages(path) if path else None
    return {
        "DOTNET_CLI_TELEMETRY_OPTOUT": "1", "DOTNET_NOLOGO": "1", "DOTNET_GENERATE_ASPNET_CERTIFICATE": "false", "DOTNET_CLI_UI_LANGUAGE": "en", "MSBUILDDISABLENODEREUSE": "1",
        "NUGET_PACKAGES": os.environ.get("NUGET_PACKAGES") or str(Path.home() / ".nuget" / "packages"),  # The import and the export run with another home.
        **({"NUGET_COMMON_APPLICATION_DATA": str(source)} if source else {}),
    }


def _dotnet(*arguments: str, timeout: float, cwd: Path | None = None, path: str = "") -> subprocess.CompletedProcess[str]:
    return engine.run([shutil.which("dotnet") or "dotnet", *arguments], cwd=cwd, stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout, env={**os.environ, **environment(path)})


def compile(path: str, project: Path, result: Result, timeout: float, *, whole: bool = False) -> tuple[Path, bytes]:
    """The engine loads what comes out, so without this a game runs with the scripts of last time. Gives the .csproj and what is in it.
    With whole also what didn't change, because the compiler tells a warning only when it reads the file."""
    if sdk() is None:
        raise missing_sdk()
    file = _project_file(project, result)
    before = file.read_bytes()
    try:
        done = _dotnet("build", str(file), "-c", "Debug", "-v", "quiet", "-nologo", "-clp:NoSummary", *(["--no-incremental"] if whole else []), timeout=timeout, cwd=project, path=path)
    except subprocess.TimeoutExpired:
        raise Stop("timeout", f"The C# compiler took longer than {timeout:.0f} seconds.", "Pass --timeout.", 1) from None
    problems = list(_told(done.stdout + "\n" + done.stderr, path, project))
    errors = [p for p in problems if p["severity"] == "error"]
    if errors:
        raise Stop("csharp_error", "The scripts can't be compiled.", exit_code=1, problems=errors)
    if done.returncode != 0:
        raise Stop("dotnet_failed", f"dotnet build failed: {(done.stdout + done.stderr).strip()[-600:]}", exit_code=1)
    result.problems += [p for p in problems if p.get("file", "").endswith(".cs") and not p["file"].startswith("res://addons/")]
    return file, before


def _packages(path: str) -> Path | None:
    """The engine has the packages that a game in C# needs with it. So the first time works without a network too."""
    folder = next((f for f in (Path(path).parent / "GodotSharp", Path(path).parent.parent / "Resources" / "GodotSharp") if f.is_dir()), None)
    if folder is None:
        return None
    settings = engine.STATE / "nuget"
    file = settings / "NuGet" / "Config" / "bouldercat.config"
    text = f'<?xml version="1.0" encoding="utf-8"?>\n<configuration>\n  <packageSources>\n    <add key="Godot" value="{folder / "Tools" / "nupkgs"}" />\n  </packageSources>\n</configuration>\n'
    if not file.is_file() or file.read_text(encoding="utf-8") != text:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text, encoding="utf-8")
    return settings


def _project_file(project: Path, result: Result) -> Path:
    """The .csproj of the game. The engine looks for one name only, and makes it when a person adds the first script in the editor."""
    config = project / "project.godot"
    text = config.read_text(encoding="utf-8")
    chosen = re.search(r'^project/assembly_name="((?:[^"\\]|\\.)+)"', text, re.M)
    there = sorted(project.glob("*.csproj"))
    if chosen:
        name = re.sub(r"\\(.)", r"\1", chosen[1])
    else:
        found = re.search(r'^config/name="((?:[^"\\]|\\.)*)"', text, re.M)
        name = re.sub(r'[:*?"<>|/\\]', "-", re.sub(r"\\(.)", r"\1", found[1]).strip() if found else "") or "UnnamedProject"
    file = project / f"{name}.csproj"
    if file.is_file():
        return file
    if there:
        raise Stop("csharp_other_name", f"The engine looks for {file.name}, and the game has {', '.join(p.name for p in there)}.", f'In project.godot, below [dotnet]: project/assembly_name="{there[0].stem}"', 1)
    version = engine.UPSTREAM["godot"]["tag"].split("-")[0]
    file.write_text(_PROJECT.format(version=version if version.count(".") > 1 else f"{version}.0", sdk=SDK, space=re.sub(r"\W", "", name.title()) or "Game"), encoding="utf-8")
    if not chosen:
        line = f"project/assembly_name={json.dumps(name, ensure_ascii=False)}\n"
        text = re.sub(r"^\[dotnet\]\n+", lambda m: m[0] + line, text, count=1, flags=re.M) if re.search(r"^\[dotnet\]$", text, re.M) else f"{text.rstrip()}\n\n[dotnet]\n\n{line}"
        config.write_text(text, encoding="utf-8")
    result.data["made"] = [file.name, write_solution(project)]
    return file


def write_solution(project: Path) -> str:
    """The .sln that the editor and an export want next to the .csproj."""
    file = _project_file(project, Result("export"))
    solution = file.with_suffix(".sln")
    if not solution.is_file():
        own = str(uuid.uuid5(uuid.NAMESPACE_URL, file.stem)).upper()
        kinds = ("Debug", "ExportDebug", "ExportRelease")
        lines = [
            "Microsoft Visual Studio Solution File, Format Version 12.00", "# Visual Studio 2012", f'Project("{{FAE04EC0-301F-11D3-BF4B-00C04F79EFBC}}") = "{file.stem}", "{file.name}", "{{{own}}}"', "EndProject", "Global",
            "\tGlobalSection(SolutionConfigurationPlatforms) = preSolution", *(f"\t\t{k}|Any CPU = {k}|Any CPU" for k in kinds), "\tEndGlobalSection",
            "\tGlobalSection(ProjectConfigurationPlatforms) = postSolution", *(f"\t\t{{{own}}}.{k}|Any CPU.{what} = {k}|Any CPU" for k in kinds for what in ("ActiveCfg", "Build.0")), "\tEndGlobalSection", "EndGlobal",
        ]
        solution.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return solution.name


def _told(text: str, path: str, project: Path) -> Iterator[dict[str, Any]]:
    lines = {(m["file"], m["line"], m["code"], m["message"]): m for line in text.splitlines() if (m := _LINE.match(line))}
    unfinished = {m["file"] for m in lines.values() if m["code"] == "GD0001"}
    for found in lines.values():
        if found["file"] in unfinished and re.search(r"\.(?:SignalName|MethodName|PropertyName)' does not contain", found["message"]):
            continue  # The engine makes these, but not without partial.
        p: dict[str, Any] = {"severity": found["severity"], "code": f"csharp_{found['severity']}", "message": f"{found['message'].rstrip('.')}. ({found['code']})"}
        file = inside(found["file"] or "", project)
        if file:
            p["file"] = file
        if found["line"]:
            p["line"] = int(found["line"])
        if hint := _hint(found["code"], found["message"], path, project / file[6:] if file else None):
            p["hint"] = hint
        yield p


def inside(file: str, project: Path) -> str:
    """The res:// path of a file, or nothing for one that isn't of the game: of the engine, or made by the compiler."""
    try:
        path = Path(file)
        path = path if path.is_absolute() else project / path
        parts = path.relative_to(project).parts
    except ValueError:
        try:
            parts = path.resolve().relative_to(project.resolve()).parts
        except (ValueError, OSError):
            return ""
    return "" if not parts or parts[0].startswith(".") else "res://" + "/".join(parts)


_HINTS = {
    "CS0246": "Is there a line 'using Godot;' at the top? And is the name right?",
    "GD0001": "Write 'public partial class': the engine adds a part of its own.",
    "GD0002": "Write 'partial' for the class around it too.",
    "NU1301": "The package could not be fetched. Is there a network, and may it reach api.nuget.org?",
}


def _hint(code: str, message: str, path: str, file: Path | None) -> str:
    found = _UNKNOWN.search(message)
    if found:
        name = found["name"] or found["bare"]
        own = {value for kind, value, _ in tokens(file.read_text(encoding="utf-8-sig", errors="replace")) if kind == "word" and len(value) > 2} - {name} if found["bare"] and file else set()
        meant = _in_csharp(name, path, own)
        if meant:
            return f"Did you mean {meant}?"
    return _HINTS.get(code, "")


def _in_csharp(name: str, path: str, own: set[str]) -> str:
    """The engine's names go with capitals in C#: MoveAndSlide, not move_and_slide. Otherwise it is mostly a name of the file itself."""
    from . import api
    from .scenes import near

    known = {pascal(n) for some in api.names(path) for n in some}
    asked = pascal(name)
    return asked if asked in known and asked != name else near(name, own) or near(asked, known)


def pascal(name: str) -> str:
    """How C# calls it: MoveAndSlide for move_and_slide, _PhysicsProcess for _physics_process."""
    return "_" * name.startswith("_") + "".join(part[:1].upper() + part[1:] for part in name.split("_"))


# --------------------------------------------------------------------------------------------------------------------------
# What stands in a script, for the same checks as in GDScript. The compiler doesn't know the scenes.

_TOKEN = re.compile(
    r'(?P<skip>//[^\n]*|/\*.*?\*/|^[ \t]*#[^\n]*)|(?P<filled>(?:\$@|@\$|\$)"(?:[^"\\]|\\.|"")*"|\$+"""+.*?"""+)|(?P<text>"""+.*?"""+|@"(?:[^"]|"")*"|"(?:[^"\\\n]|\\.)*")'
    r"|(?P<sign>'(?:[^'\\]|\\.[^']*)'|[^\s\w])|(?P<word>@?\w+)", re.S | re.M)
_ACTIONS = {pascal(name): count for name, count in ACTIONS.items()}
_LOADS = {"Load", "LoadThreadedRequest", "ChangeSceneToFile"}
_NO_TYPE = {"return", "new", "await", "else", "throw", "in", "is", "as", "case", "yield", "goto", "typeof", "nameof"}


def tokens(text: str) -> Iterator[tuple[str, str, int]]:
    line, at = 1, 0
    for m in _TOKEN.finditer(text):
        line += text.count("\n", at, m.start())
        at = m.start()
        if m.lastgroup != "skip":
            yield str(m.lastgroup), m[0], line
        if m.lastgroup == "filled":
            for start, end in _holes(m[0]):
                yield from ((kind, value, line + m[0].count("\n", 0, start) + n - 1) for kind, value, n in tokens(m[0][start:end]))


def _holes(text: str) -> Iterator[tuple[int, int]]:
    """In $"{lives} left": where the code in it begins and ends."""
    depth, start = 0, 0
    for i, c in enumerate(text):
        if c == "{":
            depth += 1
            if depth == 1:
                start = i + 1
        elif c == "}" and depth:
            depth -= 1
            if depth == 0 and i > start:
                yield start, i


def plain(value: str) -> str:
    """What a text in C# holds. Of one that is filled in, the text around that."""
    value = value.lstrip("$")
    if value.startswith("@"):
        return value.lstrip("@$")[1:-1].replace('""', '"')
    if value.startswith('"""'):
        return value.strip('"').strip()
    return re.sub(r"\\(.)", lambda m: {"n": "\n", "t": "\t"}.get(m[1], m[1]), value[1:-1], flags=re.S)


def read(text: str) -> Script:
    script = Script()
    all_of = [("", "", 0)] * 3 + list(tokens(text)) + [("", "", 0)] * 12
    used: set[int] = set()
    signal = False
    for i in range(3, len(all_of) - 12):
        kind, value, line = all_of[i]
        if kind in ("text", "filled"):
            if i not in used:
                script.texts.add(plain(value))
            continue
        if kind != "word":
            continue
        value = value.lstrip("@")
        signal = signal or value == "delegate" and all_of[i + 1][1] not in ("(", "{")
        script.words |= {value, snake(value)}
        before, after = all_of[i - 1][1], all_of[i + 1][1]
        if value in ("Instantiate", "Duplicate"):
            script.instantiates = True
        if after == "=" != all_of[i + 2][1]:
            script.sets |= {value, snake(value)}
        elif after == "(" and (all_of[i - 1][0] == "word" and before not in _NO_TYPE or before in (">", "]")):
            if not signal:
                script.functions[value] = line  # A type and a name: here it is made.
            script.words.discard(value)
            signal = False
            continue
        at = i + 1
        if after == "<":  # GetNode<Label>("Score")
            while all_of[at][1] not in (">", "(", ";", ""):
                at += 1
            at += 1
        if all_of[at][1] != "(" or value not in _ACTIONS and value not in _LOADS and value not in ("GetNode", "AddAction"):
            continue
        for n in range(_ACTIONS.get(value, 1)):
            here = at + 1 + 2 * n
            if all_of[here][0] != "text" or all_of[here + 1][1] not in (",", ")"):
                if value == "AddAction":
                    script.adds.add("?")
                break
            name = plain(all_of[here][1])
            if value in _ACTIONS:
                script.actions.append((name, line))
            elif value == "AddAction":
                script.adds.add(name)
            elif value in _LOADS:
                script.loads.append((name, line))
                used.add(here)
            elif before != "." or all_of[i - 2][1] == "this":
                script.nodes.append((name, line))
                used.add(here)
    return script


_KIND_OF_TYPE = r"(?:class|struct|interface|enum|record(?:[ \t]+(?:class|struct))?)"
_TYPE = re.compile(rf"\b{_KIND_OF_TYPE}[ \t]+([A-Za-z_]\w*)|\bdelegate[ \t]+[\w.<>\[\],? \t]+?[ \t]+(\w+)[ \t]*\(")
_FIRST_CLASS = re.compile(r"\bclass[ \t]+(\w+)(?:<[^>{]*>)?(?:\s*:\s*([\w.]+))?[^{;]*\{")
_FOR_OTHERS = re.compile(r"\b(\w+)(?:<[^>(]*>)?[ \t]*\([ \t]*this[ \t]")  # node.Shake(), made in a static class that nobody names.
_MEMBER = re.compile(
    r"^[ \t]*(?P<notes>(?:\[[^\n]*?\]\s*)*)(?P<how>(?:(?:public|private|protected|internal|static|override|readonly|const|abstract|virtual|async|new|sealed|partial|required|event|extern|unsafe|volatile)[ \t]+)*)"
    rf"(?:(?P<inner>{_KIND_OF_TYPE})[ \t]+(?P<type>\w+)|(?P<signal>delegate[ \t]+)?(?:[A-Za-z_][\w.]*(?:<[^;(){{}}=\n]*>)?(?:\[[, ]*\])*\??[ \t]+)?(?P<name>\w+)(?:<\w+>)?[ \t]*(?P<next>\(|=>|[;={{]|$))", re.M)
_NO_MEMBER = {"get", "set", "init", "return", "if", "for", "foreach", "while", "switch", "using", "namespace", "else", "where", "base", "this", "add", "remove"}


def bare(text: str) -> str:
    """Without what is in texts and comments. Everything else stays in its place."""

    def blank(m: re.Match[str]) -> str:
        if m.lastgroup not in ("skip", "text", "filled") and m[0][0] != "'":
            return m[0]
        empty = list(re.sub(r"[^\n]", " ", m[0]))
        for start, end in _holes(m[0]) if m.lastgroup == "filled" else ():
            empty[start:end] = re.sub(r"[{};]", " ", bare(m[0][start:end]))
        return "".join(empty)

    return _TOKEN.sub(blank, text)


def types(text: str) -> set[str]:
    """What others can use of a file by name: its types, and functions that seem to be of another class."""
    text = bare(text)
    return {m[1] or m[2] for m in _TYPE.finditer(text)} | set(_FOR_OTHERS.findall(text))


def of_class(text: str) -> tuple[str, str]:
    """The name of the class for the engine, and what it extends."""
    found = _FIRST_CLASS.search(bare(text))
    return (found[1], (found[2] or "").removeprefix("Godot.")) if found else ("", "")


def members(text: str) -> Iterator[tuple[str, str, int, str, str]]:
    """Of the first class in a file: kind, name, line, how it is written, and what the comment above it says. The kinds are those of GDScript."""
    plain_code = bare(text)
    first = _FIRST_CLASS.search(plain_code)
    if not first:
        return
    depth, body = 0, []
    for c in plain_code[first.end():]:  # What is inside a function or another class doesn't count.
        depth -= c == "}"
        if depth < 0:
            break
        body.append(c if depth == 0 or c in "\n{}" and depth == (c == "}") else "\n" if c == "\n" else " ")
        depth += c == "{"
    lines = text.split("\n")
    for m in _MEMBER.finditer("".join(body)):
        name = m["type"] or m["name"]
        if name in _NO_MEMBER or not m["next"] and not m["type"]:
            continue
        start = first.end() + m.end("how")
        line = text.count("\n", 0, first.end() + m.start("type" if m["type"] else "name")) + 1
        kind = "enum" if m["inner"] == "enum" else "class" if m["inner"] else "signal" if m["signal"] else "func" if m["next"] == "(" else "export" if re.search(r"\bExport\b", m["notes"]) else "const" if "const" in m["how"] else "var"
        end = min((e for sign in ("{", ";", "=>") if (e := plain_code.find(sign, start)) >= 0), default=len(text))
        written = re.sub(r"\s+", " ", text[start:end]).strip()
        if kind == "enum":
            start = first.end() + m.start("type")
            written = re.sub(r"\s+", " ", text[start:plain_code.find("}", start) + 1])
        if kind == "signal":
            name = name.removesuffix("EventHandler")
            written = name + written[written.find("("):]
        yield kind, name, line, written if len(written) <= 140 else written[:137] + "...", _comment(lines, line)


def _comment(lines: list[str], line: int) -> str:
    found: list[str] = []
    at = line - 2
    while at >= 0 and (lines[at].strip().startswith("//") or not found and lines[at].strip().startswith("[")):
        if lines[at].strip().startswith("//"):
            found.insert(0, re.sub(r"</?\w[^>]*>", "", lines[at].strip().lstrip("/")).strip())
        at -= 1
    return re.split(r"(?<=[.!?])\s", " ".join(found).strip(), maxsplit=1)[0][:160]
