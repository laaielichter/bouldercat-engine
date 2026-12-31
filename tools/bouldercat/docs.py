"""Searching the documentation, in pieces that fit in a small context window."""

from __future__ import annotations

import math
import re
from collections import Counter
from typing import Any

from .result import REPO, Result, as_called

# Words that say nothing about what somebody looks for.
_EMPTY = set("a about all also am an and another any anything are as at be been but by can could did do does doing done each else for from game games get gets getting give go goes going good got had has have having here how i if in into is isn it its just let like made make makes making many may me more most much must my need needs no not nothing of on one only or other our out own please shall she should so some somebody someone something than that the their them then there these they thing things this those to too up use used uses using very want wants was way we were what when where which while who why will with without work working works would you your t s don doesn ve ll re m set take support around everywhere add create write find turn put bring anymore".split())
# Other words for the same, a line for each. The first ones are how the documentation says it.
_SAME = [line.split() for line in """
save saving savegame store persist checkpoint progress slot remember highscore session
gamepad controller joystick joypad stick xbox
key keyboard input action button press control binding
enemy foe monster opponent npc bot robot villain rival
picture screenshot image shot photo
speed fast slow performance fps framerate lag optimize faster slower quick measure benchmark
stutter hitch jank freeze spike
sound audio music sfx hear noise sing
phone android mobile touch tablet apk smartphone finger
web browser html5 html itch
export release publish ship exe distribute executable finished
error bug mistake crash wrong broken problem fail exception
debug breakpoint trace inspect variable stack
jump platformer platform coyote
car race racing drive vehicle track kart
shoot shooter gun weapon bullet fps aim
language translate translation localization localisation i18n
menu pause setting option title
button ui hud interface label gui
text read font letter
ground terrain landscape hill mountain heightmap map
tree forest grass plant foliage leaf bush vegetation scatter
water ocean lake river sea swim float
weather rain snow sky fog sun cloud night daylight
camera follow cinemachine shake zoom
conversation dialog dialogue talk speech npc say
quest mission objective journal
inventory item bag loot carry backpack pickup
path navigation pathfinding navmesh route way walk wall obstacle avoid
learn train neural reinforcement policy
multiplayer online network coop lan rpc
install setup download get
rename refactor
random fuzz monkey seed chance
infinite endless procedural generate chunk
test unit assert verify regression
animation skeleton mocap motion movement recorded bone clip animate
texture material pattern
model mesh blender gltf glb obj
look style toon cartoon comic postprocess filter cel shading
docker container sandbox offline server headless xvfb
raytracing ray lumen reflection
upscale upscaler dlss fsr xess
break destroy shatter destructible explode destruction smash
crowd people thousand many horde
cave dig tunnel hole underground
road street
ability buff mana cooldown skill effect attribute
behavior behaviour statemachine state ai brain
unused dead cleanup orphan
mac macos macbook osx apple
place cover hide seat sit bench guard
rule always invariant hold true
argument parameter signature lookup
driver driving rival opponent ai
move moving relocate drag
node tree hierarchy
undefined missing unknown null nil
start begin first new beginner tutorial template
continue resume stop
invisible visible seen see appear unseen disappear
collision collide overlap detect notice
low weak old laptop slow
resolution window size aspect
""".strip().splitlines()]


def sections() -> list[dict[str, Any]]:
    found = []
    for path in [REPO / "AGENTS.md", *sorted((REPO / "docs").rglob("*.md"))]:
        name = path.relative_to(REPO).as_posix()
        parts = re.split(r"(?m)^(?=#{1,3} )", re.sub(r"(?ms)^```.*?^```", lambda m: m[0].replace("\n#", "\n\0#"), path.read_text(encoding="utf-8")))
        for part in parts:
            part = part.replace("\0", "").strip()
            if part.startswith("#"):
                title, _, body = part.partition("\n")
                found.append({"id": f"{name}#{re.sub(r'[^a-z0-9]+', '-', title.lstrip('# ').lower()).strip('-')}", "title": title.lstrip("# "), "text": as_called(body.strip())})
    return found


def pages() -> dict[str, str]:
    """Every page of the documentation with its title, the first one to read first."""
    found = {}
    for path in [REPO / "AGENTS.md", *sorted((REPO / "docs").rglob("*.md"))]:
        with path.open(encoding="utf-8") as text:
            found[path.relative_to(REPO).as_posix()] = text.readline().strip("# \n")
    return found


def _stem(word: str) -> str:
    """save, saves, saved and saving are one word here."""
    if len(word) < 4:
        return word
    for end, instead in (("ations", ""), ("ation", ""), ("ings", ""), ("ing", ""), ("iest", "y"), ("ies", "y"), ("ied", "y"), ("ed", ""), ("es", ""), ("ly", ""), ("er", ""), ("s", "")):
        if word.endswith(end) and len(word) - len(end) > 2 and not (end == "s" and word.endswith(("ss", "us"))):
            word = word[:-len(end)] + instead
            break
    if len(word) > 3 and word[-1] == word[-2] and word[-1] not in "aeiouls":  # running
        word = word[:-1]
    return word[:-1] if len(word) > 3 and word.endswith("e") else word


def _words(text: str) -> list[str]:
    """BcTerrain also counts as terrain, and move_and_slide as move and slide."""
    found = []
    for word in re.findall(r"[A-Za-z0-9_]+", text):
        parts = [p.lower() for p in re.findall(r"[A-Z]?[a-z]+|[A-Z]+(?![a-z])|\d+[a-z]*", word)]
        found += [word.lower()] if parts == [word.lower()] else [word.lower(), *parts]
    return [_stem(w) for w in found if len(w) > 1 and w not in _EMPTY]


def _search(everything: list[dict[str, Any]], words: str) -> list[dict[str, Any]]:
    """The sections in the order of how well they fit: rare words count for more, and so do those in a title."""
    counted = [Counter(_words(s["text"])) for s in everything]
    heads = [set(_words(s["title"])) for s in everything]
    titles = [head | set(_words(re.sub(r"[-/.]|#.*", " ", s["id"]))) for head, s in zip(heads, everything)]
    lengths = [sum(c.values()) for c in counted]
    middle = sum(lengths) / len(lengths)
    alike: dict[str, set[str]] = {}
    for line in _SAME:
        group = {_stem(w) for w in line}
        for word in group:
            alike.setdefault(word, set()).update(group - {word})

    def weight(word: str) -> float:
        return math.log(1 + len(everything) / (0.5 + sum(word in c or word in t for c, t in zip(counted, titles))))

    asked = dict.fromkeys(_words(words)) or dict.fromkeys(_stem(w) for w in re.findall(r"[a-z0-9_]+", words.lower()))
    scores = [0.0] * len(everything)
    for word in asked:
        known = [(word, 1.0)] + [(other, 0.6) for other in alike.get(word, ())]
        weights = {w: weight(w) * part for w, part in known if any(w in c or w in t for c, t in zip(counted, titles))}
        for n, (count, head, title, length) in enumerate(zip(counted, heads, titles, lengths)):
            scores[n] += max((v * ((1.2 + 1.2 / len(head) if w in head else 1.2 if w in title else 0) + 2.2 * count[w] / (count[w] + 0.5 + 0.7 * length / middle)) for w, v in weights.items()), default=0.0)
    # A page about something else that names everything in passing.
    for n, one in enumerate(everything):
        page = one["id"].partition("#")[0].rpartition("/")[2][:-3].lower()
        if page not in words.lower():
            scores[n] *= {"roadmap": 0.4, "unity": 0.6, "unreal": 0.6, "problems": 0.8, "agents": 0.8, "changing": 0.7, "building": 0.7, "releasing": 0.6}.get(page, 1.0)
        if page == "debugging" and re.search(r"\b(why|not|never)\b|n't\b", words.lower()):  # Something that doesn't happen.
            scores[n] *= 2.5
    order = sorted(range(len(everything)), key=lambda n: -scores[n])
    return [everything[n] for n in order if scores[n] > 0]


def docs(result: Result, words: str, limit: int) -> None:
    everything = sections()
    if not words:
        result.data["sections"] = [{"id": s["id"], "characters": len(s["text"])} for s in everything]
        result.next.append("./bouldercat docs <words>")
        return
    exact = [s for s in everything if s["id"] == words]
    if exact:
        result.data["sections"] = exact
        return
    found = _search(everything, words)
    result.data["sections"] = [{**s, "text": s["text"][:3000]} for s in found[:limit]]
    if not found:
        result.problem("nothing_found", f"Nothing found about '{words}'.", severity="warning", hint="Leave out the words to get the list of all sections.")
