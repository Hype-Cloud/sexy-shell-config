"""Touch ID for sudo on macOS (issue #34): touch_id.sh against a fake /etc/pam.d,
and install.py's --touch-id. No test runs the real sudo or changes /etc."""
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "touch_id.sh"
MARK = "# Added by Sexy Shell Config: Touch ID for sudo (ssc touch-id off removes it)"
LINE = "auth       sufficient     pam_tid.so"
HEADER = "# sudo_local: local config file which survives system update and is included for sudo"
# /etc/pam.d/sudo on macOS 14 and later, and on macOS 13 (no sudo_local).
SUDO = """# sudo: auth account password session
auth       include        sudo_local
auth       sufficient     pam_smartcard.so
auth       required       pam_opendirectory.so
account    required       pam_permit.so
password   required       pam_deny.so
session    required       pam_permit.so
"""
SUDO_13 = SUDO.replace("auth       include        sudo_local\n", "")
MAC = platform.system() == "Darwin"


class Fakes(unittest.TestCase):
    """A fake pam.d, uname, osascript, and a sudo that runs install and rm without root."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.pam = self.root / "pam.d"
        self.pam.mkdir()
        (self.pam / "sudo").write_text(SUDO)
        self.local = self.pam / "sudo_local"
        self.home = self.root / "home"
        self.home.mkdir()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.sudo()
        self.tool("uname", 'case "$1" in -s) echo Darwin ;; *) /usr/bin/uname "$@" ;; esac\n')
        self.tool("osascript", "echo yes\n")

    def tool(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def sudo(self, works=True, corrupt=False, edit=False):
        """sudo runs touch_id.sh's root command (a /bin/sh -c guard) without root.
        install is a fake: the real one cannot set the owner root without root.
        edit: someone changes sudo_local during the password prompt."""
        self.tool("sudo", f'''echo "sudo $*" >> "{self.root}/log"
            [ "$1" = -p ] && shift 2
            {"" if works else "exit 1"}
            {f'chmod u+w "{self.local}" 2>/dev/null; echo "# edited meanwhile" >> "{self.local}"' if edit else ""}
            [ "$1" = /bin/sh ] || exit 99
            shift
            PATH="{self.root}/root-bin:$PATH" exec /bin/sh "$@"\n''')
        root_bin = self.root / "root-bin"
        root_bin.mkdir(exist_ok=True)
        install = root_bin / "install"
        install.write_text(f'''#!/bin/sh
            while [ $# -gt 2 ]; do [ "$1" = -m ] && mode=$2; shift; done
            [ -e "$2" ] && chmod 644 "$2"
            cat "$1" > "$2" {'&& echo garbage >> "$2"' if corrupt else ""}
            chmod "$mode" "$2"\n''')
        install.chmod(0o755)

    def env(self, **extra):
        return dict(os.environ, PATH=f"{self.bin}:/usr/bin:/bin", HOME=str(self.home),
                    SSC_PAM_DIR=str(self.pam), **extra)

    def run_script(self, *args):
        return subprocess.run(["sh", SCRIPT, *args], env=self.env(), capture_output=True, text=True, timeout=30)

    def log(self):
        path = self.root / "log"
        return path.read_text().splitlines() if path.exists() else []

    def state(self):
        return self.run_script("state").stdout.strip()

    def make_local(self, text, mode=0o444):
        self.local.write_text(text)
        os.chmod(self.local, mode)


@unittest.skipUnless(MAC, "touch_id.sh reads file modes with macOS stat")
class TouchIdScriptTests(Fakes):
    def test_turning_on_creates_sudo_local_with_apple_s_line_only(self):
        result = self.run_script("on")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.local.read_text(), f"{HEADER}\n{MARK}\n{LINE}\n")
        self.assertIn("system setting for every account", result.stdout)
        self.assertIn("Your password keeps working", result.stdout)
        call = self.log()[0].split()
        self.assertEqual(call[:4], ["sudo", "-p", "Mac", "password"])
        self.assertEqual(call[call.index("install"):call.index("install") + 8],
                         ["install", "-S", "-o", "root", "-g", "wheel", "-m", "444"])
        self.assertEqual((self.pam / "sudo").read_text(), SUDO)  # never changed
        self.assertFalse((self.home / "SSC Backups").exists())  # nothing to back up
        self.assertEqual(self.state(), "on-ssc")

    def test_turning_on_twice_asks_for_nothing(self):
        self.run_script("on")
        (self.root / "log").unlink()
        result = self.run_script("on")
        self.assertEqual(result.returncode, 0)
        self.assertIn("is on (turned on by SSC)", result.stdout)
        self.assertEqual(self.log(), [])
        self.assertEqual(self.local.read_text().count("pam_tid.so"), 1)

    def test_an_existing_sudo_local_keeps_its_lines_mode_and_a_backup(self):
        own = "# mine\nauth       optional       /opt/homebrew/lib/pam/pam_reattach.so\n"
        self.make_local(own, 0o440)
        result = self.run_script("on")
        self.assertEqual(result.returncode, 0, result.stderr)
        text = self.local.read_text()
        self.assertTrue(text.startswith(own))  # pam_reattach stays before pam_tid
        self.assertTrue(text.endswith(f"{MARK}\n{LINE}\n"))
        self.assertIn("-m 440", self.log()[0])
        self.assertEqual(oct(self.local.stat().st_mode & 0o777), "0o440")
        saved = list((self.home / "SSC Backups").glob("*_touch-id/sudo_local"))
        self.assertEqual(len(saved), 1)
        self.assertEqual(saved[0].read_text(), own)
        self.assertIn(str(saved[0].parent), result.stdout)

    def test_a_sudo_local_without_a_final_newline_gets_one_before_ssc_s_line(self):
        self.make_local("# no newline")
        self.run_script("on")
        self.assertEqual(self.local.read_text(), f"# no newline\n{MARK}\n{LINE}\n")

    def test_apple_s_commented_template_line_counts_as_off(self):
        self.make_local("# uncomment following line to enable Touch ID for sudo\n#auth       sufficient     pam_tid.so\n")
        self.assertEqual(self.state(), "off")

    def test_touch_id_the_user_turned_on_is_left_alone(self):
        for where in ("sudo_local", "sudo"):
            with self.subTest(where=where):
                (self.pam / "sudo").write_text(SUDO)
                self.local.unlink(missing_ok=True)
                if where == "sudo_local":
                    self.make_local("auth       sufficient     pam_tid.so\n")
                else:
                    (self.pam / "sudo").write_text("auth       sufficient     pam_tid.so\n" + SUDO)
                before = {path.name: path.read_text() for path in self.pam.iterdir()}
                self.assertEqual(self.state(), "on-system")
                self.assertEqual(self.run_script("on").returncode, 0)
                result = self.run_script("off")
                self.assertEqual(result.returncode, 0)
                self.assertIn("SSC did not turn it on", result.stdout)
                self.assertEqual(self.log(), [])
                self.assertEqual({path.name: path.read_text() for path in self.pam.iterdir()}, before)

    def test_turning_off_removes_only_ssc_s_line(self):
        own = "# mine\nauth       optional       pam_reattach.so\n"
        self.make_local(own)
        self.run_script("on")
        result = self.run_script("off")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.local.read_text(), own)
        self.assertEqual(self.state(), "off")

    def test_turning_off_removes_the_sudo_local_ssc_created(self):
        self.run_script("on")
        (self.root / "log").unlink()
        result = self.run_script("off")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(self.local.exists())
        self.assertEqual(len(self.log()), 1)
        self.assertTrue(self.log()[0].endswith(f" {self.local} rm -f -- {self.local}"), self.log())
        (self.root / "log").unlink()
        self.assertEqual(self.run_script("off").returncode, 0)  # Off again: nothing to do, no password.
        self.assertEqual(self.log(), [])

    def test_older_macos_without_sudo_local_is_not_changed(self):
        (self.pam / "sudo").write_text(SUDO_13)
        result = self.run_script("on")
        self.assertEqual(result.returncode, 1)
        self.assertIn("does not include sudo_local", result.stderr)
        self.assertEqual(self.log(), [])
        self.assertFalse(self.local.exists())

    def test_a_sudo_local_that_is_not_a_plain_file_is_left_alone(self):
        target = self.root / "elsewhere"
        target.write_text("")
        self.local.symlink_to(target)
        result = self.run_script("on")
        self.assertEqual(result.returncode, 1)
        self.assertIn("not a plain, readable file", result.stderr)
        self.assertEqual(self.log(), [])

    def test_a_refused_or_wrong_write_says_so_and_changes_nothing_else(self):
        self.sudo(works=False)  # A wrong password, Ctrl+C, or no administrator.
        result = self.run_script("on")
        self.assertEqual(result.returncode, 1)
        self.assertIn("your password works as before", result.stderr)
        self.assertFalse(self.local.exists())
        self.sudo(corrupt=True)
        result = self.run_script("on")
        self.assertEqual(result.returncode, 1)  # Read back, and found different: says what is there now.
        self.assertIn("could not confirm the result. Now: Touch ID for sudo is on (turned on by SSC).", result.stderr)
        self.assertIn(f"Before, there was no {self.local}.", result.stderr)


@unittest.skipUnless(MAC, "touch_id.sh reads file modes with macOS stat")
class TouchIdFailClosedTests(Fakes):
    """Audit SSC-A01 (#48): every step before sudo is checked; a failed step
    changes nothing and runs no sudo, and sudo_local is only written while it
    is still what SSC read. All against the fake pam.d."""

    OWN = "# mine\nauth       optional       /opt/homebrew/lib/pam/pam_reattach.so\n"

    def turned_on_over_own_rules(self):
        self.make_local(self.OWN)
        self.assertEqual(self.run_script("on").returncode, 0)
        (self.root / "log").unlink()
        return self.local.read_text()

    def assert_nothing_changed(self, result, before, verb):
        self.assertEqual(result.returncode, 1)
        self.assertIn(f"SSC could not turn {verb} Touch ID for sudo", result.stderr)
        self.assertIn("Nothing was changed", result.stderr)
        self.assertEqual(self.log(), [])  # sudo never ran
        self.assertEqual(self.local.read_text() if self.local.exists() else None, before)

    def test_a_failed_transform_never_reads_as_an_empty_file(self):
        # awk fails (a read error, say) after writing nothing: before, the empty
        # output looked like "only SSC's lines" and the whole file was removed.
        before = self.turned_on_over_own_rules()
        self.tool("awk", 'case "$*" in *held*) exit 2 ;; esac\nexec /usr/bin/awk "$@"\n')
        self.assert_nothing_changed(self.run_script("off"), before, "off")

    def test_a_failed_read_while_turning_on_changes_nothing(self):
        self.make_local(self.OWN)
        for tool in ("cat", "tail"):
            with self.subTest(tool=tool):
                self.tool(tool, "exit 1\n")
                self.assert_nothing_changed(self.run_script("on"), self.OWN, "on")
                (self.bin / tool).unlink()

    def test_no_room_for_the_backup_or_the_staged_file_changes_nothing(self):
        before = self.turned_on_over_own_rules()
        backups = self.home / "SSC Backups"
        backups.chmod(0o500)  # Denied, like a full or read-only disk.
        self.addCleanup(backups.chmod, 0o700)
        result = self.run_script("off")
        self.assert_nothing_changed(result, before, "off")
        self.assertIn("could not save a copy", result.stderr)
        backups.chmod(0o700)
        staging = self.root / "staging"
        staging.mkdir(mode=0o500)
        self.addCleanup(staging.chmod, 0o700)
        result = subprocess.run(["sh", SCRIPT, "off"], env=self.env(TMPDIR=str(staging)),
                                capture_output=True, text=True, timeout=30)
        self.assert_nothing_changed(result, before, "off")

    def test_an_edit_made_during_the_password_prompt_is_kept(self):
        for existing in (None, self.OWN):
            with self.subTest(existing=existing):
                self.local.unlink(missing_ok=True)
                if existing:
                    self.make_local(existing)
                self.sudo(edit=True)
                result = self.run_script("on")
                self.assertEqual(result.returncode, 1)
                self.assertIn("changed while SSC was working, so SSC did not write it", result.stderr)
                self.assertEqual(self.local.read_text(), (existing or "") + "# edited meanwhile\n")

    def test_turning_off_removes_only_the_exact_file_ssc_created(self):
        # The same lines plus anything else (here an empty line) is not SSC's
        # file any more: only SSC's pair goes, the file stays.
        self.make_local(f"{HEADER}\n{MARK}\n{LINE}\n\n")
        result = self.run_script("off")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.local.read_text(), f"{HEADER}\n\n")
        # Only SSC's pair, without Apple's header: the result is empty, and
        # an empty file from a successful step is written, not removed.
        self.local.unlink()
        self.make_local(f"{MARK}\n{LINE}\n")
        result = self.run_script("off")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.local.read_text(), "")

    def test_turning_off_keeps_a_copy_of_what_it_changed(self):
        before = self.turned_on_over_own_rules()
        result = self.run_script("off")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.local.read_text(), self.OWN)
        copies = sorted((self.home / "SSC Backups").glob("*_touch-id*/sudo_local"))
        self.assertEqual([path.read_text() for path in copies], [self.OWN, before])  # on's, then off's
        self.assertIn(str(copies[-1].parent), result.stdout)

    def test_a_write_that_reads_back_wrong_names_the_copy(self):
        before = self.turned_on_over_own_rules()
        self.sudo(corrupt=True)
        result = self.run_script("off")
        self.assertEqual(result.returncode, 1)
        self.assertIn("could not confirm the result", result.stderr)
        copy = sorted((self.home / "SSC Backups").glob("*_touch-id*/sudo_local"))[-1]
        self.assertIn(f"saved in {copy}", result.stderr)
        self.assertEqual(sorted(path.read_text() for path in (self.home / "SSC Backups").glob("*/sudo_local")),
                         sorted([self.OWN, before]))

    def test_status_and_usage(self):
        self.assertEqual(self.run_script().stdout, "Touch ID for sudo is off.\n")
        result = self.run_script("bogus")
        self.assertEqual((result.returncode, result.stderr), (2, "Usage: ssc touch-id [status|on|off]\n"))


class TouchIdAvailabilityTests(Fakes):
    def test_only_apple_s_local_authentication_saying_yes_counts(self):
        for answer, expected in (("echo yes", 0), ("echo no", 1), ("exit 1", 1)):
            with self.subTest(answer=answer):
                self.tool("osascript", answer + "\n")
                self.assertEqual(self.run_script("available").returncode, expected)
        (self.bin / "osascript").unlink()
        self.tool("uname", 'echo Linux\n')
        self.assertEqual(self.run_script("available").returncode, 1)

    def test_other_systems_are_not_offered_touch_id(self):
        self.tool("uname", 'echo Linux\n')
        self.assertEqual(self.state(), "unsupported")
        result = self.run_script("on")
        self.assertEqual(result.returncode, 1)
        self.assertIn("macOS feature", result.stderr)
        self.assertEqual(self.log(), [])

    def test_the_local_authentication_check_shows_no_dialog_and_runs_no_policy(self):
        # canEvaluatePolicy only asks whether Touch ID could be used; evaluatePolicy would ask for it.
        source = SCRIPT.read_text()
        self.assertIn("canEvaluatePolicyError(1, null)", source)
        self.assertNotIn("evaluatePolicyLocalizedReason", source)


class InstallerTouchIdTests(Fakes):
    """install.py --touch-id: optional, and never a reason for the installation to fail."""

    def install(self, *args):
        env = self.env(XDG_DATA_HOME=str(self.home / "data"), TERM="dumb")
        env.pop("ZDOTDIR", None)
        return subprocess.run([ROOT / "install.sh", "--skip-deps", *args], env=env, capture_output=True,
                              text=True, timeout=300, stdin=subprocess.DEVNULL)

    def test_a_failed_touch_id_step_does_not_fail_the_installation(self):
        self.sudo(works=False)
        result = self.install("install", "--yes", "--touch-id")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("SSC is installed; Touch ID for sudo is not on. To try again: ssc touch-id on", result.stdout)
        self.assertFalse(self.local.exists())

    def test_without_touch_id_the_installer_never_reads_or_changes_pam(self):
        (self.pam / "sudo").chmod(0o000)  # Any read would fail; restore must not mind either.
        self.addCleanup((self.pam / "sudo").chmod, 0o644)
        for args in (("install", "--yes"), ("install", "--yes", "--no-touch-id")):
            with self.subTest(args=args):
                result = self.install(*args)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertNotIn("Touch ID", result.stdout)
                self.assertEqual(self.log(), [])

    @unittest.skipUnless(MAC, "touch_id.sh reads file modes with macOS stat")
    def test_install_turns_it_on_and_restore_leaves_it_with_the_command_to_turn_it_off(self):
        result = self.install("install", "--yes", "--touch-id")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Touch ID for sudo is on.", result.stdout)
        self.assertEqual(self.state(), "on-ssc")
        result = self.install("restore", "--yes")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Touch ID for sudo, which SSC turned on, stays on. To turn it off:\n"
                      "  sh ~/data/ssc/installer/touch_id.sh off", result.stdout)
        self.assertEqual(self.state(), "on-ssc")


if __name__ == "__main__":
    unittest.main()
