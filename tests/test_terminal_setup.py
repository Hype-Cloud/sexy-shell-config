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
                self.assertFalse((home / "data/hype-dotfiles/terminal-fonts.json").exists())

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
                self.assertFalse((home / "data/hype-dotfiles/write-in-progress").exists())
