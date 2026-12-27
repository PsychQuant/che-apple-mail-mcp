#!/usr/bin/env python3
"""#796: server.json names the release, and release.sh stops before the tag when it does not."""
import copy
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
ENTRY = json.loads((ROOT / "server.json").read_text(encoding="utf-8"))
ADDRESS = "https://example.org/owner/repo/releases/download/v{0}/{1}"


def entry(version="9.8.7", file_name="Server"):
    made = copy.deepcopy(ENTRY)
    made["version"] = version
    made["packages"] = [dict(ENTRY["packages"][0], version=version, identifier=ADDRESS.format(version, file_name))]
    return made


def release_block():
    """The check as release.sh ships it, from its `if !` to its `fi`, and the text before and after it."""
    text = (ROOT / "scripts/release.sh").read_text(encoding="utf-8")
    found = list(re.finditer(r"^if ! python3 scripts/check-server-json\.py .*?^fi$", text, flags=re.S | re.M))
    if len(found) != 1:
        raise AssertionError(f"release.sh holds the server.json check {len(found)} times, not once")
    return text[:found[0].start()], found[0].group(), text[found[0].end():]


class ServerJsonTests(unittest.TestCase):

    def setUp(self):
        temp = tempfile.TemporaryDirectory(prefix="server-json-")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "scripts").mkdir()
        shutil.copy2(ROOT / "scripts/check-server-json.py", self.root / "scripts")

    def write(self, value):
        text = value if isinstance(value, str) else json.dumps(value)
        (self.root / "server.json").write_text(text, encoding="utf-8")

    def check(self, value, version="9.8.7"):
        self.write(value)
        return subprocess.run([sys.executable, "scripts/check-server-json.py", version], cwd=self.root,
                              capture_output=True, text=True, timeout=30)

    def test_the_repository_entry_names_the_newest_release(self):
        newest = subprocess.run([sys.executable, str(ROOT / "scripts/changelog.py"), "newest", str(ROOT / "CHANGELOG.md")],
                                capture_output=True, text=True, check=True).stdout.strip()
        done = subprocess.run([sys.executable, str(ROOT / "scripts/check-server-json.py"), newest, str(ROOT / "server.json")],
                              capture_output=True, text=True, timeout=30)
        self.assertEqual(done.returncode, 0, done.stderr)

    def test_an_entry_that_agrees_passes(self):
        for name in ("Server", "server-9.8.7.mcpb"):
            done = self.check(entry(file_name=name))
            self.assertEqual((done.returncode, done.stderr), (0, ""))

    def test_every_place_that_states_the_version_is_compared(self):
        def changed(change):
            made = entry()
            change(made)
            return made
        package = lambda key, value: lambda e: e["packages"][0].__setitem__(key, value)
        second = lambda e: e["packages"].append(dict(e["packages"][0], version="9.8.6"))
        cases = {
            "version is '9.8.6'": changed(lambda e: e.__setitem__("version", "9.8.6")),
            "version is '9.8.7\\n'": changed(lambda e: e.__setitem__("version", "9.8.7\n")),
            "version is '9.8.7\\x00'": changed(lambda e: e.__setitem__("version", "9.8.7\0")),
            "version is None": changed(lambda e: e.pop("version")),
            "packages[0].version is '9.8.6'": changed(package("version", "9.8.6")),
            "packages[0].version is None": changed(lambda e: e["packages"][0].pop("version")),
            "packages[1].version is '9.8.6'": changed(second),
            "the release tag in packages[0].identifier is '9.8.6'": changed(package("identifier", ADDRESS.format("9.8.6", "Server"))),
            "the release tag in packages[0].identifier is None": changed(package("identifier", "https://example.org/Server")),
            "the file name in packages[0].identifier is '9.8.6'": changed(package("identifier", ADDRESS.format("9.8.7", "server-9.8.6.mcpb"))),
            "the file name in packages[0].identifier is '9.8.7-rc.1'": changed(package(
                "identifier", ADDRESS.format("9.8.7", "server-9.8.7-rc.1.mcpb"))),
            "packages is missing or empty": changed(lambda e: e.__setitem__("packages", [])),
        }
        for message, value in cases.items():
            with self.subTest(message):
                done = self.check(value)
                self.assertEqual(done.returncode, 1, done.stderr)
                self.assertEqual(len(done.stderr.splitlines()), 1, done.stderr)
                self.assertIn(message, done.stderr)

    def test_a_tag_outside_the_path_is_not_the_release_tag(self):
        # A client does not send the fragment, and what a query says is not where the file is.
        for address in ("https://example.org/o/r/releases/latest/download/Server#/releases/download/v9.8.7/Server",
                        "https://example.org/Server?from=/releases/download/v9.8.7/Server", "https://[broken/x",
                        ADDRESS.format("9.8.7", "../v9.8.6/Server"), ADDRESS.format("9.8.7", "")):
            made = entry()
            made["packages"][0]["identifier"] = address
            with self.subTest(address):
                done = self.check(made)
                self.assertEqual(done.returncode, 1, done.stderr)
                self.assertIn("the release tag in packages[0].identifier is None", done.stderr)

    def test_a_file_that_cannot_be_read_fails(self):
        for text in ("{", "[]"):
            self.assertNotEqual(self.check(text).returncode, 0)
        (self.root / "server.json").unlink()
        done = subprocess.run([sys.executable, "scripts/check-server-json.py", "9.8.7"], cwd=self.root,
                              capture_output=True, text=True, timeout=30)
        self.assertEqual(done.returncode, 2)
        self.assertIn("could not read server.json", done.stderr)

    def test_release_sh_stops_before_the_tag(self):
        before, block, after = release_block()
        self.assertNotRegex(before, r"(?m)^git tag -a ")
        self.assertRegex(after, r"(?m)^git tag -a ")
        script = ('set -euo pipefail\ndie() {\n    echo "error: $*" >&2\n    exit 1\n}\nVERSION_NO_V=9.8.7\n'
                  + block + "\necho reached\n")
        for value, passes in ((entry(), True), (entry("9.8.6"), False)):
            self.write(value)
            done = subprocess.run(["/bin/bash", "-c", script], cwd=self.root, capture_output=True, text=True, timeout=30)
            self.assertEqual(done.returncode == 0, passes, done.stderr)
            self.assertEqual("reached" in done.stdout, passes)
            self.assertEqual("server.json does not match '9.8.7'" in done.stderr, not passes, done.stderr)


if __name__ == "__main__":
    unittest.main()
