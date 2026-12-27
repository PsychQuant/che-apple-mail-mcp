#!/usr/bin/env python3
"""Every main spec states its requirements in the shape the repository's specs use (#678).

This reads headings and keywords only. It is not `spectra validate` and does not claim to accept or reject the same
files; it catches a spec whose Requirements section holds no requirement, which is what #678 reported."""
from pathlib import Path
import os.path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPECS = ROOT / "openspec/specs"
SOP = ROOT / "plugin/commands/archive-mail.md"
# A list of the limits the version accepts, not of what it does; it uses neither SHALL nor MUST. Closed: any other
# requirement without one of the words is reported.
NO_KEYWORD = {("smart-mailboxes", "Limits this version accepts")}


def without_blocks(text):
    """Blank out HTML comments and fenced code, whose lines are not headings or requirement text.

    A comment has to start its line: a `<!--` in inline code or a table cell is text, and taking it for a comment would
    hide everything up to the next `-->`. One pass reads both, so that a `<!--` inside a fence opens nothing. As in
    Markdown, a fence may be indented by up to three spaces, is closed by one at least as long, and runs to the end of
    the text when nothing closes it."""
    kept, fence, comment = [], None, False
    for line in text.split("\n"):
        if fence:
            mark = re.fullmatch(r" {0,3}(`{3,}|~{3,})[ \t]*", line)
            if mark and mark[1][0] == fence[0] and len(mark[1]) >= len(fence):
                fence = None
            line = ""
        elif comment or re.match(r" {0,3}<!--", line):
            comment = "-->" not in line
            line = "" if comment else line.split("-->", 1)[1]
        else:
            mark = re.match(r" {0,3}(`{3,}(?=[^`]*$)|~{3,})", line)
            if mark:
                fence, line = mark[1], ""
        kept.append(line)
    return "\n".join(kept)


def split_at(marker, text):
    """Return (title, body) for each heading that starts with `marker`."""
    parts = re.split(r"^" + re.escape(marker) + r"[ \t]*([^\n]*)$", text, flags=re.M)
    return list(zip((title.strip() for title in parts[1::2]), parts[2::2]))


def structure_problems(text, spec="sample"):
    sections = split_at("## ", without_blocks(text))
    problems = [f"no `## {name}` section" for name in ("Purpose", "Requirements")
                if name not in [title for title, _ in sections]]
    requirements = split_at("### Requirement:", "".join(body for title, body in sections if title == "Requirements"))
    if not requirements:
        return problems + ["no `### Requirement:` under `## Requirements`"]
    for title, body in requirements:
        statement = re.split(r"^#### Scenario:", body, maxsplit=1, flags=re.M)[0]
        if (spec, title) not in NO_KEYWORD and not re.search(r"\b(SHALL|MUST)\b", statement):
            problems.append(f"requirement without SHALL or MUST: {title}")
        scenarios = split_at("#### Scenario:", body)
        if not scenarios:
            problems.append(f"requirement without a `#### Scenario:`: {title}")
        problems += [f"scenario without **WHEN** and **THEN**: {title} / {name}" for name, steps in scenarios
                     if "**WHEN**" not in steps or "**THEN**" not in steps]
    return problems


GOOD = """# sample Specification

## Purpose

Sample.

## Requirements

### Requirement: One

The tool SHALL do one thing.

#### Scenario: It does

- **WHEN** asked
- **THEN** it does
"""


class OpenSpecStructureTests(unittest.TestCase):
    def test_every_main_spec_has_the_structure(self):
        folders = sorted(path for path in SPECS.iterdir() if path.is_dir())
        self.assertIn("archive-mail-attachments", [path.name for path in folders])
        for folder in folders:
            with self.subTest(spec=folder.name):
                self.assertEqual(structure_problems((folder / "spec.md").read_text(encoding="utf-8"), folder.name), [])

    def test_the_check_reports_each_missing_part(self):
        self.assertEqual(structure_problems(GOOD), [])
        for text in (GOOD.replace("The tool SHALL do one thing.", "The literal `#### Scenario:` SHALL be kept."),
                     GOOD.replace("one thing.\n", "one thing.\n\n  ````md\n## Example\n```\n## Still inside\n  ````\n")):
            self.assertEqual(structure_problems(text), [])
        summary = GOOD.split("### Requirement:")[0] + "- Does one thing\n"
        broken = "\n#### Scenario: Broken\n\n- **WHEN** asked\n\n<!-- @trace\nsource: sample\n-->\n"
        cases = {
            "bullet summary, as in #678": (summary, "no `### Requirement:`"),
            "requirement only inside a code fence": (summary + "```\n### Requirement: One\n```\n", "no `### Requirement:`"),
            "requirement only inside an indented fence": (summary + "  ```md\n### Requirement: One\n  ```\n",
                                                          "no `### Requirement:`"),
            "requirement only inside a fence closed by a longer one": (
                summary + "```\n### Requirement: One\n`````\n", "no `### Requirement:`"),
            "requirement only inside a fence nothing closes": (summary + "~~~\n### Requirement: One\n",
                                                               "no `### Requirement:`"),
            "requirement only inside a comment": (summary + "<!--\n### Requirement: One\n-->\n", "no `### Requirement:`"),
            "requirement under another section": (GOOD.replace("## Requirements", "## Requirements\n\n## Notes"),
                                                  "no `### Requirement:`"),
            "no purpose": (GOOD.replace("## Purpose", "## About"), "no `## Purpose`"),
            "no SHALL or MUST": (GOOD.replace("SHALL", "can"), "SHALL or MUST"),
            "SHALL only in a scenario": (GOOD.replace("tool SHALL do", "tool does").replace("it does\n", "it SHALL\n"),
                                         "SHALL or MUST: One"),
            "one of two requirements without SHALL": (
                GOOD + GOOD.split("## Requirements\n")[1].replace("One", "Two").replace("SHALL", "can"),
                "SHALL or MUST: Two"),
            "no scenario": (GOOD.replace("#### Scenario:", "#### Case:"), "without a `#### Scenario:`"),
            "no THEN": (GOOD.replace("**THEN**", "then"), "**WHEN** and **THEN**"),
            "no THEN after a `<!--` in inline code": (GOOD + "- **AND** it keeps `<!--`\n" + broken, "One / Broken"),
            "no THEN after a `<!--` in a code fence": (GOOD + "\n```html\n<!-- open\n```\n" + broken, "One / Broken"),
        }
        for name, (text, expected) in cases.items():
            with self.subTest(name):
                problems = structure_problems(text)
                self.assertEqual(len(problems), 1, problems)
                self.assertIn(expected, problems[0])

    def test_the_attachment_link_example_is_what_the_shipped_recipe_writes(self):
        # The link depends on the folder of the Markdown file, so the scenario has to name both folders.
        block = re.search(r"<!-- archive-mail-path-recipe:start -->\s*```python\n(.*?)\n```", SOP.read_text(encoding="utf-8"),
                          re.S).group(1)
        recipe = {"__name__": "path_recipe"}
        exec(compile(block, "archive-mail.md:path", "exec"), recipe)
        spec = (SPECS / "archive-mail-attachments/spec.md").read_text(encoding="utf-8")
        steps = dict(split_at("#### Scenario:", spec))["A name with spaces and an ampersand"]
        name, email, folder = re.search(r"attachment `([^`]+)` of the email `([^`]+/[^`]+\.md)` is saved to `([^`]+)/`",
                                        steps).groups()
        safe = recipe["safe_leaf"](name)
        self.assertIn(f"named `{safe}`", steps)
        url = recipe["relative_link_url"](os.path.relpath(f"{folder}/{safe}", os.path.dirname(email)))
        self.assertIn(f"`[{recipe['markdown_label'](safe)}]({url})`", steps)


if __name__ == "__main__":
    unittest.main()
