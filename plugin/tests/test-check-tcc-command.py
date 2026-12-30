#!/usr/bin/env python3
"""#817: run the call block of /check-tcc, as shipped, against a temporary home with a stub binary.

Locating the installs and running them is the binary's job (`--check-installs`, tested in Swift); this
file checks only that the command calls it the way the spec says.
"""
from pathlib import Path
import os
import re
import signal
import subprocess
import tempfile
import time
import unittest

PLUGIN = Path(__file__).resolve().parents[1]
COMMAND = PLUGIN / "commands/check-tcc.md"
MARKER = "che-apple-mail-mcp/check-installs/1"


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

    def stub(self, target: Path, capable: bool = True) -> Path:
        log = self.home / "calls.log"
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("#!/bin/sh\n"
                          + (f"# {MARKER}\n" if capable else "# no marker\n")
                          + f"{{ printf '[%s]' \"$@\"; echo; }} >> \"{log}\"\n"
                          f"if read line; then echo \"stdin: $line\" >> \"{log}\"; fi\n"
                          "printf '{\"capability\": \"%s/%s\", \"installs\": [], \"search_failures\": []}\\n' "
                          "'che-apple-mail-mcp/check-installs' '1'\n", encoding="utf-8")  # split: only the comment carries the marker
        target.chmod(0o755)
        return log

    # spec-example: permission-check / The command passes both flags with stdin closed
    def test_the_command_passes_both_flags_with_stdin_closed(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP")
        out = self.run_call()
        self.assertEqual(log.read_text(encoding="utf-8").splitlines(), ["[--version][--check-installs]"])
        self.assertIn('"search_failures": []', out)

    # spec-example: permission-check / The command does not run a binary without the marker
    def test_the_command_does_not_run_a_binary_without_the_marker(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP", capable=False)
        (self.home / "bin" / ".CheAppleMailMCP.version").write_text("6.0.1\n", encoding="utf-8")
        out = self.run_call()
        self.assertFalse(log.exists())
        self.assertIn("check-tcc: needs-update:", out)

    # spec-example: permission-check / The command finds the marker across a read boundary
    def test_the_command_finds_the_marker_across_a_read_boundary(self):
        target = self.home / "bin" / "CheAppleMailMCP"
        log = self.stub(target)
        script = target.read_bytes()
        body = script.replace(f"# {MARKER}\n".encode(), b"")
        padding = b"#" + b"." * (1048576 - 5 - len(body) - 2) + b"\n#"
        target.write_bytes(body + padding + MARKER.encode() + b"\n")
        target.chmod(0o755)
        self.run_call()
        self.assertEqual(log.read_text(encoding="utf-8").splitlines(), ["[--version][--check-installs]"])

    def test_the_marker_in_the_call_is_the_binarys(self):
        source = (PLUGIN.parent / "Sources/CheAppleMailMCP/InstallCheck/InstallCapability.swift").read_text(encoding="utf-8")
        self.assertIn(f'static let marker = "{MARKER}"', source)
        self.assertIn(f"'{MARKER}'", call_block())

    def test_a_symlinked_binary_is_not_called(self):
        log = self.stub(self.home / "elsewhere" / "CheAppleMailMCP")
        (self.home / "bin").mkdir()
        (self.home / "bin" / "CheAppleMailMCP").symlink_to(self.home / "elsewhere" / "CheAppleMailMCP")
        out = self.run_call()
        self.assertFalse(log.exists())
        self.assertIn("check-tcc: not-run:", out)
        self.assertEqual(len(out.splitlines()), 1)

    # spec-example: permission-check / A path that is not a regular file is not called missing
    def test_a_path_that_is_not_a_regular_file_is_not_called_missing(self):
        # #829 row 2: a link to an executable and a folder both pass the wrapper's `[[ ! -x ]]`, so a restart can leave
        # them there and "missing, restart" would be wrong. A link to nowhere fails -x and is replaced; it gets the
        # same line because the command does not follow the link, so the line only says that a restart *may* not help.
        (self.home / "bin" / "CheAppleMailMCP").mkdir(parents=True)
        self.assertIn("check-tcc: not-run:", self.run_call())
        (self.home / "bin" / "CheAppleMailMCP").rmdir()
        (self.home / "bin" / "CheAppleMailMCP").symlink_to(self.home / "nowhere")
        out = self.run_call()
        self.assertIn("check-tcc: not-run:", out)
        self.assertIn("may leave it in place", out)

    def test_a_regular_file_that_is_not_executable_is_missing(self):
        log = self.stub(self.home / "bin" / "CheAppleMailMCP")
        (self.home / "bin" / "CheAppleMailMCP").chmod(0o644)
        self.assertIn("check-tcc: missing:", self.run_call())
        self.assertFalse(log.exists())

    # spec-example: permission-check / A relative home runs nothing
    def test_a_relative_home_runs_nothing(self):
        # The recorder is where the call would look if the guard were gone: under the relative home, from cwd.
        log = self.stub(self.home / "relative-home" / "bin" / "CheAppleMailMCP")
        env = {"HOME": "relative-home", "PATH": "/usr/bin:/bin"}
        done = subprocess.run(["/bin/bash", "-c", call_block()], env=env, capture_output=True, text=True,
                              timeout=60, input="", cwd=str(self.home))
        self.assertIn("check-tcc: missing: HOME is not an absolute path", done.stdout)
        self.assertFalse(log.exists())

    def test_a_missing_binary_is_reported(self):
        self.assertIn("check-tcc: missing:", self.run_call())

    # spec-example: permission-check / Command does not preapprove Bash
    def test_command_does_not_preapprove_bash(self):
        front = COMMAND.read_text(encoding="utf-8").split("---", 2)[1]
        allowed = [line for line in front.splitlines() if line.startswith("allowed-tools:")]
        self.assertEqual(len(allowed), 1, front)
        self.assertNotIn("Bash", allowed[0])

    def test_the_call_has_no_positional_placeholder(self):
        # Claude Code replaces $0, $1, ... with the command's arguments (#521).
        self.assertIsNone(re.search(r"\$(?:\d+|ARGUMENTS\[)", call_block()))


# How the caller of the command may have left SIGALRM: both states survive an exec.
INHERITED_SIGALRM = {
    "default": lambda: None,
    "ignored": lambda: signal.signal(signal.SIGALRM, signal.SIG_IGN),
    "blocked": lambda: signal.pthread_sigmask(signal.SIG_BLOCK, [signal.SIGALRM]),
}


class CheckTccTimeLimitTests(unittest.TestCase):
    """#829 rows 1 and 7: both time limits are armed, and an inherited SIGALRM state does not switch them off.

    The shipped perl is run with its limit shortened to one second. A limit that does not fire leaves the process
    running until the test stops it, so nothing is left behind either way.
    """

    def perl(self, limit: int) -> str:
        """The one perl program of the call that arms `alarm <limit>`, with the limit shortened."""
        programs = [code for code in re.findall(r"/usr/bin/perl -e '([^']*)'", call_block()) if f"alarm {limit};" in code]
        self.assertEqual(len(programs), 1)
        self.assertEqual(programs[0].count("alarm "), 1)
        return programs[0].replace(f"alarm {limit};", "alarm 1;")

    def assert_stopped_by_the_alarm(self, arguments: list, inherited: str) -> None:
        process = subprocess.Popen(arguments, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.DEVNULL, restore_signals=False,
                                   preexec_fn=INHERITED_SIGALRM[inherited])
        started = time.monotonic()
        try:
            status = process.wait(timeout=10)
        except subprocess.TimeoutExpired:
            self.fail(f"the time limit did not fire with SIGALRM {inherited}")
        finally:
            if process.poll() is None:
                process.kill()
                process.wait()
        self.assertEqual(status, -signal.SIGALRM)
        self.assertLess(time.monotonic() - started, 9)

    # spec-example: permission-check / An inherited SIGALRM state does not switch off the scan's limit
    def test_a_stalled_marker_scan_is_stopped(self):
        code = self.perl(30)
        with tempfile.TemporaryDirectory() as directory:
            fifo = os.path.join(directory, "stalled")
            os.mkfifo(fifo)
            # Opened for reading and writing, so the scan's open succeeds and its read waits for bytes that never come.
            holder = os.open(fifo, os.O_RDWR)
            try:
                for inherited in INHERITED_SIGALRM:
                    with self.subTest(inherited=inherited):
                        self.assert_stopped_by_the_alarm(["/usr/bin/perl", "-e", code, fifo, MARKER], inherited)
            finally:
                os.close(holder)

    # spec-example: permission-check / The limit on the check is armed before the exec
    def test_the_outer_limit_survives_the_exec(self):
        code = self.perl(120)
        for inherited in INHERITED_SIGALRM:
            with self.subTest(inherited=inherited):
                self.assert_stopped_by_the_alarm(["/usr/bin/perl", "-e", code, "/bin/sleep", "30"], inherited)


class CheckTccTextTests(unittest.TestCase):

    @classmethod
    def setUpClass(cls):
        cls.text = COMMAND.read_text(encoding="utf-8")

    def test_every_check_tcc_word_the_call_prints_has_a_next_step(self):
        words = set(re.findall(r'"check-tcc: ([a-z-]+):', call_block()))
        self.assertEqual(words, {"missing", "not-run", "needs-update"})
        reading = self.text.split("## 2. ", 1)[1].split("## 3. ", 1)[0]
        line = next(l for l in reading.splitlines() if l.startswith("- **`check-tcc:` 開頭的一行**"))
        for word in words:
            with self.subTest(word=word):
                self.assertIn(f"`{word}`", line)

    def test_the_not_run_step_says_a_restart_alone_does_not_help(self):
        steps = self.text.split("## 3. ", 1)[1].split("## 4. ", 1)[0]
        row = next(l for l in steps.splitlines() if l.startswith("| `not-run`"))
        for required in ("`check-tcc: not-run`", "只重新啟動不一定會換掉它", "移到別的地方"):
            with self.subTest(required=required):
                self.assertIn(required, row)

    def test_the_outer_limit_is_not_called_exact(self):
        # #829 row 4: a posix_spawn that stalls in the binary delays its end.
        paragraph = next(l for l in self.text.splitlines() if "外層時間上限 120 秒" in l)
        self.assertIn("`posix_spawn`", paragraph)
        self.assertIn("可能超過 120 秒", paragraph)

    def test_the_opening_does_not_say_every_grant_is_per_binary(self):
        # #829 row 11: whose grants a state shows is section 4's subject.
        opening = self.text.split("## 1. ", 1)[0]
        self.assertNotIn("各自授權", opening)
        self.assertIn("第 4 節", opening)


if __name__ == "__main__":
    unittest.main()
