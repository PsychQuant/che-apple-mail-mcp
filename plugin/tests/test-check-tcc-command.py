#!/usr/bin/env python3
"""#817: run the call block of /check-tcc, as shipped, against a temporary home with a stub binary.

Locating the installs and running them is the binary's job (`--check-installs`, tested in Swift); this
file checks only that the command calls it the way the spec says.
"""
from pathlib import Path
import re
import subprocess
import tempfile
import unittest

PLUGIN = Path(__file__).resolve().parents[1]
COMMAND = PLUGIN / "commands/check-tcc.md"


def call_block() -> str:
    text = COMMAND.read_text(encoding="utf-8")
    start = "<!-- check-tcc-call:start -->"
    end = "<!-- check-tcc-call:end -->"
    if text.count(start) != 1 or text.count(end) != 1:
        raise AssertionError("the check-tcc call markers are not exactly one pair")
    body = text.split(start, 1)[1].split(end, 1)[0]
    blocks = re.findall(r"```bash\n(.*?)```", body, flags=re.S)
    if len(blocks) != 1:
        raise AssertionError("the check-tcc call is not exactly one ```bash block between its markers")
    return blocks[0]


class CheckTccCallTests(unittest.TestCase):

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.home = Path(self.tmp.name).resolve()

    def tearDown(self):
        self.tmp.cleanup()

    def run_call(self) -> str:
        env = {"HOME": str(self.home), "PATH": "/usr/bin:/bin"}
        done = subprocess.run(["/bin/bash", "-c", call_block()], env=env, capture_output=True, text=True,
                              timeout=60, input="secret line\n")
        self.assertEqual(done.returncode, 0, done.stderr)
        return done.stdout

    def stub(self, target: Path, version: str = "6.0.1\n") -> Path:
        log = self.home / "calls.log"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("#!/bin/sh\n"
                          f"printf '%s\\n' \"$*\" >> \"{log}\"\n"
                          f"if read line; then echo \"stdin: $line\" >> \"{log}\"; fi\n"
                          "echo '{\"installs\": []}'\n", encoding="utf-8")
        target.chmod(0o755)
        if version is not None:
            (target.parent / ".CheAppleMailMCP.version").write_text(version, encoding="utf-8")
        return log

    # spec-example: permission-check / The command passes both flags with stdin closed
    def test_the_command_passes_both_flags_with_stdin_closed(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP")
        out = self.run_call()
        self.assertEqual(log.read_text(encoding="utf-8").splitlines(), ["--version --check-installs"])
        self.assertIn('{"installs": []}', out)

    def test_a_leading_v_in_the_version_file_is_accepted(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP", version="v6.0.1\n")
        self.run_call()
        self.assertEqual(log.read_text(encoding="utf-8").splitlines(), ["--version --check-installs"])

    # spec-example: permission-check / The command does not run a binary that declares 6.0.0
    def test_the_command_does_not_run_a_binary_that_declares_600(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP", version="6.0.0\n")
        out = self.run_call()
        self.assertFalse(log.exists())
        self.assertIn("check-tcc: needs-update:", out)
        self.assertIn("6.0.0", out)

    # spec-example: permission-check / The command does not run a binary without a version file
    def test_the_command_does_not_run_a_binary_without_a_version_file(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP", version=None)
        out = self.run_call()
        self.assertFalse(log.exists())
        self.assertIn("check-tcc: no-version:", out)

    def test_versions_that_are_not_plain_are_not_run(self):
        for version in ["6.01.0", "6.0.1-rc.1", "6.0", "x", "", "6.0.1.2", "1" * 40 + ".0.0"]:
            with self.subTest(version=version):
                log = self.stub(self.home / "bin" / "CheAppleMailMCP", version=version)
                out = self.run_call()
                self.assertFalse(log.exists(), version)
                self.assertIn("check-tcc: no-version:", out)

    def test_versions_above_600_are_run(self):
        for version in ["6.0.1", "6.1.0", "7.0.0", "10.0.0"]:
            with self.subTest(version=version):
                log = self.stub(self.home / "bin" / "CheAppleMailMCP", version=version)
                self.run_call()
                self.assertEqual(log.read_text(encoding="utf-8").splitlines(), ["--version --check-installs"])
                log.unlink()

    def test_a_symlinked_binary_is_not_called(self):
        log = self.stub(self.home / "elsewhere" / "CheAppleMailMCP")
        (self.home / "bin").mkdir()
        (self.home / "bin" / "CheAppleMailMCP").symlink_to(self.home / "elsewhere" / "CheAppleMailMCP")
        out = self.run_call()
        self.assertFalse(log.exists())
        self.assertIn("check-tcc:", out)

    def test_a_missing_binary_is_reported(self):
        self.assertIn("check-tcc:", self.run_call())

    # spec-example: permission-check / Command does not preapprove Bash
    def test_command_does_not_preapprove_bash(self):
        front = COMMAND.read_text(encoding="utf-8").split("---", 2)[1]
        allowed = [line for line in front.splitlines() if line.startswith("allowed-tools:")]
        self.assertEqual(len(allowed), 1, front)
        self.assertNotIn("Bash", allowed[0])

    def test_the_call_has_no_positional_placeholder(self):
        # Claude Code replaces $0, $1, ... with the command's arguments (#521).
        self.assertIsNone(re.search(r"\$(?:\d+|ARGUMENTS\[)", call_block()))


if __name__ == "__main__":
    unittest.main()
