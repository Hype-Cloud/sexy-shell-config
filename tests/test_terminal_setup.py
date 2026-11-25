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
    def test_disk_image_launchers_call_python_without_a_second_shell_script(self):
        with tempfile.TemporaryDirectory() as directory:
            volume = Path(directory)
            payload = volume / ".ssc"
            payload.mkdir()
            binary = volume / "bin"
            binary.mkdir()
            python = binary / "python3"
            python.write_text('#!/bin/bash\nprintf "PYTHON:%s\\n" "$*"\n')
            python.chmod(0o755)
            template = install.ROOT / "macos/install-from-dmg.sh"
            env = dict(os.environ, PATH=f"{binary}:{os.environ['PATH']}")
            for with_iterm2 in (False, True):
                label = "Install Config with iTerm2" if with_iterm2 else "Install Config"
                launcher = volume / f"{label}.command"
                shutil.copy2(template, launcher)
                preview = subprocess.run([launcher], input="X\n", text=True, capture_output=True,
                                         check=True, env=env)
                self.assertNotIn("PYTHON:", preview.stdout)
                result = subprocess.run([launcher], input="y\nn\n", text=True, capture_output=True,
                                        check=True, env=env)
                args = ("PYTHON:install.py install --yes --install-homebrew "
                        "--macos-terminal --no-force-nano")
                self.assertIn(args + (" --with-iterm2" if with_iterm2 else "") + "\n", result.stdout)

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
