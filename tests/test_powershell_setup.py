"""SSC for PowerShell 7 on macOS and Linux (issue #38): powershell_setup.py,
powershell_block.ps1 and install.py --powershell.

Tests marked "real pwsh" run where PowerShell 7 is installed (the macOS CI
runner); the others use a stand-in pwsh that follows powershell_block.ps1's
protocol, so they run everywhere."""
import contextlib
import io
import importlib.util
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import powershell_setup  # noqa: E402

os.environ["SSC_PAM_DIR"] = "/nonexistent/ssc-test-pam.d"
spec = importlib.util.spec_from_file_location("ssc_installer_powershell", ROOT / "install.py")
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)

PWSH = powershell_setup.find_pwsh()
BLOCK_LF = "\n".join(powershell_setup.BLOCK) + "\n"
# The same profiles as tests/windows/native.Tests.ps1: (name, text, part that stays before the block).
PROFILES = (
    ("LF lines", "Set-Alias ll Get-ChildItem\n$x = 1\n", ""),
    ("CRLF lines", "Set-Alias ll Get-ChildItem\r\n", ""),
    ("no final newline", "Set-Alias ll Get-ChildItem", ""),
    ("using statements", "using namespace System.Text\nusing namespace System.IO\n[StringBuilder]::new() | Out-Null\n",
     "using namespace System.Text\nusing namespace System.IO\n"),
    ("a param block", "param([switch]$Quiet)\nWrite-Output 1\n", "param([switch]$Quiet)\n"),
    ("code after a param block on the same line", "param([switch]$Quiet) Write-Output 1\r\n", "param([switch]$Quiet)"),
    ("a param block without a final newline", "param([switch]$Quiet)", "param([switch]$Quiet)"),
)
# A stand-in for pwsh running powershell_block.ps1: reports the profile path
# pwsh would use and puts the block at the top of the copy (FAKE_PWSH_STATUS
# makes it answer something else).
FAKE_PWSH = textwrap.dedent("""\
    #!/usr/bin/env python3
    import os, sys
    from pathlib import Path
    config = os.environ.get("XDG_CONFIG_HOME") or os.path.join(os.environ["HOME"], ".config")
    print(os.environ.get("FAKE_PWSH_PROFILE") or os.path.join(config, "powershell", "profile.ps1"))
    status = os.environ.get("FAKE_PWSH_STATUS")
    if status:
        print(status)
        sys.exit(0)
    copy = Path(sys.argv[-1])
    text = copy.read_text() if copy.exists() else ""
    block = os.environ["SSC_PROFILE_BLOCK"]
    if block.split("\\n")[0] in text:
        print("unchanged")
    else:
        copy.write_text(block + "\\n" + text)
        print("changed")
""")


def snapshot(path):
    return installer.snapshot(path)


class WithoutBlockTests(unittest.TestCase):
    def test_takes_the_block_out_with_its_line_break(self):
        for newline in ("\n", "\r\n"):
            before = f"using namespace System.Text{newline}"
            after = f"Write-Output 1{newline}"
            text = before + newline.join(powershell_setup.BLOCK) + newline + after
            content, blank = powershell_setup.without_block(text.encode())
            self.assertEqual(content, (before + after).encode())
            self.assertFalse(blank)

    def test_a_profile_with_only_the_block_is_blank_after(self):
        self.assertEqual(powershell_setup.without_block(BLOCK_LF.encode()), (b"", True))

    def test_keeps_the_encoding(self):
        for bom, codec in powershell_setup.BOMS:
            text = "Write-Output 'Grüße'\r\n"
            content = bom + (BLOCK_LF + text).encode(codec)
            self.assertEqual(powershell_setup.without_block(content), (bom + text.encode(codec), False))

    def test_refuses_a_block_changed_inside(self):
        lines = list(powershell_setup.BLOCK)
        lines[1] = "# my own note"
        with self.assertRaisesRegex(ValueError, "changed after SSC added it"):
            powershell_setup.without_block(("\n".join(lines) + "\nWrite-Output 1\n").encode())

    def test_no_block_is_none(self):
        self.assertIsNone(powershell_setup.without_block(b"Write-Output 1\n"))

    def test_refuses_a_block_without_end_and_text_in_another_encoding(self):
        with self.assertRaisesRegex(ValueError, "no end line"):
            powershell_setup.without_block((powershell_setup.START + "\nWrite-Output 1\n").encode())
        with self.assertRaisesRegex(ValueError, "not UTF-8 or UTF-16"):
            powershell_setup.without_block(bytes((0x23, 0x20, 0xE9, 0x0D, 0x0A)))


class FindPwshTests(unittest.TestCase):
    def test_windows_pwsh_through_wsl_is_not_this_system_s(self):
        with tempfile.TemporaryDirectory() as temp:
            for name in ("pwsh", "pwsh.exe"):
                (Path(temp) / name).write_text("#!/bin/sh\n")
                (Path(temp) / name).chmod(0o755)
            with mock.patch.dict(os.environ, {"PATH": temp}):
                self.assertEqual(powershell_setup.find_pwsh(), str(Path(temp) / "pwsh"))
                with mock.patch("os.path.realpath", return_value="/mnt/c/Program Files/PowerShell/7/pwsh.exe"):
                    self.assertIsNone(powershell_setup.find_pwsh())

    def test_profile_path_follows_xdg_config_home(self):
        home = Path("/home/someone")
        with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": ""}):
            self.assertEqual(powershell_setup.profile_path(home), home / ".config/powershell/profile.ps1")
        with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": "/elsewhere"}):
            self.assertEqual(powershell_setup.profile_path(home), Path("/elsewhere/powershell/profile.ps1"))


@unittest.skipUnless(PWSH, "real pwsh: PowerShell 7 is not installed here")
class RealPwshTests(unittest.TestCase):
    """powershell_block.ps1 with this system's pwsh and get.ps1's functions."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.home = Path(temp.name).resolve()
        patcher = mock.patch.dict(os.environ, {"HOME": str(self.home), "XDG_CONFIG_HOME": "", "XDG_DATA_HOME": ""})
        patcher.start()
        self.addCleanup(patcher.stop)
        self.profile = powershell_setup.profile_path(self.home)

    def test_pwsh_reports_the_profile_path_ssc_computes(self):
        reported, content, error = powershell_setup.run_block_helper(PWSH, ROOT, None)
        self.assertIsNone(error)
        self.assertEqual(Path(reported), self.profile)
        self.assertEqual(content.decode(), BLOCK_LF, "a new profile gets the block with LF lines")

    def test_block_goes_on_top_and_python_gives_back_the_exact_bytes(self):
        for name, text, prefix in PROFILES:
            with self.subTest(name):
                original = text.encode()
                _, content, error = powershell_setup.run_block_helper(PWSH, ROOT, (original, 0o644))
                self.assertIsNone(error)
                now = content.decode()
                self.assertTrue(now.startswith(prefix + powershell_setup.START), now)
                self.assertTrue(now.endswith(text[len(prefix):]), now)
                _, again, error = powershell_setup.run_block_helper(PWSH, ROOT, (content, 0o644))
                self.assertEqual((again, error), (None, None), "the block is there once")
                self.assertEqual(powershell_setup.without_block(content), (original, False))

    def test_encodings_round_trip(self):
        for bom, codec in powershell_setup.BOMS[:2]:
            original = bom + "Write-Output 'Grüße'\r\n".encode(codec)
            _, content, error = powershell_setup.run_block_helper(PWSH, ROOT, (original, 0o644))
            self.assertIsNone(error)
            self.assertTrue(content.startswith(bom))
            self.assertEqual(powershell_setup.without_block(content), (original, False))

    def test_refuses_what_get_ps1_refuses(self):
        for content, message in ((bytes((0x23, 0x20, 0xE9, 0x0A)), "not UTF-8 or UTF-16"),
                                 (b"function {\n", "syntax error")):
            _, changed, error = powershell_setup.run_block_helper(PWSH, ROOT, (content, 0o644))
            self.assertIsNone(changed)
            self.assertIn(message, error)
            self.assertNotIn(tempfile.gettempdir(), error, "the message names the profile, not SSC's copy")


class InstallTests(unittest.TestCase):
    """install.py --powershell with the stand-in pwsh (or real pwsh where marked)."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir()
        self.data = self.home / "data"
        self.repo = self.root / "repo"
        shutil.copytree(ROOT, self.repo, ignore=shutil.ignore_patterns(".git", "dist", "__pycache__"))
        self.bin = self.root / "bin"
        self.bin.mkdir()
        (self.bin / "pwsh").write_text(FAKE_PWSH)
        (self.bin / "pwsh").chmod(0o755)
        self.env = dict(os.environ, HOME=str(self.home), XDG_DATA_HOME=str(self.data),
                        PATH=f"{self.bin}{os.pathsep}{os.environ['PATH']}")
        for name in ("ZDOTDIR", "XDG_CONFIG_HOME", "FAKE_PWSH_STATUS", "FAKE_PWSH_PROFILE"):
            self.env.pop(name, None)
        self.profile = self.home / ".config/powershell/profile.ps1"
        self.folder = self.data / "ssc/powershell"
        self.record = self.data / "ssc/powershell.json"

    def execute(self, *args, success=True, **env):
        result = subprocess.run([self.repo / "install.sh", "--skip-deps", *args], env=dict(self.env, **env),
                                capture_output=True, text=True, stdin=subprocess.DEVNULL)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result

    def test_install_update_and_restore(self):
        self.profile.parent.mkdir(parents=True)
        self.profile.write_text("Set-Alias ll Get-ChildItem\n")
        self.profile.chmod(0o600)
        result = self.execute("install", "--yes", "--powershell")
        self.assertIn("SSC loads in new PowerShell 7 (pwsh) windows.", result.stdout)
        self.assertEqual(self.profile.read_text(), BLOCK_LF + "Set-Alias ll Get-ChildItem\n")
        self.assertEqual(self.profile.stat().st_mode & 0o777, 0o600, "the profile keeps its permissions")
        for name in powershell_setup.FILES:
            self.assertEqual((self.folder / name).read_bytes(), (ROOT / "config/powershell" / name).read_bytes())
        files = {name: powershell_setup.digest((ROOT / "config/powershell" / name).read_bytes())
                 for name in powershell_setup.FILES}
        self.assertEqual(json.loads(self.record.read_text()),
                         {"enabled": True, "profile": str(self.profile), "created": False, "files": files})
        backup = next((self.home / "SSC Backups").glob("*_pre-install"))
        self.assertEqual((backup / "home/.config/powershell/profile.ps1").read_text(), "Set-Alias ll Get-ChildItem\n")

        (self.folder / "profile.local.ps1").write_text("# mine\n")
        (self.folder / "ssc.omp.json").write_text("{}")
        result = self.execute("update", "--yes")
        self.assertIn("ssc.omp.json is not what SSC wrote, so SSC left it.", result.stdout)
        self.assertEqual((self.folder / "ssc.omp.json").read_text(), "{}", "an update keeps a file changed since")
        (self.folder / "ssc.omp.json").unlink()
        self.execute("update", "--yes")
        self.assertEqual((self.folder / "ssc.omp.json").read_bytes(), (ROOT / "config/powershell/ssc.omp.json").read_bytes(),
                         "an update brings a missing file back")
        self.assertEqual(self.profile.read_text().count(powershell_setup.START), 1)

        result = self.execute("restore", "--yes")
        self.assertIn("SSC's PowerShell 7 setup was removed.", result.stdout)
        self.assertEqual(self.profile.read_text(), "Set-Alias ll Get-ChildItem\n")
        self.assertEqual(sorted(path.name for path in self.folder.iterdir()), ["profile.local.ps1"])
        self.assertFalse(self.record.exists())

    def test_a_profile_ssc_created_is_removed_again(self):
        self.execute("install", "--yes", "--powershell")
        self.assertEqual(self.profile.read_text(), BLOCK_LF)
        self.assertTrue(json.loads(self.record.read_text())["created"])
        self.execute("restore", "--yes")
        self.assertFalse(self.profile.exists())

    def test_turning_it_off_is_remembered(self):
        self.execute("install", "--yes", "--powershell")
        result = self.execute("update", "--yes", "--no-powershell")
        self.assertIn("SSC no longer loads in PowerShell 7.", result.stdout)
        self.assertFalse(self.profile.exists())
        self.assertFalse((self.folder / "profile.ps1").exists())
        self.assertEqual(json.loads(self.record.read_text()), {"enabled": False})
        result = self.execute("update", "--yes")
        self.assertFalse(self.profile.exists())
        self.assertNotIn("ssc update --powershell", result.stdout, "a no is not asked or suggested again")

    def run_main(self, *args, answers=()):
        """install.py in this process, interactive, with ANSWERS to its questions."""
        output = io.StringIO()
        output.isatty = lambda: True
        with mock.patch.dict(os.environ, self.env, clear=True), mock.patch.object(installer, "ROOT", self.repo), \
                mock.patch.object(sys, "argv", ["install.py", "--skip-deps", *args]), \
                mock.patch("sys.stdin.isatty", return_value=True), mock.patch("sys.stdout", output), \
                mock.patch("builtins.input", side_effect=list(answers)) as prompt:
            installer.main()
        return output.getvalue(), [call.args[0] for call in prompt.call_args_list]

    def test_a_first_interactive_installation_asks_and_an_update_does_not(self):
        _, prompts = self.run_main(answers=["", "y"])
        self.assertIn("Set up PowerShell 7 as well? [y/N]", prompts[-1])
        self.assertTrue(json.loads(self.record.read_text())["enabled"])
        self.record.unlink()
        output, prompts = self.run_main("update")
        self.assertEqual(prompts, [])
        self.assertIn("type: ssc update --powershell", output)

    def test_without_a_choice_ssc_only_suggests_it(self):
        result = self.execute("install", "--yes")
        self.assertIn("PowerShell 7 is installed too. To set up SSC there as well, type: ssc update --powershell",
                      result.stdout)
        self.assertFalse(self.profile.exists())
        self.assertFalse(self.record.exists())
        # get.sh sets it up right after this update (#71): no suggestion, no record.
        result = self.execute("update", "--yes", "--powershell-next")
        self.assertNotIn("PowerShell 7 is installed too", result.stdout)
        self.assertFalse(self.record.exists())

    def test_problems_leave_the_profile_and_say_what_to_add(self):
        self.profile.parent.mkdir(parents=True)
        self.profile.write_text("function {\n")
        result = self.execute("install", "--yes", "--powershell",
                              FAKE_PWSH_STATUS="error\tthe profile has a syntax error (Missing name.), so SSC did not change it.")
        self.assertIn(f"SSC could not add its block to {self.profile}: the profile has a syntax error", result.stdout)
        self.assertIn("SSC's files for PowerShell 7 are in place, but PowerShell 7 does not load them yet:",
                      result.stdout)
        self.assertNotIn("SSC loads in new PowerShell 7", result.stdout)
        self.assertIn(powershell_setup.BLOCK[3], result.stdout)
        self.assertEqual(self.profile.read_text(), "function {\n")
        self.assertTrue((self.folder / "profile.ps1").exists(), "SSC's own files are there to load by hand")

        elsewhere = self.root / "elsewhere.ps1"
        result = self.execute("update", "--yes", FAKE_PWSH_PROFILE=str(elsewhere))
        self.assertIn(f"pwsh reads its profile from {elsewhere}", result.stdout)
        self.assertFalse(elsewhere.exists())

    def test_files_ssc_did_not_write_or_that_changed_stay(self):
        self.folder.mkdir(parents=True)
        (self.folder / "ssc.omp.json").write_text('{"mine": true}')
        result = self.execute("install", "--yes", "--powershell")
        self.assertIn(f"{self.folder / 'ssc.omp.json'} is not what SSC wrote, so SSC left it.", result.stdout)
        self.assertEqual((self.folder / "ssc.omp.json").read_text(), '{"mine": true}')
        self.assertEqual(set(json.loads(self.record.read_text())["files"]), {"profile.ps1"})
        (self.folder / "profile.ps1").write_text("# changed by me\n")
        result = self.execute("restore", "--yes")
        self.assertIn(f"{self.folder / 'profile.ps1'} changed after SSC wrote it, so it is yours now", result.stdout)
        self.assertEqual((self.folder / "profile.ps1").read_text(), "# changed by me\n")
        self.assertEqual((self.folder / "ssc.omp.json").read_text(), '{"mine": true}')
        self.assertFalse(self.profile.exists(), "the block (and the profile SSC created) is gone")

    def test_a_block_changed_inside_stays_and_restore_tries_again(self):
        self.execute("install", "--yes", "--powershell")
        edited = self.profile.read_text().replace(powershell_setup.BLOCK[1], "# my own note")
        self.profile.write_text(edited)
        result = self.execute("restore", "--yes")
        self.assertIn("SSC left its block in", result.stdout)
        self.assertIn("not completely removed", result.stdout)
        self.assertEqual(self.profile.read_text(), edited)
        self.assertTrue(json.loads(self.record.read_text())["leftover"])
        self.assertFalse((self.folder / "profile.ps1").exists(), "SSC's own unchanged files still go")
        self.profile.write_text(BLOCK_LF)
        self.execute("restore", "--yes")
        self.assertFalse(self.profile.exists())
        self.assertFalse(self.record.exists())

    def test_the_block_leaves_a_profile_pwsh_no_longer_reads(self):
        self.profile.parent.mkdir(parents=True)
        self.profile.write_text("Set-Alias ll Get-ChildItem\n")
        self.execute("install", "--yes", "--powershell")
        config = self.home / "config"
        moved = config / "powershell/profile.ps1"
        self.execute("update", "--yes", XDG_CONFIG_HOME=str(config))
        self.assertEqual(self.profile.read_text(), "Set-Alias ll Get-ChildItem\n", "the old profile without the block")
        self.assertEqual(moved.read_text(), BLOCK_LF)
        record = json.loads(self.record.read_text())
        self.assertEqual((record["profile"], record["created"], record["previous"]), (str(moved), True, str(self.profile)))
        with mock.patch.dict(os.environ, {"XDG_CONFIG_HOME": str(config)}):
            allowed = powershell_setup.allowed_paths(self.home, self.data / "ssc")
        self.assertLessEqual({self.profile, moved}, allowed, "a recovery journal may name both profiles")
        self.execute("restore", "--yes", XDG_CONFIG_HOME=str(config))
        self.assertFalse(moved.exists())
        self.assertFalse(self.record.exists())

    def test_an_edited_block_keeps_the_old_profile_recorded(self):
        self.execute("install", "--yes", "--powershell")
        edited = self.profile.read_text().replace(powershell_setup.BLOCK[1], "# my own note")
        self.profile.write_text(edited)
        config = self.home / "config"
        result = self.execute("update", "--yes", XDG_CONFIG_HOME=str(config))
        self.assertIn("SSC left its block in", result.stdout)
        self.assertIn("so SSC did not set it up there yet", result.stdout)
        self.assertEqual(self.profile.read_text(), edited)
        self.assertFalse((config / "powershell/profile.ps1").exists())
        self.assertEqual(json.loads(self.record.read_text())["profile"], str(self.profile))

    def test_a_linked_profile_is_not_changed(self):
        self.profile.parent.mkdir(parents=True)
        target = self.root / "dotfiles-profile.ps1"
        target.write_text("# managed elsewhere\n")
        self.profile.symlink_to(target)
        result = self.execute("install", "--yes", "--powershell")
        self.assertIn("a link or not a file, so SSC did not change it", result.stdout)
        self.assertEqual(target.read_text(), "# managed elsewhere\n")
        self.assertTrue(self.profile.is_symlink())

    def test_an_interrupted_write_rolls_the_profile_back(self):
        self.profile.parent.mkdir(parents=True)
        self.profile.write_text("Write-Output 1\n")
        self.execute("install", "--yes")
        real_write = installer.write
        calls = []

        def failing_write(path, value):
            calls.append(path)
            if path == self.data / "ssc" / powershell_setup.RECORD:
                raise OSError("disk full")
            real_write(path, value)

        argv = ["install.py", "--skip-deps", "update", "--yes", "--powershell"]
        with mock.patch.dict(os.environ, {k: v for k, v in self.env.items()}, clear=True), \
                mock.patch.object(installer, "ROOT", self.repo), mock.patch.object(sys, "argv", argv), \
                mock.patch.object(installer, "write", failing_write), contextlib.redirect_stdout(io.StringIO()):
            with self.assertRaisesRegex(OSError, "disk full"):
                installer.main()
        self.assertIn(self.profile, calls, "the profile was written before the failure")
        self.assertEqual(self.profile.read_text(), "Write-Output 1\n")
        self.assertFalse((self.data / "ssc/write-in-progress").exists())

    @unittest.skipUnless(PWSH, "real pwsh: PowerShell 7 is not installed here")
    def test_real_pwsh_loads_ssc_and_restore_gives_the_profile_back(self):
        self.env["PATH"] = os.environ["PATH"]  # This system's pwsh, not the stand-in.
        self.profile.parent.mkdir(parents=True)
        self.profile.write_text("using namespace System.Text\n$global:Mine = 'kept'\n")
        self.execute("install", "--yes", "--powershell")
        loaded = subprocess.run(
            [PWSH, "-NoLogo", "-NonInteractive", "-Command",
             "if (Get-Command Show-SscStatus -ErrorAction Ignore) { 'ssc-loaded' }; $global:Mine"],
            env=dict(self.env, POWERSHELL_TELEMETRY_OPTOUT="1"), capture_output=True, text=True, stdin=subprocess.DEVNULL)
        self.assertIn("ssc-loaded", loaded.stdout, loaded.stdout + loaded.stderr)
        self.assertIn("kept", loaded.stdout)
        self.execute("restore", "--yes")
        self.assertEqual(self.profile.read_text(), "using namespace System.Text\n$global:Mine = 'kept'\n")


if __name__ == "__main__":
    unittest.main()
