import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import call, patch

import terminal_setup


class TerminalSetupTests(unittest.TestCase):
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

            with patch.dict(os.environ, {"XDG_DATA_HOME": str(home / "data")}), \
                    patch.object(terminal_setup, "terminal_font", side_effect=terminal):
                terminal_setup.setup(home)
                terminal_setup.setup(home)
                self.assertEqual(set(profiles.values()), {terminal_setup.FONT_NAME})
                self.assertEqual(len(list((home / "Library/Fonts").glob("*.ttf"))), 4)
                profiles["Startup"] = "CustomFont"
                terminal_setup.setup(home, restore=True)
                self.assertEqual(profiles, {"Default": "SFMono-Regular", "Startup": "CustomFont"})
                self.assertFalse((home / "data/hype-dotfiles/terminal-fonts.json").exists())
