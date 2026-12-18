#!/usr/bin/env python3
"""#817: run the locate-and-run recipe of /check-tcc, as shipped, against a temporary home.

The binaries are stubs: shell scripts that answer `--version`, print a fixed report for
`--print-tcc-path`, and record every argument list they are given. No real binary runs.
"""
from pathlib import Path
import json
import re
import shutil
import subprocess
import tempfile
import time
import unittest

PLUGIN = Path(__file__).resolve().parents[1]
COMMAND = PLUGIN / "commands/check-tcc.md"
EXTENSIONS = "Library/Application Support/Claude/Claude Extensions"
EXTENSION = "local.mcpb.che-cheng.che-apple-mail-mcp"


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
  --version) printf '%s\\n' "{version}"; exit {version_status} ;;
  --print-tcc-path) printf 'REPORT from {name}\\n' ;;
esac
"""


class CheckTccRecipeTests(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name)

    def tearDown(self):
        for path in self.home.rglob("*"):
            if path.is_dir():
                path.chmod(0o755)
        self.tmp.cleanup()

    def write_binary(self, directory: Path, name: str, version: str, version_status: int = 0) -> Path:
        directory.mkdir(parents=True, exist_ok=True)
        binary = directory / "CheAppleMailMCP"
        log = self.home / f"{name}.log"
        binary.write_text(STUB.format(log=log, version=version, name=name, version_status=version_status),
                          encoding="utf-8")
        binary.chmod(0o755)
        return log

    def code_stub(self, version: str, version_status: int = 0) -> Path:
        return self.write_binary(self.home / "bin", "code", version, version_status)

    def desktop_stub(self, version: str, directory: str = EXTENSION,
                     manifest_name: str = "che-apple-mail-mcp", name: str = "desktop") -> Path:
        root = self.home / EXTENSIONS / directory
        root.mkdir(parents=True, exist_ok=True)
        (root / "manifest.json").write_text(json.dumps({"name": manifest_name}), encoding="utf-8")
        return self.write_binary(root / "server", name, version)

    def calls(self, log: Path) -> list[str]:
        return log.read_text(encoding="utf-8").splitlines() if log.exists() else []

    def run_recipe(self, timeout: int = 90) -> str:
        env = {"HOME": str(self.home), "PATH": "/usr/bin:/bin"}
        done = subprocess.run(["/bin/bash", "-c", recipe()], env=env, capture_output=True,
                              text=True, timeout=timeout, stdin=subprocess.DEVNULL)
        self.assertEqual(done.returncode, 0, done.stderr)
        return done.stdout

    # spec-example: permission-check / Both installs reported
    def test_both_installs_reported(self):
        self.desktop_stub("6.1.0")
        self.code_stub("6.1.0")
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
        log = self.code_stub("6.0.0")
        out = self.run_recipe()
        self.assertIn("needs-update (version: 6.0.0)", out)
        self.assertEqual(self.calls(log), ["--version"])
        self.assertNotIn("REPORT from code", out)

    # spec-example: permission-check / Version printed then failure is not run
    def test_version_printed_then_failure_is_not_run(self):
        log = self.code_stub("6.1.0", version_status=3)
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"])
        self.assertIn("needs-update", out)

    # spec-example: permission-check / Prerelease with build metadata is run
    def test_prerelease_with_build_metadata_is_run(self):
        log = self.code_stub("6.1.0-rc.1+build.7")
        self.run_recipe()
        self.assertIn("--print-tcc-path", self.calls(log))

    # spec-example: permission-check / Malformed version is not run
    def test_malformed_version_is_not_run(self):
        log = self.code_stub("6.1.0-..")
        out = self.run_recipe()
        self.assertEqual(self.calls(log), ["--version"])
        self.assertIn("needs-update", out)

    def test_versions_are_compared_by_number(self):
        cases = [("5.9.9", False), ("6.0.0", False), ("6.0.1", True), ("6.1.0", True), ("10.0.0", True),
                 ("6.10.0", True), ("7.0.0-beta.1", True), ("6.1.0+build", True), ("6.0.0-dev", False),
                 ("", False), ("garbage", False), ("6.1", False), ("6.1.0.1", False), ("v6.1.0", False),
                 ("6.1.0\n6.2.0", False)]
        for version, runs in cases:
            with self.subTest(version=version):
                shutil.rmtree(self.home / "bin", ignore_errors=True)
                log = self.code_stub(version)
                out = self.run_recipe()
                ran = "--print-tcc-path" in self.calls(log)
                log.unlink()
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

    # spec-example: permission-check / Hanging helper does not stall the next install
    def test_hanging_helper_does_not_stall_the_next_install(self):
        root = self.home / EXTENSIONS / EXTENSION
        (root / "server").mkdir(parents=True)
        (root / "manifest.json").write_text(json.dumps({"name": "che-apple-mail-mcp"}), encoding="utf-8")
        binary = root / "server" / "CheAppleMailMCP"
        binary.write_text("#!/bin/sh\n(sleep 60) &\nsleep 60\n", encoding="utf-8")
        binary.chmod(0o755)
        self.code_stub("6.1.0")
        started = time.monotonic()
        out = self.run_recipe(timeout=60)
        self.assertLess(time.monotonic() - started, 40, out)
        self.assertIn("needs-update (version: unreadable)", out)
        self.assertIn("REPORT from code", out)

    # spec-example: permission-check / Lookalike extension is not run
    def test_lookalike_extension_is_not_run(self):
        lookalike = self.desktop_stub("6.1.0", directory="local.mcpb.someone.che-apple-mail-mcp-tools",
                                      manifest_name="che-apple-mail-mcp", name="lookalike")
        other = self.desktop_stub("6.1.0", directory="local.mcpb.someone.che-apple-mail-mcp",
                                  manifest_name="something-else", name="other")
        out = self.run_recipe()
        self.assertEqual(self.calls(lookalike), [])
        self.assertEqual(self.calls(other), [])
        self.assertNotIn("=== Claude Desktop", out)

    def test_an_ancestor_with_the_name_does_not_widen_the_search(self):
        self.home = self.home / "che-apple-mail-mcp-home"
        log = self.desktop_stub("6.1.0", directory="local.mcpb.x.unrelated", manifest_name="unrelated",
                                name="unrelated")
        self.run_recipe()
        self.assertEqual(self.calls(log), [])

    # spec-example: permission-check / Unreadable extensions directory is reported
    def test_unreadable_extensions_directory_is_reported(self):
        extensions = self.home / EXTENSIONS
        extensions.mkdir(parents=True)
        extensions.chmod(0o000)
        try:
            out = self.run_recipe()
        finally:
            extensions.chmod(0o755)
        self.assertIn("search-failed", out)
        self.assertNotIn("no-install", out)

    # spec-example: permission-check / Empty home
    def test_empty_home(self):
        out = self.run_recipe()
        self.assertIn("status: no-install", out)
        self.assertNotIn("===", out)

    # spec-example: permission-check / Command does not preapprove Bash
    def test_command_does_not_preapprove_bash(self):
        text = COMMAND.read_text(encoding="utf-8")
        front = text.split("---", 2)[1]
        allowed = [line for line in front.splitlines() if line.startswith("allowed-tools:")]
        self.assertEqual(len(allowed), 1, front)
        self.assertNotIn("Bash", allowed[0])

    def test_the_recipe_has_no_positional_placeholder(self):
        # Claude Code replaces $0, $1, ... with the command's arguments (#521).
        self.assertIsNone(re.search(r"\$(?:\d+|ARGUMENTS\[)", recipe()))


if __name__ == "__main__":
    unittest.main()
