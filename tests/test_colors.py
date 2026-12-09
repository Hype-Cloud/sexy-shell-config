"""SSC's semantic colors (docs/COLORS.md, #109): code uses only the colors the
table lists for its platform, so the roles cannot drift apart. The prompt,
the banner's gradient and other programs' output are the documented
exceptions."""
import re
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parent.parent
TABLE = ROOT / "docs" / "COLORS.md"
# First-party files whose messages are colored with ANSI codes.
ANSI_FILES = ("get.sh", "install.py", "config/tips.zsh", "config/powershell/profile.ps1",
              "config/zshrc", "config/extras.zsh", "install.sh", "cleanup.py", "dependencies.py",
              "terminal_setup.py", "powershell_setup.py", "wsl/first-run.sh", "touch_id.sh")
CONSOLE_COLORS = ("Black", "DarkBlue", "DarkGreen", "DarkCyan", "DarkRed", "DarkMagenta", "DarkYellow",
                  "Gray", "DarkGray", "Blue", "Green", "Cyan", "Red", "Magenta", "Yellow", "White")
# An SGR color: 256-color foreground or background (optionally bold), or a basic one.
# The documented exceptions inside those files (docs/COLORS.md, Exceptions).
EXCEPTIONS = {"config/powershell/profile.ps1": {"90"}}  # PSReadLine's inline prediction
SGR = re.compile(r"(?<![0-9;])((?:1;)?(?:38|48);5;[0-9]+|(?:1;)?(?:3|4|9|10)[0-7])(?=m|'|\"|$)")


def roles():
    """The table's rows: {role: (ansi, windows)}."""
    rows = {}
    for line in TABLE.read_text().splitlines():
        cells = [cell.strip() for cell in line.strip().strip("|").split("|")]
        if len(cells) != 5 or cells[0] in ("Role", "---"):
            continue
        rows[cells[0]] = tuple(cell.strip("`") for cell in cells[2:4])
    return rows


def without_banner(text):
    """get.sh without its banner function, the documented gradient exception."""
    start = text.index("\nbanner() {")
    end = text.index("\n}\n", start)
    return text[:start] + text[end:]


class SemanticColorTests(unittest.TestCase):
    def test_the_table_has_every_role(self):
        self.assertEqual(set(roles()), {"title", "tip", "group", "step", "command", "name", "secondary",
                                        "success", "warning", "error", "plain"})

    def test_ansi_colors_are_semantic_roles(self):
        allowed = {ansi for ansi, _ in roles().values() if ansi not in ("-", "terminal default")}
        for name in ANSI_FILES:
            path = ROOT / name
            if not path.exists():
                continue
            text = path.read_text(encoding="utf-8")
            if name == "get.sh":
                text = without_banner(text)
            with self.subTest(file=name):
                used = set(SGR.findall(text)) - EXCEPTIONS.get(name, set())
                self.assertLessEqual(used, allowed, f"{name} uses colors outside docs/COLORS.md")

    def test_the_windows_installer_uses_only_its_role_colors(self):
        allowed = {windows for _, windows in roles().values() if windows not in ("-", "default")}
        text = (ROOT / "get.ps1").read_text(encoding="ascii")
        names = "|".join(CONSOLE_COLORS)
        used = set(re.findall(rf"(?:^|\s)Say\b[^\n]*?\s({names})\s*(?=[)}};]|$)", text, re.M))
        used |= set(re.findall(rf"-ForegroundColor\s+({names})\b", text))
        used |= set(re.findall(rf"'({names})'", text))
        self.assertTrue(used, "no colors found: the pattern no longer matches get.ps1")
        self.assertLessEqual(used, allowed)

    def test_errors_say_error_in_words_too(self):
        # A color never carries the meaning alone: every red message starts with Error.
        text = (ROOT / "get.ps1").read_text(encoding="ascii")
        for line in text.splitlines():
            match = re.search(r"\bSay ([\"'])(.*?)\1 Red\s*(?:\}|$)", line)
            if match:
                with self.subTest(line=line.strip()[:80]):
                    self.assertTrue(match.group(2).startswith("Error"), line.strip())
        styled = re.findall(r'"\$\{S_RED\}([^"$]*)', (ROOT / "get.sh").read_text())
        for message in styled:
            self.assertTrue(message.startswith("Error"), message)

    def test_banner_exception_is_still_where_the_table_says(self):
        text = (ROOT / "get.sh").read_text(encoding="utf-8")
        banner = text[text.index("\nbanner() {"):]
        self.assertIn("colors=(197 198 199 200 201 165 171 135 99 63 27 26)", banner)


if __name__ == "__main__":
    unittest.main()


class CleanupSectionColors(unittest.TestCase):
    """The restore's "Installed by SSC" section in the roles (#109)."""

    def test_commands_and_explanations_get_their_roles_only_on_a_terminal(self):
        sys.path.insert(0, str(ROOT))
        import install
        lines = ["Still on this computer:", "  APT: eza, fzf", "",
                 "Your restored shell does not need these removed. To remove them anyway, run what you want of:",
                 "  sudo apt-get remove eza fzf",
                 "These remove only the listed items, not your own files.", "",
                 "Left out of these commands: zsh (your login shell)."]
        self.assertEqual(install.style_cleanup(lines, False), lines)
        styled = install.style_cleanup(lines, True)
        self.assertEqual(styled[1], "  APT: eza, fzf")
        self.assertEqual(styled[4], "  \033[1;38;5;30msudo apt-get remove eza fzf\033[0m")
        self.assertEqual(styled[5], "\033[38;5;243mThese remove only the listed items, not your own files.\033[0m")
        self.assertEqual(styled[7], "\033[38;5;243mLeft out of these commands: zsh (your login shell).\033[0m")
