import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import terminal_setup


class TerminalSetupTests(unittest.TestCase):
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
