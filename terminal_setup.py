"""Install bundled fonts and manage the Apple Terminal profile font."""
import json
from pathlib import Path
import subprocess

from install import ROOT, bootstrap_brew, find_brew, snapshot, write

FONT_NAME = "MesloLGS-NF-Regular"
FONTS = tuple(f"MesloLGS NF {style}.ttf" for style in ("Regular", "Bold", "Italic", "Bold Italic"))


def install_iterm2(home):
    brew = find_brew() or bootstrap_brew()
    casks = subprocess.check_output([brew, "list", "--cask"], text=True).splitlines()
    managed = "iterm2" in casks
    if not managed and any((apps / name).exists()
                           for apps in (Path("/Applications"), home / "Applications")
                           for name in ("iTerm.app", "iTerm2.app")):
        print("iTerm2 is already installed outside this Homebrew cask. "
              "Use iTerm2 → Check for Updates to update that copy.")
        return
    subprocess.run([brew, "update"], check=True)
    command = ["upgrade", "--cask", "--greedy", "iterm2"] if managed else ["install", "--cask", "iterm2"]
    subprocess.run([brew, *command], check=True)


def terminal_font(*args):
    # Pass the script as -e statements instead of a file path, so osascript
    # never opens a file from the (possibly quarantined) disk image itself.
    script = (ROOT / "macos" / "terminal-font.applescript").read_text(encoding="utf-8")
    statements = [part for line in script.splitlines() if line.strip() for part in ("-e", line)]
    return subprocess.check_output(["/usr/bin/osascript", *statements, *args], text=True).rstrip("\n")


def font_plan(record, restore):
    previous = snapshot(record)
    original = json.loads(previous[0]) if previous else {}
    changes = []
    if restore:
        for profile, font in original.items():
            if terminal_font("get", profile) == FONT_NAME:
                changes.append((profile, FONT_NAME, font))
        return changes, (record, previous, None)

    profiles = dict.fromkeys(terminal_font(kind) for kind in ("default", "startup"))
    for profile in profiles:
        font = terminal_font("get", profile)
        if font != FONT_NAME:
            changes.append((profile, font, FONT_NAME))
            original.setdefault(profile, font)
    after = (json.dumps(original).encode(), 0o600) if original else None
    return changes, (record, previous, after)


def install_fonts(home):
    fonts = home / "Library" / "Fonts"
    additions = []
    for filename in FONTS:
        content = (ROOT / "fonts" / "meslo" / filename).read_bytes()
        path = fonts / filename
        current = snapshot(path)
        if current is None:
            additions.append((path, content))
        elif current[0] != content:
            raise ValueError(f"An existing font has the same filename: {path}")
    for path, content in additions:
        write(path, (content, 0o644))


def set_profile_font(profile, font):
    if terminal_font("set", profile, font) != font:
        raise ValueError(f"Terminal did not set the requested font in profile {profile!r}.")
