#!/usr/bin/env python3
"""#796: README's Performance & Storage table has a row for every tool that reads local data first.

The names come from `MailToolRoute.localFirst`, the server's own list. Nothing about what a row says is checked.
"""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]


def local_first():
    source = (ROOT / "Sources/CheAppleMailMCP/MailAccessPolicy.swift").read_text(encoding="utf-8")
    body = re.search(r"case \.localFirst:\s*return \[(.*?)\]", source, flags=re.S)
    if body is None:
        raise AssertionError("MailToolRoute has no list for .localFirst")
    return re.findall(r'"([a-z0-9_]+)"', body.group(1))


def tabled():
    readme = (ROOT / "README.md").read_text(encoding="utf-8")
    section = readme.split("\n## Performance & Storage\n", 1)[1].split("\n## ", 1)[0]
    rows = [line for line in section.splitlines() if line.startswith("| `")]
    return [name for row in rows for name in re.findall(r"`([a-z0-9_]+)`", row.split("|")[1])]


class ReadToolTableTests(unittest.TestCase):

    def test_every_local_first_tool_has_exactly_one_row(self):
        self.assertGreater(len(local_first()), 20)
        self.assertEqual(sorted(tabled()), sorted(local_first()))


if __name__ == "__main__":
    unittest.main()
