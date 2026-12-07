"""The first run of a new WSL distribution (issue #93): wsl/first-run.sh against
a fake root folder (SSC_FIRST_RUN_ROOT), and its one-shot handoff in real
login shells. No test runs as root, installs packages or changes /etc.

What runs it in a real distribution: get.ps1 (tests/windows) and the real
WSL2 workflow; research/wsl-first-run/README.md has the manual checks on the
official Ubuntu and Debian images."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "wsl" / "first-run.sh"
MARKER = "# Sexy Shell Config first-run handoff (get.ps1, issue #93)"
TOKEN = "a1" * 16  # A fixed test token of the form get.ps1 uses.


class FirstRun(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        (self.root / "etc/profile.d").mkdir(parents=True)
        (self.root / "etc/ssl/certs").mkdir(parents=True)
        (self.root / "etc/ssl/certs/ca-certificates.crt").write_text("certificates\n")
        self.os_release("debian")
        self.handoff = self.root / "etc/profile.d/00-ssc-first-run.sh"

    def os_release(self, system):
        (self.root / "etc/os-release").write_text(f'PRETTY_NAME="Test"\nID={system}\nVERSION_ID="1"\n')

    def run_script(self, *args, root=True, stdin=True):
        env = dict(os.environ, SSC_FIRST_RUN_ROOT=str(self.root) if root else "")
        if stdin:
            # As get.ps1 runs it: the script on standard input (sh -s).
            with SCRIPT.open("rb") as script:
                return subprocess.run(["sh", "-s", "--", *args], stdin=script, env=env, capture_output=True, text=True)
        return subprocess.run(["sh", str(SCRIPT), *args], env=env, capture_output=True, text=True)

    def login_shell(self, token, as_root=False, script="echo SHELL-STAYED; exit 7"):
        """A bash shell that runs the handoff first, as /etc/profile would, as a
        user other than root (through setpriv when the tests run as root). The
        handoff's text is passed in, so no file has to be readable to that user."""
        handoff = self.handoff.read_text() if self.handoff.exists() else ""
        env = {"PATH": os.environ["PATH"], "HOME": "/", "SSC_FIRST_RUN": token}
        command = ["bash", "--noprofile", "--norc", "-c", f"{handoff}\n{script}"]
        if os.geteuid() == 0 and not as_root:
            command = ["setpriv", "--reuid=65534", "--regid=65534", "--clear-groups", *command]
        elif os.geteuid() != 0 and as_root:
            self.skipTest("needs root")
        return subprocess.run(command, env=env, cwd="/", capture_output=True, text=True)

    def test_refuses_the_real_root_in_tests(self):
        result = self.run_script("finish", root=False)
        self.assertEqual(result.returncode, 2)
        self.assertIn("never use the real /etc", result.stderr)

    def test_prepare_writes_the_handoff_and_finish_removes_it(self):
        result = self.run_script("prepare", TOKEN)
        self.assertEqual(result.returncode, 0, result.stderr)
        text = self.handoff.read_text()
        self.assertTrue(text.startswith(MARKER + "\n"))
        self.assertIn(f'"${{SSC_FIRST_RUN:-}}" = {TOKEN} ]', text)
        self.assertEqual(oct(self.handoff.stat().st_mode & 0o777), "0o644")
        self.assertEqual(list((self.root / "etc/profile.d").iterdir()), [self.handoff])  # No temporary file left.
        self.assertEqual(subprocess.run(["sh", "-n", str(self.handoff)]).returncode, 0)
        self.assertEqual(self.run_script("finish").returncode, 0)
        self.assertFalse(self.handoff.exists())
        self.assertEqual(self.run_script("finish").returncode, 0)  # Twice is fine.

    def test_prepare_again_replaces_its_own_handoff(self):
        self.run_script("prepare", TOKEN)
        self.assertEqual(self.run_script("prepare", "f" * 32).returncode, 0)
        self.assertIn("f" * 32, self.handoff.read_text())

    def test_supports_only_ubuntu_and_debian(self):
        for system, code in (("ubuntu", 0), ("debian", 0), ("fedora", 3), ("linuxmint", 3), ("arch", 3)):
            with self.subTest(system=system):
                self.os_release(system)
                result = self.run_script("prepare", TOKEN)
                self.assertEqual(result.returncode, code, result.stderr)
                if code:
                    self.assertIn(f"id={system}", result.stdout)
                    self.assertFalse(self.handoff.exists())
                self.run_script("finish")

    def test_rejects_a_token_that_is_not_plain(self):
        for token in ("", "a b", "x;rm -rf /", "$(id)", "a'b"):
            with self.subTest(token=token):
                self.assertEqual(self.run_script("prepare", token).returncode, 2)
                self.assertFalse(self.handoff.exists())

    def test_never_replaces_or_removes_a_file_that_is_not_ssc(self):
        self.handoff.write_text("echo mine\n")
        for args in (("prepare", TOKEN), ("finish",)):
            with self.subTest(args=args):
                result = self.run_script(*args)
                self.assertEqual(result.returncode, 1)
                self.assertIn("not SSC's", result.stderr)
                self.assertEqual(self.handoff.read_text(), "echo mine\n")

    def test_wrong_use(self):
        for args in ((), ("unknown",), ("prepare",), ("finish", "x"), ("login-shell",)):
            with self.subTest(args=args):
                self.assertEqual(self.run_script(*args).returncode, 2)

    def test_runs_from_a_file_too(self):
        self.assertEqual(self.run_script("prepare", TOKEN, stdin=False).returncode, 0)

    def test_handoff_ends_only_the_session_with_the_token(self):
        self.run_script("prepare", TOKEN)
        result = self.login_shell(TOKEN)
        self.assertEqual(result.returncode, 0)
        self.assertIn("Your Linux account is ready", result.stdout)
        self.assertNotIn("SHELL-STAYED", result.stdout)
        for token in ("", "wrong", TOKEN + "0"):
            with self.subTest(token=token):
                result = self.login_shell(token)
                self.assertEqual(result.returncode, 7)
                self.assertIn("SHELL-STAYED", result.stdout)
        self.run_script("finish")
        self.assertEqual(self.login_shell(TOKEN).returncode, 7)

    @unittest.skipUnless(shutil.which("setpriv") or os.geteuid() == 0, "needs setpriv")
    def test_handoff_never_ends_a_root_shell(self):
        self.run_script("prepare", TOKEN)
        self.assertEqual(self.login_shell(TOKEN, as_root=True).returncode, 7)


class LoginShell(unittest.TestCase):
    """first-run.sh login-shell UID against a fake passwd; it prints instead of running usermod."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        (self.root / "etc").mkdir()
        (self.root / "etc/shells").write_text("/bin/sh\n/bin/bash\n/usr/bin/bash\n/bin/zsh\n/usr/bin/zsh\n")
        zsh = self.root / "usr/bin/zsh"
        zsh.parent.mkdir(parents=True)
        zsh.write_text("#!/bin/sh\n")
        zsh.chmod(0o755)
        self.home = self.root / "home/ada"
        (self.home / ".local/share/ssc").mkdir(parents=True)
        (self.home / ".local/share/ssc/state.json").write_text("{}\n")
        self.passwd("/bin/bash")

    def passwd(self, shell):
        (self.root / "etc/passwd").write_text(
            "root:x:0:0:root:/root:/bin/bash\n"
            f"ada:x:1000:1000::/home/ada:{shell}\n"
            "other:x:1001:1001::/home/other:/bin/bash\n")

    def run_script(self, uid):
        env = dict(os.environ, SSC_FIRST_RUN_ROOT=str(self.root))
        return subprocess.run(["sh", str(SCRIPT), "login-shell", uid], env=env, capture_output=True, text=True)

    def test_changes_the_shell_the_account_was_created_with(self):
        for shell in ("/bin/bash", "/usr/bin/bash", "/bin/sh"):
            with self.subTest(shell=shell):
                self.passwd(shell)
                result = self.run_script("1000")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("would run: usermod --shell /usr/bin/zsh ada", result.stdout)

    def test_zsh_already_is_nothing_to_do(self):
        self.passwd("/usr/bin/zsh")
        result = self.run_script("1000")
        self.assertEqual(result.returncode, 0)
        self.assertNotIn("usermod", result.stdout)

    def test_keeps_a_login_shell_of_the_users_own(self):
        self.passwd("/usr/bin/fish")
        result = self.run_script("1000")
        self.assertEqual(result.returncode, 4)
        self.assertIn("kept=/usr/bin/fish", result.stdout)

    def test_refuses_root_missing_accounts_and_accounts_without_ssc(self):
        self.assertEqual(self.run_script("0").returncode, 1)
        self.assertEqual(self.run_script("4242").returncode, 1)
        result = self.run_script("1001")
        self.assertEqual(result.returncode, 1)
        self.assertIn("SSC is not installed for other", result.stderr)
        self.assertEqual(self.run_script("10x").returncode, 2)

    def test_needs_zsh_listed_in_etc_shells(self):
        (self.root / "etc/shells").write_text("/bin/sh\n/bin/bash\n")
        result = self.run_script("1000")
        self.assertEqual(result.returncode, 1)
        self.assertIn("not listed in /etc/shells", result.stderr)


@unittest.skipUnless(shutil.which("shellcheck"), "shellcheck is not installed")
class Lint(unittest.TestCase):
    def test_shellcheck(self):
        result = subprocess.run(["shellcheck", "-s", "sh", str(SCRIPT)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)


if __name__ == "__main__":
    unittest.main()
