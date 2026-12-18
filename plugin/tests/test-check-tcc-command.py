#!/usr/bin/env python3
"""#817: run the locate-and-run recipe of /check-tcc, as shipped, against a temporary home.

The binaries are stubs: shell scripts that answer `--version`, print a fixed report for
`--print-tcc-path`, and record every argument list they are given. No real binary runs.
"""
from pathlib import Path
import os
import re
import shutil
import subprocess
import tempfile
import unittest

PLUGIN = Path(__file__).resolve().parents[1]
COMMAND = PLUGIN / "commands/check-tcc.md"
EXTENSION_DIR = ("Library/Application Support/Claude/Claude Extensions/"
                 "local.mcpb.che-cheng.che-apple-mail-mcp/server")


def recipe() -> str:
    text = COMMAND.read_text(encoding="utf-8")
    start = "<!-- check-tcc-recipe:start -->"
    end = "<!-- check-tcc-recipe:end -->"
    if text.count(start) != 1 or text.count(end) != 1:
        raise AssertionError("the check-tcc recipe markers are not exactly one pair")
    body = text.split(start, 1)[1].split(end, 1)[0]
    blocks = re.findall(r"```bash\n(.*?)```", body, flags=re.S)
    if len(blocks) != 1:
        raise AssertionError("the check-tcc recipe is not exactly one ```bash block between its markers")
    return blocks[0]


STUB = """#!/bin/sh
printf '%s\\n' "$*" >> "{log}"
case "$1" in
  --version) printf '%s\\n' "{version}" ;;
  --print-tcc-path) printf 'REPORT from {name}\\n' ;;
esac
"""


class CheckTccRecipeTests(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def stub(self, relative_dir: str, name: str, version: str) -> Path:
        directory = self.home / relative_dir
        directory.mkdir(parents=True, exist_ok=True)
        binary = directory / "CheAppleMailMCP"
        log = self.home / f"{name}.log"
        binary.write_text(STUB.format(log=log, version=version, name=name), encoding="utf-8")
        binary.chmod(0o755)
        return log

    def run_recipe(self) -> str:
        env = {"HOME": str(self.home), "PATH": "/usr/bin:/bin"}
        done = subprocess.run(["/bin/bash", "-c", recipe()], env=env, capture_output=True,
                              text=True, timeout=60, stdin=subprocess.DEVNULL)
        self.assertEqual(done.returncode, 0, done.stderr)
        return done.stdout

    # spec-example: permission-check / Both installs reported
    def test_both_installs_reported(self):
        self.stub(EXTENSION_DIR, "desktop", "6.1.0")
        self.stub("bin", "code", "6.1.0")
        out = self.run_recipe()
        self.assertIn("=== Claude Desktop (.mcpb)", out)
        self.assertIn("=== Claude Code (~/bin)", out)
        self.assertIn("REPORT from desktop", out)
        self.assertIn("REPORT from code", out)
        self.assertLess(out.index("=== Claude Desktop"), out.index("REPORT from desktop"))
        self.assertLess(out.index("=== Claude Code"), out.index("REPORT from code"))
        self.assertNotIn("no-install", out)

    # spec-example: permission-check / 6.0.0 is not run
    def test_old_binary_is_not_run(self):
        log = self.stub("bin", "code", "6.0.0")
        out = self.run_recipe()
        self.assertIn("needs-update (version: 6.0.0)", out)
        calls = log.read_text(encoding="utf-8").splitlines()
        self.assertEqual(calls, ["--version"])
        self.assertNotIn("REPORT from code", out)

    def test_versions_are_compared_by_number(self):
        for version, runs in [("5.9.9", False), ("6.0.0", False), ("6.0.1", True), ("6.1.0", True),
                              ("10.0.0", True), ("6.10.0", True), ("7.0.0-beta.1", True),
                              ("6.0.0-dev", False), ("", False), ("garbage", False), ("6.1", False)]:
            with self.subTest(version=version):
                for leftover in self.home.iterdir():
                    if leftover.is_dir():
                        shutil.rmtree(leftover)
                    else:
                        leftover.unlink()
                log = self.stub("bin", "code", version)
                out = self.run_recipe()
                ran = "--print-tcc-path" in log.read_text(encoding="utf-8").splitlines()
                self.assertEqual(ran, runs, out)

    def test_stdin_is_closed_for_the_binary(self):
        directory = self.home / "bin"
        directory.mkdir(parents=True)
        binary = directory / "CheAppleMailMCP"
        binary.write_text("#!/bin/sh\n"
                          "case \"$1\" in --version) echo 6.1.0 ;; "
                          "*) if read line; then echo \"STDIN: $line\"; else echo NO-STDIN; fi ;; esac\n",
                          encoding="utf-8")
        binary.chmod(0o755)
        out = self.run_recipe()
        self.assertIn("NO-STDIN", out)
        self.assertNotIn("STDIN:", out)

    # spec-example: permission-check / Empty home
    def test_empty_home(self):
        out = self.run_recipe()
        self.assertIn("status: no-install", out)
        self.assertNotIn("===", out)

    def test_the_recipe_has_no_positional_placeholder(self):
        # Claude Code replaces $0, $1, ... with the command's arguments (#521).
        self.assertIsNone(re.search(r"\$(?:\d+|ARGUMENTS\[)", recipe()))


if __name__ == "__main__":
    unittest.main()
