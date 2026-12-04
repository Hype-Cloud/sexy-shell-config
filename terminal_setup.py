"""Install bundled fonts, manage the Apple Terminal profile font and the iTerm2 profile."""
import json
import os
from pathlib import Path
import subprocess
import time

import cleanup
from install import HOMEBREW_MISSING, ROOT, digest, find_brew, snapshot, write

FONT_NAME = "MesloLGS-NF-Regular"
FONTS = tuple(f"MesloLGS NF {style}.ttf" for style in ("Regular", "Bold", "Italic", "Bold Italic"))


def install_iterm2(home, data=None):
    brew = find_brew()
    if not brew:
        raise ValueError(HOMEBREW_MISSING)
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
    try:
        subprocess.run([brew, *command], check=True)
    finally:
        if data and not managed and "iterm2" in subprocess.check_output([brew, "list", "--cask"], text=True).split():
            cleanup.record(data, "brew-cask", ["iterm2"])


def terminal_font(*args):
    # Pass the script as -e statements instead of a file path, so osascript
    # never opens a script file that could be quarantined.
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


def install_fonts(home, data=None):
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
        if data:
            # Each file only while it is still this file: see cleanup.Files.
            cleanup.record(data, "file", [path.name], path=str(path), sha256=digest(content))


def set_profile_font(profile, font, attempts=10, delay=1.0):
    # macOS registers a font installed a moment ago in the background. Until
    # then Terminal keeps the profile's previous font, so try again for a while.
    for attempt in range(attempts):
        if terminal_font("set", profile, font) == font:
            return
        if attempt + 1 < attempts:
            time.sleep(delay)
    raise ValueError(f"Terminal did not set the requested font in profile {profile!r}.")


# iTerm2 profile with MesloLGS NF. It is a Dynamic Profile: one JSON file that
# iTerm2 loads by itself and that never edits the user's existing profiles.
ITERM2_DOMAIN = "com.googlecode.iterm2"
ITERM2_PROFILE = "Sexy Shell Config"
ITERM2_GUID = "5EC5C0F1-55C0-4C0F-9A11-5E5C0F1C0F1E"
ITERM2_FONT = "MesloLGS-NF-Regular 13"


def iterm2_profile_path(home):
    return home / "Library/Application Support/iTerm2/DynamicProfiles/sexy-shell-config.json"


def iterm2_preferences():
    """The two iTerm2 settings SSC needs, read with macOS's plutil.

    Not with plistlib: on an older macOS update, Homebrew's Python cannot load
    its XML parser (seen on macOS 26.1), and SSC must still work there.
    """
    preferences = {}
    # A string: plutil's JSON output takes only a dictionary or an array.
    guid = subprocess.run(["/usr/bin/defaults", "read", ITERM2_DOMAIN, "Default Bookmark Guid"],
                          capture_output=True, text=True)
    if guid.returncode == 0 and guid.stdout.strip():
        preferences["Default Bookmark Guid"] = guid.stdout.strip()
    result = subprocess.run(["/usr/bin/defaults", "export", ITERM2_DOMAIN, "-"], capture_output=True)
    if result.returncode == 0:
        value = subprocess.run(["/usr/bin/plutil", "-extract", "New Bookmarks", "json", "-o", "-", "-"],
                               input=result.stdout, capture_output=True)
        if value.returncode == 0:
            try:
                preferences["New Bookmarks"] = json.loads(value.stdout)
            except ValueError:
                pass
    return preferences


def iterm2_running():
    return subprocess.run(["/usr/bin/pgrep", "-xq", "iTerm2"]).returncode == 0


def inside_iterm2():
    return os.environ.get("TERM_PROGRAM") == "iTerm.app" or os.environ.get("LC_TERMINAL") == "iTerm2"


def set_iterm2_default(guid):
    if guid is None:
        subprocess.run(["/usr/bin/defaults", "delete", ITERM2_DOMAIN, "Default Bookmark Guid"],
                       capture_output=True)
    else:
        subprocess.run(["/usr/bin/defaults", "write", ITERM2_DOMAIN, "Default Bookmark Guid",
                        "-string", guid], check=True)


def setup_iterm2_profile(home, record_path):
    """Add the profile and make it the default while iTerm2 is not running.

    Returns "default" when the profile is (now) the default for new windows,
    or "added" when iTerm2 is running and would overwrite the change on quit.
    """
    previous = snapshot(record_path)
    record = json.loads(previous[0]) if previous else {}
    preferences = iterm2_preferences()
    current = preferences.get("Default Bookmark Guid")
    if "previous_default" not in record:
        record["previous_default"] = current if current != ITERM2_GUID else None
        record["parent"] = next((profile.get("Name") for profile in preferences.get("New Bookmarks", [])
                                 if isinstance(profile, dict) and profile.get("Guid") == current), None)
    profile = {"Name": ITERM2_PROFILE, "Guid": ITERM2_GUID,
               "Normal Font": ITERM2_FONT, "Non Ascii Font": ITERM2_FONT}
    if record["parent"]:
        # Inherit colors and everything else from the profile the user had as default.
        profile["Dynamic Profile Parent Name"] = record["parent"]
    write(record_path, (json.dumps(record).encode(), 0o600))
    write(iterm2_profile_path(home), (json.dumps({"Profiles": [profile]}, indent=2).encode() + b"\n", 0o644))
    if current == ITERM2_GUID:
        return "default"
    if iterm2_running():
        return "added"
    set_iterm2_default(ITERM2_GUID)
    return "default"


def remove_iterm2_profile(home, record_path):
    """Undo setup_iterm2_profile. Returns None, "restored" or "manual"."""
    previous = snapshot(record_path)
    if previous is None:
        return None
    record = json.loads(previous[0])
    path = iterm2_profile_path(home)
    if path.is_file() and ITERM2_GUID in path.read_text(encoding="utf-8", errors="replace"):
        path.unlink()
    result = "restored"
    if iterm2_preferences().get("Default Bookmark Guid") == ITERM2_GUID:
        if iterm2_running():
            result = "manual"
        else:
            set_iterm2_default(record.get("previous_default"))
    write(record_path, None)
    return result
