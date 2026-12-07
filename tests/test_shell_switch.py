"""ssc shell pwsh / ssc shell zsh (issue #88), end to end: SSC installed in a
scratch HOME, real Zsh and PowerShell 7 in a pseudo-terminal. A round trip
must come back to the same live shell (same PID), and repeated round trips
must leave no extra shells behind. Skipped where PowerShell 7 is missing."""

import fcntl
import os
import pty
import re
import select
import shutil
import signal
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
PWSH = shutil.which("pwsh")
ZSH = shutil.which("zsh")


class Terminal:
    """One shell in a pseudo-terminal, driven line by line."""

    def __init__(self, argv, env):
        self.pid, self.fd = pty.fork()
        if self.pid == 0:  # The child: the shell.
            os.execvpe(argv[0], argv, env)
        # A size, as a terminal window has: PSReadLine needs one.
        fcntl.ioctl(self.fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 160, 0, 0))
        self.output = ""

    def send(self, line, timeout=30):
        """Types LINE once the shell is waiting for input, as a person would:
        typed ahead, PSReadLine's cursor questions mix with the keys. Waiting
        means quiet output and the terminal out of canonical mode, that is, a
        line editor (ZLE, PSReadLine) has it. Typed while a starting pwsh
        still leaves it canonical, Enter arrives as a line feed (ICRNL), which
        PSReadLine does not take as Enter."""
        self.settle()
        deadline = time.monotonic() + timeout
        while termios.tcgetattr(self.fd)[3] & termios.ICANON:
            if time.monotonic() > deadline:
                raise AssertionError(f"no line editor took the terminal: {self.output[-2000:]!r}")
            self.read(0.1)
        os.write(self.fd, line.encode() + b"\r")

    def settle(self, quiet=1.0, timeout=30):
        """Reads until the shell has printed nothing for QUIET seconds."""
        deadline = time.monotonic() + timeout
        last = time.monotonic()
        while time.monotonic() - last < quiet:
            if time.monotonic() > deadline:
                raise AssertionError(f"the shell never went quiet: {self.output[-2000:]!r}")
            if self.read(0.2):
                last = time.monotonic()

    def read(self, wait):
        """Adds what the shell printed within WAIT seconds; whether it printed."""
        ready, _, _ = select.select([self.fd], [], [], wait)
        if not ready:
            return False
        try:
            data = os.read(self.fd, 65536)
        except OSError:
            data = b""
        if not data:
            raise AssertionError(f"the shell ended: {self.output[-2000:]!r}")
        # PSReadLine asks where the cursor is (ESC [ 6 n) and waits for the
        # answer a terminal gives; this one says the first column.
        for _ in range(data.count(b"\x1b[6n")):
            os.write(self.fd, b"\x1b[1;1R")
        self.output += data.decode(errors="replace")
        return True

    def expect(self, pattern, timeout=30):
        """Waits for PATTERN in the output since the last match; its match."""
        regex = re.compile(pattern)
        deadline = time.monotonic() + timeout
        while True:
            match = regex.search(self.output)
            if match:
                self.output = self.output[match.end():]
                return match
            left = deadline - time.monotonic()
            if left <= 0:
                raise AssertionError(f"timed out waiting for {pattern!r}; output: {self.output[-2000:]!r}")
            self.read(min(left, 0.5))

    def close(self):
        """Ends the shell and anything it started: closing the terminal hangs
        them up; whatever is still there after a moment is killed."""
        os.close(self.fd)
        for shell in shells_below(self.pid):
            try:
                os.kill(shell[0], signal.SIGKILL)
            except ProcessLookupError:
                pass
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            try:
                if os.waitpid(self.pid, os.WNOHANG)[0]:
                    return
            except ChildProcessError:
                return
            time.sleep(0.1)
        os.kill(self.pid, signal.SIGKILL)
        os.waitpid(self.pid, 0)


def shells_below(pid):
    """The Zsh and PowerShell processes below PID: [(pid, ppid, name)]."""
    table = subprocess.run(["ps", "-A", "-o", "pid=,ppid=,comm="], capture_output=True, text=True).stdout
    children = {}
    for line in table.splitlines():
        parts = line.split(None, 2)
        if len(parts) == 3:
            children.setdefault(int(parts[1]), []).append((int(parts[0]), os.path.basename(parts[2]).lstrip("-")))
    found, todo = [], [pid]
    while todo:
        parent = todo.pop()
        for child, name in children.get(parent, []):
            todo.append(child)
            if name in ("zsh", "pwsh"):
                found.append((child, parent, name))
    return found


@unittest.skipUnless(PWSH and ZSH and hasattr(os, "fork"), "needs Zsh and PowerShell 7 (pwsh)")
class ShellSwitchTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.temp = tempfile.TemporaryDirectory()
        cls.home = Path(cls.temp.name).resolve() / "home"
        cls.home.mkdir()
        cls.env = {key: value for key, value in os.environ.items()
                   if not key.startswith(("SSC_SHELL", "ZDOTDIR", "POSH", "PSModulePath"))}
        cls.env.update(HOME=str(cls.home), TERM="xterm-256color", SHELL=ZSH)
        cls.env.pop("XDG_DATA_HOME", None)
        result = subprocess.run([str(ROOT / "install.sh"), "--skip-deps", "install", "--yes", "--powershell"],
                                env=cls.env, capture_output=True, text=True, stdin=subprocess.DEVNULL)
        assert result.returncode == 0, result.stdout + result.stderr
        data = cls.home / ".local/share/ssc"
        (data / "status-off").touch()  # No system overview: quicker, quieter starts.
        (data / "tips-off").touch()

    @classmethod
    def tearDownClass(cls):
        cls.temp.cleanup()

    def start(self, argv):
        terminal = Terminal(argv, self.env)
        self.addCleanup(terminal.close)
        return terminal

    @staticmethod
    def zsh_pid(terminal):
        terminal.send('print "ZSH=$$ PARENT=$PPID"')
        match = terminal.expect(r"ZSH=(\d+) PARENT=(\d+)")
        return int(match[1]), int(match[2])

    @staticmethod
    def pwsh_pid(terminal):
        terminal.send('"PWSH=$PID PARENT=$((Get-Process -Id $PID).Parent.Id)"')
        match = terminal.expect(r"PWSH=(\d+) PARENT=(\d+)")
        return int(match[1]), int(match[2])

    def test_from_zsh_and_back_returns_to_the_same_zsh(self):
        terminal = self.start([ZSH, "-l"])
        first, _ = self.zsh_pid(terminal)
        for _ in range(3):
            terminal.send("ssc shell pwsh")
            pwsh, parent = self.pwsh_pid(terminal)
            self.assertEqual(parent, first)
            self.assertEqual([(pwsh, first, "pwsh")], shells_below(first))
            terminal.send("ssc shell zsh")
            self.assertEqual(self.zsh_pid(terminal)[0], first)
            self.assertEqual([], shells_below(first))
        terminal.send("ssc shell zsh")
        terminal.expect("already in Zsh")

    def test_from_pwsh_and_back_returns_to_the_same_pwsh(self):
        terminal = self.start([PWSH, "-NoLogo"])
        first, _ = self.pwsh_pid(terminal)
        for _ in range(3):
            terminal.send("ssc shell zsh")
            zsh, parent = self.zsh_pid(terminal)
            self.assertEqual(parent, first)
            self.assertEqual([(zsh, first, "zsh")], shells_below(first))
            terminal.send("ssc shell pwsh")
            self.assertEqual(self.pwsh_pid(terminal)[0], first)
            self.assertEqual([], shells_below(first))
        terminal.send("ssc shell pwsh")
        terminal.expect("already in PowerShell 7")

    def test_a_shell_ssc_did_not_start_is_left_to_exit(self):
        # Bare pwsh keeps its usual meaning, and SSC adds no layer on top of it.
        terminal = self.start([ZSH, "-l"])
        first, _ = self.zsh_pid(terminal)
        terminal.send("pwsh -NoLogo")
        pwsh, _ = self.pwsh_pid(terminal)
        terminal.send("ssc shell zsh")
        terminal.expect("started from Zsh without SSC")
        self.assertEqual([(pwsh, first, "pwsh")], shells_below(first))
        terminal.send("exit")
        self.assertEqual(self.zsh_pid(terminal)[0], first)

    def test_reload_keeps_the_process_and_your_commands(self):
        terminal = self.start([PWSH, "-NoLogo"])
        first, _ = self.pwsh_pid(terminal)
        terminal.send("function mine { 'MINE-OK' }")
        for _ in range(3):
            terminal.send("ssc reload")
            terminal.expect("SSC reloaded in this PowerShell")
        self.assertEqual(self.pwsh_pid(terminal)[0], first)
        terminal.send('mine; "IDLE=" + @(Get-EventSubscriber -SourceIdentifier PowerShell.OnIdle -ErrorAction Ignore).Count')
        terminal.expect("MINE-OK")
        self.assertIn(terminal.expect(r"IDLE=(\d+)")[1], ("0", "1"))


if __name__ == "__main__":
    unittest.main()
