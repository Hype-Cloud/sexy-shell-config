"""Install bundled fonts and manage the Apple Terminal profile font."""
import argparse
import json
import os
from pathlib import Path
import subprocess

from install import ROOT, lock, snapshot, write

FONT_NAME = "MesloLGS-NF-Regular"
FONTS = tuple(f"MesloLGS NF {style}.ttf" for style in ("Regular", "Bold", "Italic", "Bold Italic"))


def terminal_font(*args):
    return subprocess.check_output(
        ["/usr/bin/osascript", ROOT / "macos" / "terminal-font.applescript", *args],
        text=True,
    ).rstrip("\n")


def setup(home, restore=False):
    data = Path(os.environ.get("XDG_DATA_HOME") or home / ".local/share") / "hype-dotfiles"
    if not data.is_absolute():
        raise ValueError("XDG_DATA_HOME must be an absolute path.")
    with lock(data, False):
        record = data / "terminal-fonts.json"
        previous = snapshot(record)
        original = json.loads(previous[0]) if previous else {}
        if restore:
            for profile, font in list(original.items()):
                if terminal_font("get", profile) == FONT_NAME:
                    if terminal_font("set", profile, font) != font:
                        raise ValueError(f"Terminal did not restore the font in profile {profile!r}.")
                del original[profile]
                write(record, (json.dumps(original).encode(), 0o600) if original else None)
            return

        profiles = dict.fromkeys(terminal_font(kind) for kind in ("default", "startup"))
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

        for profile in profiles:
            font = terminal_font("get", profile)
            if font == FONT_NAME:
                continue
            if profile not in original:
                original[profile] = font
                write(record, (json.dumps(original).encode(), 0o600))
            if terminal_font("set", profile, FONT_NAME) != FONT_NAME:
                raise ValueError(f"Terminal did not select MesloLGS NF in profile {profile!r}.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("install", "restore"))
    args = parser.parse_args()
    try:
        setup(Path.home(), restore=args.action == "restore")
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Terminal font setup: {error}\n")
