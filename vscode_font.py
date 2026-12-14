"""VS Code's integrated terminal font (#109), on request only: ssc vscode.

SSC's prompt needs a Nerd Font in VS Code's terminal too. On `ssc vscode on`
SSC adds "terminal.integrated.fontFamily": "MesloLGS NF" to VS Code's user
settings.json, but only where that key is missing: a font of your own stays,
a Nerd Font you use already is fine as it is. The file may have comments and
trailing commas, so it is scanned, not rewritten: only that one line is added
or, on `ssc vscode off` and on restore, removed again while it still has the
value SSC wrote. Nothing runs at shell startup, nothing is asked during
installation, and VS Code itself is never started or installed.

The same rules hold in get.ps1 (-VsCode) for VS Code on Windows. In WSL the
terminal is drawn by VS Code on Windows, so SSC changes nothing there.
"""

import hashlib
import json
import os
import re
import sys
import tempfile
from pathlib import Path

RECORD = "vscode-font.json"
KEY = "terminal.integrated.fontFamily"
FONT = "MesloLGS NF"
VALUE = json.dumps(FONT)
FONT_FILE = "MesloLGS NF Regular.ttf"
USAGE = "Usage: ssc vscode [show|on|off]"


def user_folder(home, environ, platform=sys.platform):
    """VS Code's User settings folder for this account (stable VS Code)."""
    if platform == "darwin":
        return home / "Library" / "Application Support" / "Code" / "User"
    config = environ.get("XDG_CONFIG_HOME") or str(home / ".config")
    return Path(config) / "Code" / "User"


def in_wsl(environ):
    return bool(environ.get("WSL_DISTRO_NAME") or environ.get("WSL_INTEROP"))


def font_installed(home, platform=sys.platform):
    """Whether MesloLGS NF is installed where this computer's apps find it."""
    if platform == "darwin":
        folders = [home / "Library" / "Fonts", Path("/Library/Fonts")]
        return any((folder / FONT_FILE).is_file() for folder in folders)
    folders = [home / ".local" / "share" / "fonts", home / ".fonts", Path("/usr/local/share/fonts"),
               Path("/usr/share/fonts")]
    for folder in folders:
        try:
            if folder.is_dir() and next(folder.rglob(FONT_FILE), None):
                return True
        except OSError:
            continue
    return False


class Ambiguous(ValueError):
    """settings.json is not one SSC can change safely: it then changes nothing."""


def _skip(text, i):
    """Index of the next character that is not white space or a comment."""
    n = len(text)
    while i < n:
        if text[i] in " \t\r\n﻿":
            i += 1
        elif text.startswith("//", i):
            end = text.find("\n", i)
            i = n if end < 0 else end
        elif text.startswith("/*", i):
            end = text.find("*/", i + 2)
            if end < 0:
                raise Ambiguous("a comment is not closed")
            i = end + 2
        else:
            return i
    return i


def _string(text, i):
    """End index (after the closing quote) of the string at i."""
    n = len(text)
    i += 1
    while i < n and text[i] != '"':
        if text[i] == "\\":
            i += 1
        elif text[i] == "\n":
            raise Ambiguous("a string is not closed")
        i += 1
    if i >= n:
        raise Ambiguous("a string is not closed")
    return i + 1


def _value(text, i):
    """End index of the value at i: a string, an object or array, or a literal."""
    n = len(text)
    if text[i] == '"':
        return _string(text, i)
    if text[i] in "{[":
        depth = 0
        while i < n:
            i = _skip(text, i)
            if i >= n:
                break
            c = text[i]
            if c == '"':
                i = _string(text, i)
                continue
            if c in "{[":
                depth += 1
            elif c in "}]":
                depth -= 1
                if depth == 0:
                    return i + 1
            i += 1
        raise Ambiguous("an object or array is not closed")
    start = i
    while i < n and text[i] not in ",}] \t\r\n/":
        i += 1
    if i == start:
        raise Ambiguous(f"unexpected {text[i]!r}")
    return i


def scan(text):
    """The top-level object of a JSONC text: (open, close, members), each
    member (key, key start, value start, value end). Raises Ambiguous."""
    i = _skip(text, 0)
    if i >= len(text) or text[i] != "{":
        raise Ambiguous("it is not one JSON object")
    opening = i
    members = []
    i = _skip(text, i + 1)
    while True:
        if i >= len(text):
            raise Ambiguous("the object is not closed")
        if text[i] == "}":
            break
        if text[i] != '"':
            raise Ambiguous(f"unexpected {text[i]!r}")
        key_end = _string(text, i)
        key = json.loads(text[i:key_end])
        colon = _skip(text, key_end)
        if colon >= len(text) or text[colon] != ":":
            raise Ambiguous("a key has no value")
        start = _skip(text, colon + 1)
        if start >= len(text):
            raise Ambiguous("a key has no value")
        end = _value(text, start)
        members.append((key, i, start, end))
        i = _skip(text, end)
        if i < len(text) and text[i] == ",":
            i = _skip(text, i + 1)
        elif i < len(text) and text[i] != "}":
            raise Ambiguous(f"unexpected {text[i]!r}")
    if _skip(text, i + 1) != len(text):
        raise Ambiguous("there is more after the object")
    return opening, i, members


def current(text):
    """(members, raw value) of KEY: raw is None when the key is missing.
    Raises Ambiguous when it is there more than once or not a string."""
    _, _, members = scan(text)
    found = [m for m in members if m[0] == KEY]
    if len(found) > 1:
        raise Ambiguous(f"{KEY} is there more than once")
    if not found:
        return members, None
    raw = text[found[0][2]:found[0][3]]
    if not raw.startswith('"'):
        raise Ambiguous(f"{KEY} is not a text value")
    return members, raw


def compatible(raw):
    """Whether a fontFamily value already has a Nerd Font SSC's prompt can use."""
    try:
        value = json.loads(raw)
    except ValueError:
        return False
    for family in value.split(","):
        name = family.strip().strip("'\"").lower()
        if name == FONT.lower() or "nerd font" in name or re.search(r"(^| )nf[mp]?$", name):
            return True
    return False


def add(text):
    """TEXT with KEY added as the object's first member, in the file's own
    line endings and indentation."""
    opening, _, members = scan(text)
    newline = "\r\n" if "\r\n" in text else "\n"
    indent = "    "
    if members:
        line_start = text.rfind("\n", 0, members[0][1]) + 1
        spaces = text[line_start:members[0][1]]
        if line_start > opening and spaces.strip() == "" and spaces:
            indent = spaces
    line = f'{indent}"{KEY}": {VALUE}'
    if members:
        return text[:opening + 1] + newline + line + "," + text[opening + 1:]
    closing = text.find("}", opening)
    return text[:opening + 1] + newline + line + newline + text[closing:]


def remove(text):
    """TEXT without KEY (its member, its comma, and its line when that is
    left empty)."""
    _, _, members = scan(text)
    index = next(n for n, m in enumerate(members) if m[0] == KEY)
    _, start, _, end = members[index]
    after = _skip(text, end)
    if after < len(text) and text[after] == ",":
        end = after + 1
    elif index:
        before = members[index - 1][3]
        comma = _skip(text, before)
        if comma < start and text[comma] == ",":
            start = comma
    line_start = text.rfind("\n", 0, start) + 1
    line_end = text.find("\n", end)
    line_end = len(text) if line_end < 0 else line_end + 1
    if text[line_start:start].strip() == "" and text[end:line_end].strip() == "":
        return text[:line_start] + text[line_end:]
    return text[:start] + text[end:]


def _read(path):
    data = path.read_bytes()
    bom = data.startswith(b"\xef\xbb\xbf")
    return data[3:].decode("utf-8") if bom else data.decode("utf-8"), bom


def _write(path, text, bom, expected):
    """Writes TEXT in one step, only while the file still has EXPECTED bytes
    (None: still missing)."""
    _write_bytes(path, (b"\xef\xbb\xbf" if bom else b"") + text.encode("utf-8"), expected)


def _write_bytes(path, content, expected):
    now = path.read_bytes() if path.exists() else None
    if now != expected:
        raise ValueError(f"{path} changed while SSC was changing it; nothing was written")
    mode = path.stat().st_mode & 0o777 if path.exists() else 0o644
    handle, temporary = tempfile.mkstemp(dir=path.parent, prefix=".ssc-settings-")
    try:
        with os.fdopen(handle, "wb") as file:
            file.write(content)
        os.chmod(temporary, mode)
        os.replace(temporary, path)
    except BaseException:
        Path(temporary).unlink(missing_ok=True)
        raise


def manual():
    return f'In VS Code: Settings, search "terminal font family", and enter {FONT}.'


def show(home, data, environ, platform=sys.platform):
    if in_wsl(environ):
        print("VS Code draws its terminal on Windows, also for WSL: run ssc vscode in PowerShell on Windows. "
              "SSC changes nothing here.")
        return 0
    folder = user_folder(home, environ, platform)
    if not folder.is_dir():
        print("VS Code has no settings for this account (not installed, or never started). Nothing to do.")
        return 0
    path = folder / "settings.json"
    try:
        _, raw = current(_read(path)[0]) if path.exists() else (None, None)
    except (Ambiguous, UnicodeDecodeError) as error:
        print(f"SSC cannot read VS Code's settings.json safely ({error}). {manual()}")
        return 1
    ours = _record(data)
    if raw is None:
        print(f"VS Code's terminal uses its default font, without SSC's prompt icons. To use {FONT}: ssc vscode on")
    elif ours and raw == ours.get("value") and ours.get("settings") == str(path):
        print(f"VS Code's terminal uses {FONT}, set by SSC. To remove it: ssc vscode off")
    elif compatible(raw):
        print(f"VS Code's terminal uses a Nerd Font already ({json.loads(raw)}). Nothing to do.")
    else:
        print(f"VS Code's terminal uses {json.loads(raw)}, your own choice, so SSC leaves it. "
              f"For SSC's prompt icons: {manual()}")
    return 0


def _record(data):
    try:
        return json.loads((data / RECORD).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None


def turn_on(home, data, environ, platform=sys.platform):
    if in_wsl(environ):
        return show(home, data, environ, platform)
    folder = user_folder(home, environ, platform)
    if not folder.is_dir():
        print("VS Code has no settings for this account (not installed, or never started). Nothing was changed.")
        return 1
    path = folder / "settings.json"
    if path.is_symlink():
        # Writing would replace the link (to a dotfiles folder, say) with a file.
        print(f"VS Code's settings.json is a symbolic link, so SSC does not change it. {manual()}")
        return 1
    exists = path.exists()
    try:
        text, bom = _read(path) if exists else ("{\n}\n", False)
        _, raw = current(text)
    except (Ambiguous, UnicodeDecodeError) as error:
        print(f"SSC did not change VS Code's settings.json: it cannot change it safely ({error}). {manual()}")
        return 1
    if raw is not None:
        if compatible(raw):
            print(f"VS Code's terminal uses a Nerd Font already ({json.loads(raw)}). Nothing was changed.")
            return 0
        print(f"VS Code's terminal uses {json.loads(raw)}, your own choice, so SSC leaves it. {manual()}")
        return 1
    if not font_installed(home, platform):
        print(f"{FONT} is not installed on this computer, so SSC does not set it in VS Code. "
              "Install the fonts in fonts/meslo of SSC's installer copy first, then run ssc vscode on again.")
        return 1
    expected = path.read_bytes() if exists else None
    data.mkdir(parents=True, exist_ok=True)
    if exists:
        (data / "vscode-settings.before.json").write_bytes(expected)
    # Recorded first, so restore finds it even after an interruption.
    after = add(text)
    written = (b"\xef\xbb\xbf" if bom else b"") + after.encode("utf-8")
    # after: the file as SSC leaves it; while it is still that, off puts back
    # the exact bytes from before (or removes the file SSC created).
    record = {"settings": str(path), "value": VALUE, "created": not exists,
              "after": hashlib.sha256(written).hexdigest()}
    (data / RECORD).write_text(json.dumps(record) + "\n", encoding="utf-8")
    try:
        _write(path, after, bom, expected)
    except (OSError, ValueError) as error:
        (data / RECORD).unlink(missing_ok=True)
        print(f"SSC could not change VS Code's settings.json ({error}). Nothing was changed.")
        return 1
    print(f"VS Code's terminal now uses {FONT}: open a new terminal there. ssc vscode off removes it.")
    return 0


def turn_off(home, data, environ, platform=sys.platform, quiet_if_none=False):
    """Removes SSC's line while it is what SSC wrote; also run by restore."""
    record = _record(data)
    if not record:
        if not quiet_if_none:
            if in_wsl(environ):
                return show(home, data, environ, platform)
            print("SSC has not changed VS Code's settings. Nothing to do.")
        return 0
    path = Path(record.get("settings", ""))
    done = True
    try:
        if path.is_file():
            text, bom = _read(path)
            _, raw = current(text)
            now = path.read_bytes()
            before = data / "vscode-settings.before.json"
            if hashlib.sha256(now).hexdigest() == record.get("after") and (record.get("created") or before.is_file()):
                # Unchanged since SSC wrote it: exactly as it was before.
                if record.get("created"):
                    path.unlink()
                else:
                    _write_bytes(path, before.read_bytes(), now)
                print(f"Removed {FONT} from VS Code's terminal settings.")
            elif raw == record.get("value"):
                _write(path, remove(text), bom, now)
                print(f"Removed {FONT} from VS Code's terminal settings.")
            elif raw is not None:
                print("VS Code's terminal font was changed after SSC set it, so it is yours now and stays.")
    except (Ambiguous, UnicodeDecodeError) as error:
        print(f"SSC left VS Code's settings.json as it is: it cannot change it safely ({error}). "
              f"Remove {KEY} there by hand if you do not want it.")
    except (OSError, ValueError) as error:
        print(f"SSC could not change VS Code's settings.json ({error}). Try again with ssc vscode off.")
        done = False
    if done:
        (data / RECORD).unlink(missing_ok=True)
        (data / "vscode-settings.before.json").unlink(missing_ok=True)
    return 0 if done else 1


def main(argv, environ=os.environ):
    home = Path(environ.get("HOME", "~")).expanduser()
    data = Path(environ.get("XDG_DATA_HOME") or home / ".local" / "share") / "ssc"
    choice = argv[0] if argv else "show"
    if len(argv) > 1 or choice not in ("show", "on", "off"):
        print(USAGE, file=sys.stderr)
        return 2
    if choice == "on":
        return turn_on(home, data, environ)
    if choice == "off":
        return turn_off(home, data, environ)
    return show(home, data, environ)


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
