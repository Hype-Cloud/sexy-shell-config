"""Touch ID for sudo on macOS (issue #34), against a fake /etc/pam.d."""
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import touch_id  # noqa: E402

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


class FakeSudo:
    """Runs SSC's privileged commands without root: install and rm only."""

    def __init__(self, ok=True, corrupt=False):
        self.calls, self.ok, self.corrupt = [], ok, corrupt

    def __call__(self, argv):
        self.calls.append(argv)
        if not self.ok:
            return False
        if argv[0] == "install":
            source, target = Path(argv[-2]), Path(argv[-1])
            content = source.read_text()
            if target.exists():
                os.chmod(target, 0o644)
            target.write_text(content + ("garbage\n" if self.corrupt else ""))
            os.chmod(target, int(argv[argv.index("-m") + 1], 8))
            return True
        if argv[:3] == ["rm", "-f", "--"]:
            Path(argv[3]).unlink(missing_ok=True)
            return True
        raise AssertionError(f"unexpected command {argv}")


class TouchIdTest(unittest.TestCase):
    def setUp(self):
        self.temp = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.temp, ignore_errors=True)
        self.pam = self.temp / "pam.d"
        self.pam.mkdir()
        (self.pam / "sudo").write_text(SUDO)
        self.backups = self.temp / "SSC Backups"
        self.local = self.pam / "sudo_local"
        patcher = mock.patch.object(touch_id.platform, "system", return_value="Darwin")
        patcher.start()
        self.addCleanup(patcher.stop)

    def on(self, run):
        with mock.patch("builtins.print"):
            return touch_id.turn_on(self.pam, self.backups, run)

    def make_local(self, text, mode=0o444):
        self.local.write_text(text)
        os.chmod(self.local, mode)

    def test_turning_on_creates_sudo_local_with_apple_s_line_only(self):
        run = FakeSudo()
        ok, message = self.on(run)
        self.assertTrue(ok, message)
        self.assertEqual(self.local.read_text(), touch_id.NEW_FILE)
        self.assertIn("auth       sufficient     pam_tid.so", self.local.read_text().splitlines())
        self.assertEqual(run.calls[0][:8], ["install", "-S", "-o", "root", "-g", "wheel", "-m", "444"])
        self.assertEqual((self.pam / "sudo").read_text(), SUDO)  # never changed
        self.assertFalse(self.backups.exists())  # nothing to back up
        self.assertEqual(touch_id.state(self.pam)[0], "on-ssc")

    def test_turning_on_twice_asks_for_nothing(self):
        self.on(FakeSudo())
        run = FakeSudo()
        ok, message = self.on(run)
        self.assertTrue(ok)
        self.assertEqual(run.calls, [])
        self.assertEqual(self.local.read_text().count("pam_tid.so"), 1)

    def test_an_existing_sudo_local_keeps_its_lines_mode_and_a_backup(self):
        own = "# mine\nauth       optional       /opt/homebrew/lib/pam/pam_reattach.so\n"
        self.make_local(own, 0o440)
        run = FakeSudo()
        ok, _ = self.on(run)
        self.assertTrue(ok)
        text = self.local.read_text()
        self.assertTrue(text.startswith(own))  # pam_reattach stays before pam_tid
        self.assertTrue(text.endswith(f"{touch_id.MARK}\n{touch_id.LINE}\n"))
        self.assertEqual(run.calls[0][run.calls[0].index("-m") + 1], "440")
        self.assertEqual(oct(self.local.stat().st_mode & 0o777), "0o440")
        saved = list(self.backups.glob("*_touch-id/sudo_local"))
        self.assertEqual(len(saved), 1)
        self.assertEqual(saved[0].read_text(), own)

    def test_a_sudo_local_without_a_final_newline_gets_one_before_ssc_s_line(self):
        self.make_local("# no newline")
        self.on(FakeSudo())
        self.assertEqual(self.local.read_text(), f"# no newline\n{touch_id.MARK}\n{touch_id.LINE}\n")

    def test_apple_s_commented_template_line_counts_as_off(self):
        self.make_local("# uncomment following line to enable Touch ID for sudo\n#auth       sufficient     pam_tid.so\n")
        self.assertEqual(touch_id.state(self.pam)[0], "off")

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
                run = FakeSudo()
                self.assertEqual(touch_id.state(self.pam)[0], "on-system")
                self.assertTrue(self.on(run)[0])
                ok, message = touch_id.turn_off(self.pam, run)
                self.assertTrue(ok)
                self.assertIn("did not turn it on", message)
                self.assertEqual(run.calls, [])
                self.assertEqual({path.name: path.read_text() for path in self.pam.iterdir()}, before)

    def test_turning_off_removes_only_ssc_s_line(self):
        own = "# mine\nauth       optional       pam_reattach.so\n"
        self.make_local(own)
        self.on(FakeSudo())
        run = FakeSudo()
        ok, _ = touch_id.turn_off(self.pam, run)
        self.assertTrue(ok)
        self.assertEqual(self.local.read_text(), own)
        self.assertEqual(touch_id.state(self.pam)[0], "off")

    def test_turning_off_removes_the_sudo_local_ssc_created(self):
        self.on(FakeSudo())
        run = FakeSudo()
        ok, _ = touch_id.turn_off(self.pam, run)
        self.assertTrue(ok)
        self.assertFalse(self.local.exists())
        self.assertEqual(run.calls, [["rm", "-f", "--", str(self.local)]])
        # Off again: nothing to do, no password.
        run = FakeSudo()
        self.assertTrue(touch_id.turn_off(self.pam, run)[0])
        self.assertEqual(run.calls, [])

    def test_older_macos_without_sudo_local_is_not_changed(self):
        (self.pam / "sudo").write_text(SUDO_13)
        run = FakeSudo()
        ok, message = self.on(run)
        self.assertFalse(ok)
        self.assertIn("does not include sudo_local", message)
        self.assertEqual(run.calls, [])
        self.assertFalse(self.local.exists())

    def test_a_sudo_local_that_is_not_a_plain_file_is_left_alone(self):
        target = self.temp / "elsewhere"
        target.write_text("")
        self.local.symlink_to(target)
        run = FakeSudo()
        ok, message = self.on(run)
        self.assertFalse(ok)
        self.assertIn("not a plain file", message)
        self.assertEqual(run.calls, [])

    def test_a_failed_or_wrong_write_says_so(self):
        for run, expected in ((FakeSudo(ok=False), False), (FakeSudo(corrupt=True), False)):
            with self.subTest(ok=run.ok, corrupt=run.corrupt):
                self.local.unlink(missing_ok=True)
                ok, message = self.on(run)
                self.assertIs(ok, expected)
                self.assertIn("could not turn on", message)
        # A refused sudo (wrong password, Ctrl+C) leaves sudo_local as it was.
        self.local.unlink(missing_ok=True)
        self.on(FakeSudo(ok=False))
        self.assertFalse(self.local.exists())

    def test_other_systems_are_not_offered_touch_id(self):
        with mock.patch.object(touch_id.platform, "system", return_value="Linux"):
            run = FakeSudo()
            ok, message = self.on(run)
        self.assertFalse(ok)
        self.assertIn("macOS", message)
        self.assertEqual(run.calls, [])

    def test_restore_names_ssc_s_touch_id_and_how_to_turn_it_off(self):
        home = self.temp / "home"
        note = touch_id.restore_note(home / ".local/share/ssc", home)
        self.assertIn("stays on", note)
        self.assertIn("python3 ~/.local/share/ssc/installer/touch_id.py off", note)


if __name__ == "__main__":
    unittest.main()
