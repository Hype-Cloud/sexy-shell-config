import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import sys
import unittest
from unittest.mock import call, patch

import install
import terminal_setup


class TerminalSetupTests(unittest.TestCase):
    def run_launcher(self, answers, python_status=0, version_ok=True, extra=()):
        with tempfile.TemporaryDirectory() as directory:
            volume = Path(directory)
            (volume / ".ssc").mkdir()
            binary = volume / "bin"
            binary.mkdir()
            python = binary / "python3"
            python.write_text(
                '#!/bin/bash\n'
                f'if [ "$1" = -c ]; then exit {0 if version_ok else 1}; fi\n'
                'printf "\\nPYTHON:%s|%s|%s\\n" "$SSC_LAUNCHER" "$PWD" "$*"\n'
                f'exit {python_status}\n'
            )
            python.chmod(0o755)
            launcher = volume / "Install Sexy Shell Config.command"
            shutil.copy2(install.ROOT / "macos/install-from-dmg.sh", launcher)
            env = dict(os.environ, PATH=f"{binary}:{os.environ['PATH']}")
            result = subprocess.run([launcher, *extra], input=answers, text=True,
                                    capture_output=True, env=env)
            calls = [line.removeprefix("PYTHON:").split("|", 2) for line in result.stdout.splitlines()
                     if line.startswith("PYTHON:")]
            for launcher_env, cwd, _ in calls:
                self.assertEqual(launcher_env, "disk-image")
                self.assertEqual(Path(cwd).resolve(), (volume / ".ssc").resolve())
            return result, [call[2] for call in calls]

    def test_disk_image_has_one_launcher_that_calls_python_directly(self):
        prefix = "-B -E -s install.py "
        cases = {
            "1\n\n": "install --yes --install-homebrew --macos-terminal --force-nano",
            "1\ny\n": "install --yes --install-homebrew --macos-terminal --force-nano",
            "2\nn\n": "install --yes --install-homebrew --macos-terminal --no-force-nano --with-iterm2",
            "3\ny\n": "restore --yes --macos-terminal",
        }
        for answers, expected in cases.items():
            with self.subTest(answers=answers):
                result, calls = self.run_launcher(answers)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(calls, [prefix + expected])
        result, calls = self.run_launcher("3\ny\n", extra=("--dry-run",))
        self.assertEqual(calls, [prefix + "restore --yes --macos-terminal --dry-run"])
        self.assertEqual(len(list((install.ROOT / "macos").glob("*.command"))), 0)

    def test_disk_image_launcher_cancels_without_running_python(self):
        for answers in ("", "X\n", "x\n", "9\n", "1\nx\n", "3\n\n", "3\nn\n"):
            with self.subTest(answers=answers):
                result, calls = self.run_launcher(answers)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(calls, [])
        result, calls = self.run_launcher("1\nmaybe\n")
        self.assertEqual((result.returncode, calls), (1, []))

    def test_disk_image_launcher_reports_failures(self):
        result, calls = self.run_launcher("1\n\n", python_status=3)
        self.assertEqual(result.returncode, 3)
        self.assertNotIn("Open a new terminal window", result.stdout)
        result, calls = self.run_launcher("1\n\n", version_ok=False)
        self.assertEqual((result.returncode, calls), (1, []))
        self.assertIn("Command Line Developer Tools", result.stderr)

    def test_terminal_font_passes_the_script_as_text(self):
        with patch.object(terminal_setup.subprocess, "check_output", return_value="Basic\n") as run:
            self.assertEqual(terminal_setup.terminal_font("get", "Basic"), "Basic")
        command = run.call_args.args[0]
        self.assertEqual(command[0], "/usr/bin/osascript")
        self.assertEqual(command[-2:], ["get", "Basic"])
        self.assertTrue(all(isinstance(part, str) for part in command))
        self.assertFalse(any(part.endswith(".applescript") for part in command))
        statements = command[2:-2:2]
        self.assertEqual(set(command[1:-2:2]), {"-e"})
        self.assertEqual(statements[0], "-- Terminal.sdef codes let this compile on runners without a logged-in Terminal.")
        self.assertIn("end run", statements)

    def fake_iterm2(self, default="G-USER", running=False):
        """Simulate iTerm2's preferences domain and process for the profile helpers."""
        import plistlib
        state = {"default": default, "running": running, "writes": []}

        def run(command, **kwargs):
            if command[:2] == ["/usr/bin/defaults", "export"]:
                preferences = {"New Bookmarks": [{"Name": "My Profile", "Guid": "G-USER"}]}
                if state["default"] is not None:
                    preferences["Default Bookmark Guid"] = state["default"]
                return subprocess.CompletedProcess(command, 0, plistlib.dumps(preferences), b"")
            if command[:2] == ["/usr/bin/plutil", "-extract"]:
                exported = plistlib.loads(kwargs["input"])
                if command[2] not in exported:
                    return subprocess.CompletedProcess(command, 1, b"", b"No value at that key path")
                return subprocess.CompletedProcess(command, 0, json.dumps(exported[command[2]]).encode(), b"")
            if command[:2] == ["/usr/bin/defaults", "write"]:
                state["default"] = command[-1]
                state["writes"].append(command[-1])
            elif command[:2] == ["/usr/bin/defaults", "delete"]:
                state["default"] = None
                state["writes"].append(None)
            elif command[0] == "/usr/bin/pgrep":
                return subprocess.CompletedProcess(command, 0 if state["running"] else 1)
            return subprocess.CompletedProcess(command, 0, b"", b"")

        return state, patch.object(terminal_setup.subprocess, "run", side_effect=run)

    def test_iterm2_profile_becomes_default_and_restores_the_previous_one(self):
        with tempfile.TemporaryDirectory() as temp:
            home, record = Path(temp), Path(temp) / "data/iterm2-profile.json"
            state, mocked = self.fake_iterm2()
            with mocked:
                self.assertEqual(terminal_setup.setup_iterm2_profile(home, record), "default")
                profile = json.loads(terminal_setup.iterm2_profile_path(home).read_text())["Profiles"][0]
                self.assertEqual(profile["Guid"], terminal_setup.ITERM2_GUID)
                self.assertEqual(profile["Normal Font"], "MesloLGS-NF-Regular 13")
                self.assertEqual(profile["Dynamic Profile Parent Name"], "My Profile")
                self.assertEqual(state["default"], terminal_setup.ITERM2_GUID)
                # An update keeps the original default and parent in the record.
                self.assertEqual(terminal_setup.setup_iterm2_profile(home, record), "default")
                self.assertEqual(json.loads(record.read_text())["previous_default"], "G-USER")
                self.assertEqual(terminal_setup.remove_iterm2_profile(home, record), "restored")
            self.assertEqual(state["default"], "G-USER")
            self.assertFalse(terminal_setup.iterm2_profile_path(home).exists())
            self.assertFalse(record.exists())
            with mocked:
                self.assertIsNone(terminal_setup.remove_iterm2_profile(home, record))

    def test_iterm2_profile_leaves_the_default_alone_while_iterm2_runs(self):
        with tempfile.TemporaryDirectory() as temp:
            home, record = Path(temp), Path(temp) / "data/iterm2-profile.json"
            state, mocked = self.fake_iterm2(running=True)
            with mocked:
                self.assertEqual(terminal_setup.setup_iterm2_profile(home, record), "added")
                self.assertEqual(state["writes"], [])
                self.assertTrue(terminal_setup.iterm2_profile_path(home).exists())
                state["default"] = terminal_setup.ITERM2_GUID  # The user set it as default by hand.
                self.assertEqual(terminal_setup.remove_iterm2_profile(home, record), "manual")
                self.assertEqual(state["writes"], [])

    def test_iterm2_profile_on_a_fresh_iterm2_has_no_parent_and_restore_clears_the_default(self):
        with tempfile.TemporaryDirectory() as temp:
            home, record = Path(temp), Path(temp) / "data/iterm2-profile.json"
            state, mocked = self.fake_iterm2(default=None)
            with mocked:
                terminal_setup.setup_iterm2_profile(home, record)
                profile = json.loads(terminal_setup.iterm2_profile_path(home).read_text())["Profiles"][0]
                self.assertNotIn("Dynamic Profile Parent Name", profile)
                terminal_setup.remove_iterm2_profile(home, record)
            self.assertEqual(state["writes"], [terminal_setup.ITERM2_GUID, None])

    def test_installer_adds_and_restore_removes_the_iterm2_profile(self):
        with tempfile.TemporaryDirectory() as temp:
            home = Path(temp)
            state, mocked = self.fake_iterm2()
            with mocked, patch.dict(os.environ, {"TERM_PROGRAM": "Apple_Terminal"}):
                self.run_installer(home, "--iterm2-profile")
                self.assertTrue(terminal_setup.iterm2_profile_path(home).exists())
                self.assertEqual(len(list((home / "Library/Fonts").glob("*.ttf"))), 4)
                self.run_installer(home, "restore")
            self.assertFalse(terminal_setup.iterm2_profile_path(home).exists())
            self.assertEqual(state["default"], "G-USER")

    def test_iterm2_installs_or_upgrades_the_stable_cask(self):
        for installed, expected in [
            ("", ["install", "--cask", "iterm2"]),
            ("iterm2\n", ["upgrade", "--cask", "--greedy", "iterm2"]),
        ]:
            with self.subTest(installed=bool(installed)), \
                    patch.object(terminal_setup, "find_brew", return_value="brew"), \
                    patch.object(Path, "exists", return_value=False), \
                    patch.object(terminal_setup.subprocess, "check_output", return_value=installed), \
                    patch.object(terminal_setup.subprocess, "run") as run:
                terminal_setup.install_iterm2(Path("/test-home"))
                self.assertEqual(run.call_args_list, [
                    call(["brew", "update"], check=True),
                    call(["brew", *expected], check=True),
                ])

    def test_iterm2_keeps_an_app_installed_outside_homebrew(self):
        with patch.object(terminal_setup, "find_brew", return_value="brew"), \
                patch.object(Path, "exists", return_value=True), \
                patch.object(terminal_setup.subprocess, "check_output", return_value=""), \
                patch.object(terminal_setup.subprocess, "run") as run:
            terminal_setup.install_iterm2(Path("/test-home"))
            run.assert_not_called()

    def run_installer(self, home, *args):
        with patch.dict(os.environ, {"HOME": str(home), "XDG_DATA_HOME": str(home / "data"), "ZDOTDIR": ""}), \
                patch.object(install, "detect_platform", return_value="macOS Apple Silicon"), \
                patch.object(install.platform, "system", return_value="Darwin"), \
                patch.object(sys, "argv", ["install.py", "--skip-deps", "--yes", *args]):
            install.main()

    def test_install_reinstall_and_restore_only_managed_profile_fonts(self):
        with tempfile.TemporaryDirectory() as temp:
            home = Path(temp)
            profiles = {"Default": "SFMono-Regular", "Startup": "Menlo-Regular"}

            def terminal(action, profile=None, font=None):
                if action in ("default", "startup"):
                    return action.title()
                if action == "set":
                    profiles[profile] = font
                return profiles[profile]

            with patch.object(terminal_setup, "terminal_font", side_effect=terminal):
                self.run_installer(home, "--macos-terminal")
                self.run_installer(home, "update", "--macos-terminal")
                self.assertEqual(set(profiles.values()), {terminal_setup.FONT_NAME})
                self.assertEqual(len(list((home / "Library/Fonts").glob("*.ttf"))), 4)
                profiles["Startup"] = "CustomFont"
                self.run_installer(home, "restore", "--macos-terminal")
                self.assertEqual(profiles, {"Default": "SFMono-Regular", "Startup": "CustomFont"})
                self.assertFalse((home / "data/ssc/terminal-fonts.json").exists())

    def test_profile_font_waits_for_a_font_macos_has_not_registered_yet(self):
        answers = iter(["SFMonoTerminal-Regular", "SFMonoTerminal-Regular", terminal_setup.FONT_NAME])
        with patch.object(terminal_setup, "terminal_font", side_effect=lambda *a: next(answers)) as font, \
                patch.object(terminal_setup.time, "sleep") as sleep:
            terminal_setup.set_profile_font("Clear Dark", terminal_setup.FONT_NAME)
        self.assertEqual(font.call_count, 3)
        self.assertEqual(sleep.call_count, 2)
        with patch.object(terminal_setup, "terminal_font", return_value="SFMonoTerminal-Regular"), \
                patch.object(terminal_setup.time, "sleep"):
            with self.assertRaisesRegex(ValueError, "Clear Dark"):
                terminal_setup.set_profile_font("Clear Dark", terminal_setup.FONT_NAME)

    def test_interruption_after_font_write_rolls_back_shell_and_profiles(self):
        for interruption in (KeyboardInterrupt, SystemExit):
            with self.subTest(interruption=interruption), tempfile.TemporaryDirectory() as temp:
                home = Path(temp)
                rc = home / ".zshrc"
                rc.write_text("# original\n")
                original = {"Default": "SFMono-Regular", "Startup": "Menlo-Regular"}
                profiles = original.copy()

                def terminal(action, profile=None, font=None):
                    if action in ("default", "startup"):
                        return action.title()
                    if action == "set":
                        profiles[profile] = font
                        if profile == "Startup" and font == terminal_setup.FONT_NAME:
                            raise interruption
                    return profiles[profile]

                with patch.object(terminal_setup, "terminal_font", side_effect=terminal):
                    with self.assertRaises(interruption):
                        self.run_installer(home, "--macos-terminal")
                    if interruption is SystemExit:
                        self.run_installer(home, "recover")
                self.assertEqual(rc.read_text(), "# original\n")
                self.assertEqual(profiles, original)
                self.assertFalse((home / "data/ssc/write-in-progress").exists())
