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
import contextlib
import io
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "wsl" / "first-run.sh"
MARKER = "# Sexy Shell Config first-run handoff (get.ps1, issue #93)"
TOKEN = "a1" * 16  # A fixed test token of the form get.ps1 uses.


STATE = "var/lib/sexy-shell-config/wsl-first-run"
STATE_MARKER = "# Sexy Shell Config: first run of this WSL distribution (get.ps1, issue #93)"
OTHER_TOKEN = "b2" * 16


class Root(unittest.TestCase):
    """A fake distribution root: os-release, passwd, shells, Zsh."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        (self.root / "etc/profile.d").mkdir(parents=True)
        (self.root / "etc/ssl/certs").mkdir(parents=True)
        (self.root / "etc/ssl/certs/ca-certificates.crt").write_text("certificates\n")
        (self.root / "etc/shells").write_text("/bin/sh\n/bin/bash\n/usr/bin/bash\n/bin/zsh\n/usr/bin/zsh\n")
        for shell in ("usr/bin/zsh", "bin/bash", "usr/bin/fish"):
            path = self.root / shell
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("#!/bin/sh\n")
            path.chmod(0o755)
        self.os_release("debian")
        # An account that is there before SSC prepares: never adopted.
        self.accounts = {"other": (1001, "/bin/bash")}
        self.write_passwd()
        self.state = self.root / STATE

    def os_release(self, system):
        (self.root / "etc/os-release").write_text(f'PRETTY_NAME="Test"\nID={system}\nVERSION_ID="1"\n')

    def write_passwd(self):
        lines = ["root:x:0:0:root:/root:/bin/bash", "nobody:x:65534:65534::/nonexistent:/usr/sbin/nologin"]
        lines += [f"{name}:x:{uid}:{uid}::/home/{name}:{shell}" for name, (uid, shell) in self.accounts.items()]
        (self.root / "etc/passwd").write_text("\n".join(lines) + "\n")

    def create_account(self, name="ada", uid=1000, shell="/bin/bash", ssc=True):
        """What the distribution's own setup does, and then get.sh."""
        self.accounts[name] = (uid, shell)
        self.write_passwd()
        if ssc:
            state = self.root / "home" / name / ".local/share/ssc"
            state.mkdir(parents=True, exist_ok=True)
            (state / "state.json").write_text("{}\n")

    def handoff(self, token=TOKEN):
        return self.root / f"etc/profile.d/00-ssc-first-run-{token}.sh"

    def run_script(self, *args, root=True, stdin=True):
        env = dict(os.environ, SSC_FIRST_RUN_ROOT=str(self.root) if root else "")
        if stdin:
            # As get.ps1 runs it: the script on standard input (sh -s).
            with SCRIPT.open("rb") as script:
                return subprocess.run(["sh", "-s", "--", *args], stdin=script, env=env, capture_output=True,
                                      text=True, timeout=60)
        return subprocess.run(["sh", str(SCRIPT), *args], env=env, capture_output=True, text=True, timeout=60)

    def decision(self):
        lines = [line for line in self.state.read_text().splitlines() if line.startswith("login-shell=")]
        return lines[0].split("=", 1)[1] if lines else None


class FirstRun(Root):
    def login_shell(self, token, as_root=False, script="echo SHELL-STAYED; exit 7"):
        """A bash shell that runs the handoffs first, as /etc/profile would, as a
        user other than root (through setpriv when the tests run as root). The
        handoffs' text is passed in, so no file has to be readable to that user."""
        handoffs = "\n".join(path.read_text() for path in sorted((self.root / "etc/profile.d").glob("*.sh")))
        env = {"PATH": os.environ["PATH"], "HOME": "/", "SSC_FIRST_RUN": token}
        command = ["bash", "--noprofile", "--norc", "-c", f"{handoffs}\n{script}"]
        if os.geteuid() == 0 and not as_root:
            command = ["setpriv", "--reuid=65534", "--regid=65534", "--clear-groups", *command]
        elif os.geteuid() != 0 and as_root:
            self.skipTest("needs root")
        return subprocess.run(command, env=env, cwd="/", capture_output=True, text=True, timeout=60)

    def test_refuses_the_real_root_in_tests(self):
        result = self.run_script("finish", TOKEN, root=False)
        self.assertEqual(result.returncode, 2)
        self.assertIn("never use the real /etc", result.stderr)

    def test_prepare_writes_the_handoff_and_finish_removes_it(self):
        result = self.run_script("prepare", TOKEN)
        self.assertEqual(result.returncode, 0, result.stderr)
        text = self.handoff().read_text()
        self.assertTrue(text.startswith(MARKER + "\n"))
        self.assertIn(f'"${{SSC_FIRST_RUN:-}}" = {TOKEN} ]', text)
        self.assertEqual(oct(self.handoff().stat().st_mode & 0o777), "0o644")
        self.assertEqual(list((self.root / "etc/profile.d").iterdir()), [self.handoff()])  # No temporary file left.
        self.assertEqual(subprocess.run(["sh", "-n", str(self.handoff())], timeout=60).returncode, 0)
        self.assertEqual(self.run_script("finish", TOKEN).returncode, 0)
        self.assertFalse(self.handoff().exists())
        self.assertEqual(self.run_script("finish", TOKEN).returncode, 0)  # Twice is fine.

    def test_prepare_notes_the_accounts_already_there_once(self):
        self.run_script("prepare", TOKEN)
        self.assertEqual(self.state.read_text(), f"{STATE_MARKER}\naccounts=1001\n")
        self.assertEqual(oct(self.state.stat().st_mode & 0o777), "0o644")
        # A first run tried again keeps what was there at the first prepare.
        self.create_account("late", 1002, ssc=False)
        self.run_script("prepare", OTHER_TOKEN)
        self.assertIn("accounts=1001\n", self.state.read_text())

    def test_overlapping_runs_each_keep_their_own_handoff(self):
        self.assertEqual(self.run_script("prepare", TOKEN).returncode, 0)
        self.assertEqual(self.run_script("prepare", OTHER_TOKEN).returncode, 0)
        self.assertTrue(self.handoff().exists() and self.handoff(OTHER_TOKEN).exists())
        # Each session is ended by its own token, whatever else is there.
        for token in (TOKEN, OTHER_TOKEN):
            with self.subTest(token=token):
                self.assertEqual(self.login_shell(token).returncode, 0)
        self.run_script("finish", TOKEN)
        self.assertFalse(self.handoff().exists())
        self.assertTrue(self.handoff(OTHER_TOKEN).exists())
        self.assertEqual(self.login_shell(OTHER_TOKEN).returncode, 0)
        self.assertEqual(self.login_shell(TOKEN).returncode, 7)

    def test_supports_only_ubuntu_and_debian(self):
        for system, code in (("ubuntu", 0), ("debian", 0), ("fedora", 3), ("linuxmint", 3), ("arch", 3)):
            with self.subTest(system=system):
                self.os_release(system)
                result = self.run_script("prepare", TOKEN)
                self.assertEqual(result.returncode, code, result.stderr)
                if code:
                    self.assertIn(f"id={system}", result.stdout)
                    self.assertFalse(self.handoff().exists())
                self.run_script("finish", TOKEN)

    def test_rejects_a_token_that_is_not_plain(self):
        for token in ("", "a b", "x;rm -rf /", "$(id)", "a'b", "../x"):
            with self.subTest(token=token):
                self.assertEqual(self.run_script("prepare", token).returncode, 2)
                self.assertEqual(self.run_script("finish", token).returncode, 2)
                self.assertEqual(list((self.root / "etc/profile.d").iterdir()), [])

    def test_never_replaces_or_removes_files_that_are_not_ssc(self):
        self.handoff().write_text("echo mine\n")
        for args in (("prepare", TOKEN), ("finish", TOKEN)):
            with self.subTest(args=args):
                result = self.run_script(*args)
                self.assertEqual(result.returncode, 1)
                self.assertIn("not SSC's", result.stderr)
                self.assertEqual(self.handoff().read_text(), "echo mine\n")
        self.handoff().unlink()
        self.state.parent.mkdir(parents=True, exist_ok=True)
        self.state.write_text("mine\n")
        result = self.run_script("prepare", TOKEN)
        self.assertEqual(result.returncode, 1)
        self.assertEqual(self.state.read_text(), "mine\n")
        self.assertFalse(self.handoff().exists())

    def test_wrong_use(self):
        for args in ((), ("unknown",), ("prepare",), ("finish",), ("finish", TOKEN, "x"), ("login-shell",),
                     ("adopt",), ("restore-login-shell",), ("adopt", "10x")):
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
        self.run_script("finish", TOKEN)
        self.assertEqual(self.login_shell(TOKEN).returncode, 7)

    @unittest.skipUnless(shutil.which("setpriv") or os.geteuid() == 0, "needs setpriv")
    def test_handoff_never_ends_a_root_shell(self):
        self.run_script("prepare", TOKEN)
        self.assertEqual(self.login_shell(TOKEN, as_root=True).returncode, 7)


class LoginShell(Root):
    """adopt, login-shell and restore-login-shell against a fake passwd; usermod is printed, not run."""

    def setUp(self):
        super().setUp()
        self.run_script("prepare", TOKEN)
        self.run_script("finish", TOKEN)

    def set_shell(self, name, shell):
        self.accounts[name] = (self.accounts[name][0], shell)
        self.write_passwd()

    def first_run(self, shell="/bin/bash"):
        """The account the distribution's setup creates, adopted, with SSC installed."""
        self.create_account(shell=shell)
        result = self.run_script("adopt", "1000")
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_adopts_only_the_account_created_after_prepare(self):
        self.create_account()
        self.assertEqual(self.run_script("adopt", "1001").returncode, 5)  # There before SSC.
        self.assertEqual(self.run_script("adopt", "0").returncode, 1)
        self.assertEqual(self.run_script("adopt", "4242").returncode, 1)  # No such account.
        self.assertEqual(self.run_script("adopt", "1000").returncode, 0)
        self.assertEqual(self.run_script("adopt", "1000").returncode, 0)  # Again: the same answer.
        self.create_account("second", 1003)
        self.assertEqual(self.run_script("adopt", "1003").returncode, 5)  # Only one.
        self.assertIn("account=1000\n", self.state.read_text())

    def test_never_changes_an_account_ssc_did_not_see_created(self):
        self.create_account()
        for uid in ("1000", "1001"):
            with self.subTest(uid=uid):
                result = self.run_script("login-shell", uid)
                self.assertEqual(result.returncode, 5)
                self.assertNotIn("usermod", result.stdout)
        # Without SSC's first run at all, nothing is adopted or changed.
        self.state.unlink()
        self.assertEqual(self.run_script("adopt", "1000").returncode, 5)
        self.assertEqual(self.run_script("login-shell", "1000").returncode, 5)

    def test_changes_the_shell_it_was_created_with_once_and_keeps_it_for_restore(self):
        for shell in ("/bin/bash", "/usr/bin/bash", "/bin/sh"):
            with self.subTest(shell=shell):
                self.setUp()
                self.first_run(shell)
                result = self.run_script("login-shell", "1000")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("would run: usermod --shell /usr/bin/zsh ada", result.stdout)
                self.assertIn(f"changed={shell}", result.stdout)
                self.assertEqual(self.decision(), f"changed {shell} /usr/bin/zsh")
                # Done: a later run (an update) changes nothing.
                self.set_shell("ada", "/usr/bin/zsh")
                result = self.run_script("login-shell", "1000")
                self.assertEqual((result.returncode, result.stdout), (6, "done=changed\n"))

    def test_a_change_a_stop_interrupted_is_made_on_the_next_run(self):
        self.first_run()
        self.run_script("login-shell", "1000")  # The decision is kept; usermod "did not run":
        result = self.run_script("login-shell", "1000")  # still /bin/bash in passwd.
        self.assertIn("would run: usermod --shell /usr/bin/zsh ada", result.stdout)

    def test_never_changes_it_again_after_you_chose_another_shell(self):
        self.first_run()
        self.run_script("login-shell", "1000")
        self.set_shell("ada", "/usr/bin/fish")
        result = self.run_script("login-shell", "1000")
        self.assertEqual((result.returncode, result.stdout), (6, "done=changed\n"))

    def test_zsh_already_is_nothing_to_do(self):
        self.first_run("/usr/bin/zsh")
        result = self.run_script("login-shell", "1000")
        self.assertEqual((result.returncode, result.stdout), (0, "done=unchanged\n"))
        self.assertEqual(self.run_script("restore-login-shell", "1000").returncode, 6)

    def test_keeps_a_login_shell_of_the_users_own(self):
        self.first_run("/usr/bin/fish")
        result = self.run_script("login-shell", "1000")
        self.assertEqual(result.returncode, 4)
        self.assertIn("kept=/usr/bin/fish", result.stdout)
        self.assertEqual(self.run_script("login-shell", "1000").returncode, 6)

    def test_needs_ssc_and_zsh_in_etc_shells(self):
        self.create_account(ssc=False)
        self.run_script("adopt", "1000")
        result = self.run_script("login-shell", "1000")
        self.assertEqual(result.returncode, 1)
        self.assertIn("SSC is not installed for ada", result.stderr)
        self.assertIsNone(self.decision())
        self.create_account()
        (self.root / "etc/shells").write_text("/bin/sh\n/bin/bash\n")
        result = self.run_script("login-shell", "1000")
        self.assertEqual(result.returncode, 1)
        self.assertIn("not listed in /etc/shells", result.stderr)
        self.assertIsNone(self.decision())  # Undecided: a later run tries again.

    def test_removes_handoffs_that_interrupted_runs_left(self):
        self.run_script("prepare", OTHER_TOKEN)  # Never finished.
        mine = self.root / "etc/profile.d/00-ssc-first-run-mine.sh"
        mine.write_text("echo mine\n")
        self.first_run()
        self.run_script("login-shell", "1000")
        self.assertEqual(sorted(p.name for p in (self.root / "etc/profile.d").iterdir()), [mine.name])

    def test_restore_gives_back_the_shell_it_had(self):
        self.first_run()
        self.run_script("login-shell", "1000")
        self.set_shell("ada", "/usr/bin/zsh")
        result = self.run_script("restore-login-shell", "1000")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("would run: usermod --shell /bin/bash ada", result.stdout)
        self.assertIn("restored=/bin/bash", result.stdout)
        self.assertEqual(self.decision(), "restored /bin/bash")
        # Restored stays restored: an update does not set Zsh again.
        self.set_shell("ada", "/bin/bash")
        result = self.run_script("login-shell", "1000")
        self.assertEqual((result.returncode, result.stdout), (6, "done=restored\n"))
        self.assertEqual(self.run_script("restore-login-shell", "1000").returncode, 6)

    def test_restore_keeps_a_shell_you_changed_since(self):
        self.first_run()
        self.run_script("login-shell", "1000")
        self.set_shell("ada", "/usr/bin/fish")
        result = self.run_script("restore-login-shell", "1000")
        self.assertEqual(result.returncode, 4)
        self.assertIn("kept=/usr/bin/fish", result.stdout)
        self.assertNotIn("usermod", result.stdout)
        self.assertEqual(self.decision(), "yours /usr/bin/fish")

    def test_restore_without_anything_to_restore(self):
        self.create_account()
        for uid in ("1000", "1001"):
            self.assertEqual(self.run_script("restore-login-shell", uid).returncode, 6)


class LinuxRestoreNote(unittest.TestCase):
    """install.py's note after a restore inside Linux (wsl_login_shell_note)."""

    def setUp(self):
        sys.path.insert(0, str(ROOT))
        import install
        self.note = install.wsl_login_shell_note
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.state = Path(temp.name) / "wsl-first-run"

    def write(self, *lines):
        self.state.write_text(STATE_MARKER + "\n" + "".join(line + "\n" for line in lines))

    def test_says_how_to_go_back_while_zsh_is_what_ssc_set(self):
        self.write("accounts=", "account=1000", "login-shell=changed /bin/bash /usr/bin/zsh")
        note = self.note(self.state, 1000, "/usr/bin/zsh")
        self.assertIn("chsh -s /bin/bash", note)

    def test_says_nothing_otherwise(self):
        self.write("accounts=", "account=1000", "login-shell=changed /bin/bash /usr/bin/zsh")
        self.assertIsNone(self.note(self.state, 1001, "/usr/bin/zsh"))  # Another account.
        self.assertIsNone(self.note(self.state, 1000, "/usr/bin/fish"))  # Changed since.
        self.assertIsNone(self.note(self.state, 1000, "/bin/bash"))  # Back already.
        self.write("accounts=", "account=1000", "login-shell=restored /bin/bash")
        self.assertIsNone(self.note(self.state, 1000, "/bin/bash"))
        self.assertIsNone(self.note(Path(self.state.parent, "missing"), 1000, "/usr/bin/zsh"))


class LinuxRestoreOffer(unittest.TestCase):
    """After a restore inside Linux, the earlier login shell is offered back (#93)."""

    def setUp(self):
        sys.path.insert(0, str(ROOT))
        import install
        self.offer = install.offer_wsl_login_shell
        self.runs = []

    def run_chsh(self, code):
        def run(command):
            self.runs.append(command)
            return subprocess.CompletedProcess(command, code)
        return run

    def test_yes_runs_chsh_as_the_user_and_says_what_starts_now(self):
        with contextlib.redirect_stdout(io.StringIO()) as shown:
            lines, shell = self.offer("/bin/bash", True, False, ask=lambda *_: "y", run=self.run_chsh(0))
        self.assertEqual(self.runs, [["chsh", "-s", "/bin/bash"]])  # chsh asks for the password itself.
        self.assertEqual(shell, "original")
        self.assertIn("before, it was /bin/bash", shown.getvalue())
        self.assertEqual(lines, ["Your login shell is /bin/bash again. New terminal windows start it."])

    def test_no_keeps_zsh_and_explains_its_first_time_setup(self):
        lines, shell = self.offer("/bin/bash", True, False, ask=lambda *_: "n", run=self.run_chsh(0))
        self.assertEqual(self.runs, [])
        self.assertEqual(shell, "zsh")
        self.assertIn("Zsh stays your login shell. To use /bin/bash again later: chsh -s /bin/bash", lines)
        self.assertTrue(any("zsh-newuser-install" in line for line in lines))
        # A cancel (Ctrl+C, X) is a no.
        self.assertEqual(self.offer("/bin/bash", True, False, ask=lambda *_: None)[1], "zsh")

    def test_a_failed_chsh_says_how_to_do_it(self):
        lines, shell = self.offer("/bin/bash", True, False, ask=lambda *_: "y", run=self.run_chsh(1))
        self.assertEqual(shell, "zsh")
        self.assertIn("The login shell was not changed. To do it yourself: chsh -s /bin/bash", lines)

    def test_without_a_terminal_only_says_how(self):
        lines, shell = self.offer("/bin/bash", False, False, ask=self.fail, run=self.run_chsh(0))
        self.assertEqual(self.runs, [])
        self.assertIn("chsh -s /bin/bash", lines[0])

    def test_through_the_windows_installer_it_asks_there(self):
        self.assertEqual(self.offer("/bin/bash", True, True, ask=self.fail, run=self.run_chsh(0)), ([], "unchanged"))
        self.assertEqual(self.runs, [])


@unittest.skipUnless(shutil.which("shellcheck"), "shellcheck is not installed")
class Lint(unittest.TestCase):
    def test_shellcheck(self):
        result = subprocess.run(["shellcheck", "-s", "sh", str(SCRIPT)], capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout)


if __name__ == "__main__":
    unittest.main()
