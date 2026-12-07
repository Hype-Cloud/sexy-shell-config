"""The pty driver of the WSL first-run research harnesses
(research/wsl-first-run/tools): a prompt that never matches must end the run
within its bounds, say why, and leave no process behind."""
import os
from pathlib import Path
import sys
import time
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "research/wsl-first-run/tools"))
import pty_driver  # noqa: E402


def alive(pid):
    try:
        os.kill(pid, 0)
    except ProcessLookupError:
        return False
    # A zombie no one reaps yet counts as gone.
    try:
        return Path(f"/proc/{pid}/stat").read_text().split()[2] != "Z"
    except OSError:
        return False


class PtyDriver(unittest.TestCase):
    def test_answers_prompts_in_any_order(self):
        script = 'printf "Name: "; read a; printf "Password: "; read b; echo "got $a/$b"'
        r = pty_driver.run(["sh", "-c", script], answers=[("Password: $", "pw"), ("Name: $", "ada")], timeout=20, idle=5)
        self.assertEqual((r.code, r.error, r.missing), (0, "", []))
        self.assertIn("got ada/pw", r.out)

    def test_a_prompt_that_never_matches_ends_with_a_reason_and_no_process_left(self):
        # The program waits at a prompt nobody expected; a child of its own sleeps too.
        script = 'sleep 300 & echo child=$!; printf "Unexpected question? "; read x'
        started = time.time()
        r = pty_driver.run(["sh", "-c", script], answers=[("Expected question", "y")], timeout=30, idle=2)
        self.assertLess(time.time() - started, 15)
        self.assertIn("no output for 2s", r.error)
        self.assertIn("Unexpected question?", r.error)  # The last line shows where it stopped.
        self.assertEqual(r.missing, ["Expected question"])
        self.assertIn("prompts not seen: Expected question", r.detail())
        child = int(r.out.split("child=")[1].split()[0])
        time.sleep(0.5)
        self.assertFalse(alive(child), "the program's own child was left running")

    def test_total_timeout_bounds_a_program_that_keeps_printing(self):
        started = time.time()
        r = pty_driver.run(["sh", "-c", "while :; do echo tick; sleep 0.2; done"], timeout=3, idle=60)
        self.assertLess(time.time() - started, 10)
        self.assertIn("timed out after 3s", r.error)

    def test_default_answers_are_capped(self):
        r = pty_driver.run(["sh", "-c", "while :; do read x; done"], default=0.5, max_defaults=3, idle=2, timeout=30)
        self.assertIn("(3 default answers typed)", r.error)

    def test_a_program_that_ends_unanswered_reports_the_prompts_not_seen(self):
        r = pty_driver.run(["sh", "-c", "echo bye; exit 5"], answers=[("never", "x")], timeout=10, idle=5)
        self.assertEqual((r.code, r.error, r.missing), (5, "", ["never"]))


if __name__ == "__main__":
    unittest.main()
