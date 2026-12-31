"""Things that have to stay true about the files in this repository. Needs no engine."""

import json
import re
import subprocess
import sys
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(REPO / "tools"))
import release  # noqa: E402
from bouldercat import __version__, cli, docs, mcp  # noqa: E402

PICTURES_AND_FONTS = {".png", ".ico", ".gif", ".webp", ".woff2"}


def files() -> list[Path]:
    listed = subprocess.run(["git", "ls-files", "-co", "--exclude-standard", "-z"], cwd=REPO, capture_output=True, text=True, check=True).stdout
    return [REPO / name for name in listed.split("\0") if name and (REPO / name).is_file()]


class Repository(unittest.TestCase):
    def test_switches_match_the_source(self) -> None:
        source = (REPO / "engine" / "upstream.patch").read_text(encoding="utf-8") + "".join(p.read_text(encoding="utf-8") for p in (REPO / "engine" / "src").rglob("*") if p.is_file())
        found = dict(re.findall(r'BcSwitch[ a-z_]*\("([a-z0-9_]+)", ([^)]+)', source))
        listed = {f["name"]: f["default"] for f in json.loads((REPO / "engine" / "features.json").read_text(encoding="utf-8"))["features"]}
        self.assertEqual(set(found), set(listed))
        for name, default in found.items():
            if default in ("true", "false"):
                self.assertEqual(default == "true", listed[name], name)

    def test_no_binaries(self) -> None:
        for path in files():
            if b"\0" in path.read_bytes()[:8000]:
                self.assertIn(path.suffix, PICTURES_AND_FONTS, f"{path} is a binary")

    def test_no_paths_of_a_person(self) -> None:
        wrong = re.compile(r"[A-Z]:\\+Users\\|/home/[a-z]+/|/Users/[a-z]+/|claude\.ai/code/session", re.IGNORECASE)
        for path in files():
            if path.suffix not in PICTURES_AND_FONTS and path != Path(__file__).resolve():
                self.assertIsNone(wrong.search(path.read_text(encoding="utf-8")), path)

    def test_links_in_the_documentation(self) -> None:
        for path in files():
            if path.suffix != ".md":
                continue
            for target in re.findall(r"\]\(([^)#\s]+)", path.read_text(encoding="utf-8")):
                if "://" not in target:
                    self.assertTrue((path.parent / target).exists(), f"{path.name} links to {target}")

    def test_pages_named_in_scripts(self) -> None:
        for path in files():
            if path.suffix in (".gd", ".gdshader", ".gdshaderinc", ".py") and path.parts[len(REPO.parts)] in ("addons", "runtime", "templates", "tools"):
                for target in re.findall(r"\bdocs/[\w/-]+\.md", path.read_text(encoding="utf-8")):
                    self.assertTrue((REPO / target).exists(), f"{path.name} names {target}")

    def test_files_named_in_agents(self) -> None:
        for target in re.findall(r"`((?:docs|schemas|site)/[^`\s]*)`", (REPO / "AGENTS.md").read_text(encoding="utf-8")):
            self.assertTrue((REPO / target).exists(), target)

    def test_actions_are_pinned(self) -> None:
        for path in (REPO / ".github" / "workflows").glob("*.yml"):
            for used in re.findall(r"uses: (\S+)", path.read_text(encoding="utf-8")):
                self.assertRegex(used, r"@[0-9a-f]{40}$", path.name)

    def test_every_command_is_in_the_readme(self) -> None:
        readme = (REPO / "README.md").read_text(encoding="utf-8")
        for name in cli.parser()._subparsers._group_actions[0].choices:  # type: ignore[union-attr]
            self.assertIn(f"`{name}`", readme)

    def test_sections_fit_in_a_small_context(self) -> None:
        for section in docs.sections():
            self.assertLess(len(section["text"]), 5000, section["id"])
        self.assertLess(len((REPO / "AGENTS.md").read_text(encoding="utf-8")), 5000)
        self.assertLess(len(json.dumps(mcp.LISTED)), 18300)

    def test_every_problem_code_is_explained(self) -> None:
        codes: set[str] = set()
        for path in [*(REPO / "tools/bouldercat").glob("*.py"), *(REPO / "runtime").glob("*.gd"), REPO / "addons/bouldercat/talk.gd"]:
            text = path.read_text(encoding="utf-8")
            codes |= set(re.findall(r'(?:Stop|problem|_problem|_add|_wrong_input|_wrong|_fail|warn)\(\s*"([a-z_]+)"', text))
            codes |= set(re.findall(r'"code": "([a-z_]+)"', text)) | set(re.findall(r'"(?:error|warning)", "([a-z_]+)"', text))
            codes |= set(re.findall(r'"[A-Z ]+": "([a-z_]+)"', text)) if path.name == "project.py" else set()
        self.assertGreater(len(codes), 90)
        explained = set().union(*(re.findall(r"`([a-z_]+)`", path.read_text(encoding="utf-8")) for path in (REPO / "docs").glob("*.md")))
        self.assertEqual(sorted(codes - explained - {"file", "line"}), [])  # Those are no codes.

    def test_classes_inside_our_scripts_have_names_of_their_own(self) -> None:
        """A game with `class_name Cell` would break a script of the add-on that has a class Cell inside."""
        for path in [*(REPO / "addons").rglob("*.gd"), *(REPO / "runtime").glob("*.gd")]:
            for name in re.findall(r"^class (\w+)", path.read_text(encoding="utf-8"), re.MULTILINE):
                self.assertTrue(name.startswith("_"), f"{path.name}: call it _{name}")
            for name in re.findall(r"^class_name (\w+)", path.read_text(encoding="utf-8"), re.MULTILINE):
                self.assertTrue(name.startswith("Bc"), f"{path.name}: {name}")

    def test_shared_results(self) -> None:
        for path in (REPO / "results").glob("*.json"):
            result = json.loads(path.read_text(encoding="utf-8"))
            self.assertTrue(result["model"] and result["date"] and result["agent"], path.name)
            self.assertEqual(result["solved"], sum(r["solved"] for r in result["results"]), path.name)

    def test_npm_package_has_the_same_version(self) -> None:
        self.assertEqual(json.loads((REPO / "package.json").read_text(encoding="utf-8"))["version"], __version__)

    def test_a_release_gets_its_number_and_text(self) -> None:
        log = "# Changelog\n\n## Unreleased\n\n- New thing.\n\n## 0.2.0 (2026-12-30)\n\n- Older.\n"
        self.assertEqual((release.following("0.2.1", "- New thing."), release.following("0.2.1", "")), ("0.3.0", "0.2.2"))
        made = release.with_heading(log, "0.3.0", "2026-12-31")
        self.assertEqual([release.section(made, t) for t in ("Unreleased", "0.3.0", "0.2.0")], ["", "- New thing.", "- Older."])
        self.assertEqual(release.with_heading(made, "0.3.0", "2027-01-01"), made)
        self.assertEqual(release.section(release.with_heading(made, "0.3.1", "2027-01-01"), "0.3.1"), "Small repairs.")
        self.assertLess(release.numbers("v0.9.0"), release.numbers("v0.10.0"))
        self.assertIn("\n## Unreleased\n", (REPO / "CHANGELOG.md").read_text(encoding="utf-8"))

    def test_mcp_registry_describes_the_npm_package(self) -> None:
        package = json.loads((REPO / "package.json").read_text(encoding="utf-8"))
        server = json.loads((REPO / "server.json").read_text(encoding="utf-8"))
        self.assertEqual(server["name"], package["mcpName"])
        self.assertEqual([server["version"], server["packages"][0]["version"]], [package["version"]] * 2)
        self.assertLessEqual(len(server["description"]), 100)

    def test_templates_match_the_mcp_tool(self) -> None:
        tool = next(t for t in mcp.TOOLS if t["name"] == "new")
        self.assertEqual(sorted(tool["inputSchema"]["properties"]["template"]["enum"]), sorted(p.name for p in (REPO / "templates").iterdir()))


if __name__ == "__main__":
    unittest.main()
