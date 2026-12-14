"""ssc vscode on macOS and Linux (#109): vscode_font.py, Zsh's ssc vscode and
restore. Only files in a temporary HOME; VS Code is never started."""

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import vscode_font  # noqa: E402

KEY = vscode_font.KEY


class JsoncTests(unittest.TestCase):
    def test_adds_and_removes_one_line_in_the_file_s_own_style(self):
        for text in ("{\n}\n", "{\n    // mine\n    \"editor.fontSize\": 14,\n    \"a\": [1, {\"b\": \"}\"}],\n}\n",
                     "{\r\n\t\"x\": true\r\n}\r\n"):
            added = vscode_font.add(text)
            self.assertEqual(vscode_font.current(added)[1], '"MesloLGS NF"')
            self.assertEqual(vscode_font.remove(added), text)
        self.assertIn('\r\n\t"terminal.integrated.fontFamily": "MesloLGS NF",\r\n', vscode_font.add("{\r\n\t\"x\": 1\r\n}"))
        # The last member: its comma before goes with it.
        self.assertEqual(vscode_font.remove('{\n    "a": 1,\n    "%s": "MesloLGS NF"\n}\n' % KEY), '{\n    "a": 1\n}\n')

    def test_refuses_what_it_cannot_change_safely(self):
        for text in ("[]", '{"%s": 1}' % KEY, '{"%s": "a", "%s": "b"}' % (KEY, KEY), '{"a": 1 "b": 2}', "{ /* x",
                     '{"a": "b}', '{"a": 1} {}'):
            with self.assertRaises(vscode_font.Ambiguous, msg=text):
                vscode_font.current(text)

    def test_knows_a_nerd_font_from_a_font_of_your_own(self):
        for family, nerd in (("MesloLGS NF", True), ("'FiraCode Nerd Font', monospace", True), ("Hack NFM", True),
                             ("Consolas", False), ("Menlo, monospace", False), ("NFL Sans", False)):
            self.assertEqual(vscode_font.compatible(json.dumps(family)), nerd, family)


class CommandTests(unittest.TestCase):
    def setUp(self):
        self.home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.home)
        self.data = self.home / "data" / "ssc"
        self.env = {"HOME": str(self.home), "XDG_CONFIG_HOME": str(self.home / "config")}
        self.settings = self.home / "config" / "Code" / "User" / "settings.json"
        fonts = self.home / ".local" / "share" / "fonts"
        fonts.mkdir(parents=True)
        (fonts / vscode_font.FONT_FILE).write_bytes(b"font")

    def run_choice(self, choice, env=None):
        action = {"on": vscode_font.turn_on, "off": vscode_font.turn_off, "show": vscode_font.show}[choice]
        with patch("builtins.print") as printed:
            code = action(self.home, self.data, dict(self.env, **(env or {})), "linux")
        return code, " ".join(" ".join(map(str, c.args)) for c in printed.call_args_list)

    def write(self, text):
        self.settings.parent.mkdir(parents=True, exist_ok=True)
        self.settings.write_bytes(text.encode())

    def test_on_and_off_give_back_the_exact_bytes(self):
        original = b'\xef\xbb\xbf{\r\n    // mine\r\n    "x": true,\r\n}\r\n'
        self.settings.parent.mkdir(parents=True)
        self.settings.write_bytes(original)
        self.assertEqual(self.run_choice("on")[0], 0)
        self.assertTrue(self.settings.read_bytes().startswith(b'\xef\xbb\xbf{\r\n    "%s": "MesloLGS NF",' % KEY.encode()))
        self.assertIn("set by SSC", self.run_choice("show")[1])
        self.assertEqual(self.run_choice("off")[0], 0)
        self.assertEqual(self.settings.read_bytes(), original)
        self.assertFalse((self.data / vscode_font.RECORD).exists())

    def test_off_takes_only_its_line_and_never_a_font_changed_since(self):
        self.write('{\n    "x": true\n}\n')
        self.run_choice("on")
        self.write(self.settings.read_text().replace('"x": true', '"x": false'))
        self.run_choice("off")
        self.assertEqual(self.settings.read_text(), '{\n    "x": false\n}\n')
        self.run_choice("on")
        self.write(self.settings.read_text().replace("MesloLGS NF", "Consolas"))
        code, said = self.run_choice("off")
        self.assertEqual(code, 0)
        self.assertIn('"Consolas"', self.settings.read_text())
        self.assertIn("yours now", said)

    def test_keeps_a_font_of_your_own_and_unsafe_files(self):
        for text, code, said in (('{"%s": "Consolas"}' % KEY, 1, "your own choice"),
                                 ('{"%s": "Hack Nerd Font"}' % KEY, 0, "Nerd Font already"),
                                 ('{"%s": 1}' % KEY, 1, "cannot change it safely")):
            self.write(text)
            result = self.run_choice("on")
            self.assertEqual(result[0], code, text)
            self.assertIn(said, result[1])
            self.assertEqual(self.settings.read_text(), text)
            self.assertFalse((self.data / vscode_font.RECORD).exists())

    def test_leaves_a_linked_settings_file_alone(self):
        target = self.home / "dotfiles.json"
        target.write_text("{}")
        self.settings.parent.mkdir(parents=True)
        self.settings.symlink_to(target)
        self.assertEqual(self.run_choice("on")[0], 1)
        self.assertTrue(self.settings.is_symlink())
        self.assertEqual(target.read_text(), "{}")

    def test_creates_the_file_and_removes_it_again(self):
        self.settings.parent.mkdir(parents=True)
        self.run_choice("on")
        self.assertEqual(self.settings.read_text(), '{\n    "%s": "MesloLGS NF"\n}\n' % KEY)
        self.run_choice("off")
        self.assertFalse(self.settings.exists())

    def test_without_vs_code_without_the_font_and_in_wsl_nothing_changes(self):
        self.assertEqual(self.run_choice("show")[0], 0)
        self.assertEqual(self.run_choice("on")[0], 1)
        self.assertFalse(self.settings.parent.exists())
        self.write("{}")
        with patch.object(vscode_font, "font_installed", return_value=False):
            code, said = self.run_choice("on")
        self.assertEqual((code, self.settings.read_text()), (1, "{}"))
        self.assertIn("not installed", said)
        code, said = self.run_choice("on", {"WSL_DISTRO_NAME": "Ubuntu"})
        self.assertEqual(self.settings.read_text(), "{}")
        self.assertIn("on Windows", said)

    def test_macos_settings_folder(self):
        self.assertEqual(vscode_font.user_folder(Path("/Users/x"), {}, "darwin"),
                         Path("/Users/x/Library/Application Support/Code/User"))
        self.assertEqual(vscode_font.user_folder(Path("/home/x"), {}, "linux"), Path("/home/x/.config/Code/User"))

    def test_usage(self):
        with patch("builtins.print"):
            self.assertEqual(vscode_font.main(["maybe"], self.env), 2)
            self.assertEqual(vscode_font.main(["on", "x"], self.env), 2)


@unittest.skipUnless(shutil.which("zsh"), "needs zsh")
class ShellTests(unittest.TestCase):
    """Zsh's ssc vscode runs the installer copy's vscode_font.py; restore
    takes SSC's line out again."""

    def setUp(self):
        self.home = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.home)
        self.env = dict(os.environ, HOME=str(self.home), XDG_DATA_HOME=str(self.home / "data"),
                        XDG_CONFIG_HOME=str(self.home / "config"), ZDOTDIR=str(self.home), SSC_PAM_DIR="/nonexistent")
        for name in ("WSL_DISTRO_NAME", "WSL_INTEROP"):
            self.env.pop(name, None)
        for fonts in (self.home / ".local" / "share" / "fonts", self.home / "Library" / "Fonts"):
            fonts.mkdir(parents=True)
            (fonts / vscode_font.FONT_FILE).write_bytes(b"font")
        # Where VS Code keeps them on this platform (Library/Application Support on a Mac).
        self.settings = vscode_font.user_folder(self.home, self.env) / "settings.json"
        self.settings.parent.mkdir(parents=True)
        self.settings.write_text('{\n    "x": 1\n}\n')

    def run_installer(self, *args):
        return subprocess.run([sys.executable, ROOT / "install.py", *args], env=self.env, capture_output=True,
                              text=True, stdin=subprocess.DEVNULL, timeout=300)

    def test_ssc_vscode_and_restore(self):
        result = self.run_installer("install", "--skip-deps", "--yes")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        installer = self.home / "data" / "ssc" / "installer"
        installer.mkdir(parents=True, exist_ok=True)
        shutil.copy(ROOT / "vscode_font.py", installer / "vscode_font.py")
        result = subprocess.run(["zsh", "--no-globalrcs", "-ic", "ssc vscode on; ssc vscode"], env=self.env,
                                capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("set by SSC", result.stdout)
        self.assertIn("MesloLGS NF", self.settings.read_text())
        help_text = subprocess.run(["zsh", "--no-globalrcs", "-ic", "ssc help vscode"], env=self.env,
                                   capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60).stdout
        self.assertIn("Which font VS Code's integrated terminal uses.", help_text)
        result = self.run_installer("restore", "--yes")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(self.settings.read_text(), '{\n    "x": 1\n}\n')


if __name__ == "__main__":
    unittest.main()
