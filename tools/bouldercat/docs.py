"""Searching the documentation, in pieces that fit in a small context window."""

from __future__ import annotations

import re
from typing import Any

from .result import REPO, Result


def sections() -> list[dict[str, Any]]:
    found = []
    for path in [REPO / "AGENTS.md", *sorted((REPO / "docs").rglob("*.md"))]:
        name = path.relative_to(REPO).as_posix()
        parts = re.split(r"(?m)^(?=#{1,3} )", re.sub(r"(?ms)^```.*?^```", lambda m: m[0].replace("\n#", "\n\0#"), path.read_text(encoding="utf-8")))
        for part in parts:
            part = part.replace("\0", "").strip()
            if part.startswith("#"):
                title, _, body = part.partition("\n")
                found.append({"id": f"{name}#{re.sub(r'[^a-z0-9]+', '-', title.lstrip('# ').lower()).strip('-')}", "title": title.lstrip("# "), "text": body.strip()})
    return found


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
    wanted = [w for w in re.findall(r"[a-z0-9_]+", words.lower()) if len(w) > 1]
    scored = []
    for s in everything:
        title, text = (s["id"] + " " + s["title"]).lower(), s["text"].lower()
        score = sum(5 * (w in title) + min(text.count(w), 5) for w in wanted)
        hits = sum(w in title or w in text for w in wanted)
        if hits:
            scored.append((hits, score / (1 + len(text) / 4000), s))
    scored.sort(key=lambda x: (-x[0], -x[1]))
    result.data["sections"] = [{**s, "text": s["text"][:3000]} for _, _, s in scored[:limit]]
    if not scored:
        result.problem("nothing_found", f"Nothing found about '{words}'.", severity="warning", hint="Leave out the words to get the list of all sections.")
