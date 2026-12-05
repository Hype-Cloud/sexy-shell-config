"""Touch ID for sudo on macOS, opt-in (issue #34).

macOS (Sonoma and later) includes /etc/pam.d/sudo_local from /etc/pam.d/sudo
and keeps it across system updates; Apple ships sudo_local.template with the
Touch ID line commented out. SSC only ever adds that same line to sudo_local,
marked as its own, and only ever removes its own marked line. /etc/pam.d/sudo
itself, other PAM files and other lines are never changed. The line is
"sufficient": when Touch ID is unavailable (a closed lid, SSH, no enrolled
finger) or fails, sudo asks for the password as before.

    python3 touch_id.py status|on|off

Run as the user: writing /etc/pam.d needs sudo, which asks for the password.
"""
import argparse
import os
import platform
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
from datetime import datetime
from pathlib import Path

PAM = Path("/etc/pam.d")
MARK = "# Added by Sexy Shell Config: Touch ID for sudo (ssc touch-id off removes it)"
LINE = "auth       sufficient     pam_tid.so"
# Apple's own header, as in sudo_local.template, for a sudo_local SSC creates.
HEADER = "# sudo_local: local config file which survives system update and is included for sudo"
NEW_FILE = f"{HEADER}\n{MARK}\n{LINE}\n"
INCLUDE = re.compile(r"^\s*auth\s+include\s+sudo_local\s*(#.*)?$")
TID = re.compile(r"^\s*auth\s+\S+\s+(\S*/)?pam_tid\.so(\s|$)")


def active(lines):
    """The lines PAM reads: no comments, no blank lines."""
    return [line for line in lines if line.strip() and not line.lstrip().startswith("#")]


def ssc_block(lines):
    """Index of SSC's marker when SSC's line follows it, else None."""
    for i, line in enumerate(lines[:-1]):
        if line == MARK and lines[i + 1] == LINE:
            return i
    return None


def state(pam=PAM):
    """(state, explanation). States: unsupported, skip, on-system, on-ssc, off."""
    if platform.system() != "Darwin":
        return "unsupported", "Touch ID for sudo is a macOS feature."
    sudo = pam / "sudo"
    try:
        sudo_lines = sudo.read_text().splitlines()
    except OSError as error:
        return "skip", f"SSC could not read {sudo} ({error.strerror}), so it changes nothing."
    if any(TID.match(line) for line in active(sudo_lines)):
        return "on-system", f"Touch ID for sudo is already on in {sudo}. SSC leaves it as it is."
    if not any(INCLUDE.match(line) for line in active(sudo_lines)):
        return "unsupported", (f"{sudo} does not include sudo_local (macOS 14 Sonoma or later does), "
                               "so SSC changes nothing.")
    local = pam / "sudo_local"
    if not local.exists() and not local.is_symlink():
        return "off", "Touch ID for sudo is off."
    if local.is_symlink() or not local.is_file():
        return "skip", f"{local} is not a plain file, so SSC leaves it alone."
    try:
        lines = local.read_text().splitlines()
    except (OSError, UnicodeDecodeError) as error:
        return "skip", f"SSC could not read {local} ({error}), so it changes nothing."
    block = ssc_block(lines)
    if block is not None:
        return "on-ssc", "Touch ID for sudo is on (turned on by SSC)."
    if any(TID.match(line) for line in active(lines)):
        return "on-system", f"Touch ID for sudo is already on in {local}. SSC leaves it as it is."
    return "off", "Touch ID for sudo is off."


def enabled_content(pam=PAM):
    """sudo_local with SSC's line: a new file, or the current one with the line at the end."""
    local = pam / "sudo_local"
    if not local.exists():
        return NEW_FILE
    text = local.read_text()
    return text + ("" if not text or text.endswith("\n") else "\n") + f"{MARK}\n{LINE}\n"


def disabled_content(pam=PAM):
    """sudo_local without SSC's line, or None when only what SSC wrote is left."""
    lines = (pam / "sudo_local").read_text().splitlines()
    block = ssc_block(lines)
    if block is None:
        raise ValueError("SSC's line is not in sudo_local.")
    rest = lines[:block] + lines[block + 2:]
    if all(line in ("", HEADER) for line in rest):
        return None
    return "\n".join(rest) + "\n"


def sudo(argv):
    """Runs argv with sudo, which asks for the password itself when needed."""
    return subprocess.run(["sudo", *argv], check=False).returncode == 0


def write(pam, content, run=sudo):
    """Puts content into sudo_local as root, then reads it back to check it.

    Owner, group and mode stay those of the file it replaces (root, wheel and
    read-only, like Apple's PAM files, for a new one). install -S writes a
    temporary file and renames it, so sudo never sees a partly written file.
    """
    local = pam / "sudo_local"
    owner, group, mode = "root", "wheel", "444"
    if local.exists():
        info = local.stat()
        owner, group, mode = str(info.st_uid), str(info.st_gid), format(info.st_mode & 0o7777, "o")
    with tempfile.NamedTemporaryFile("w", prefix="ssc-sudo_local.", delete=False) as handle:
        handle.write(content)
        temporary = handle.name
    try:
        if not run(["install", "-S", "-o", owner, "-g", group, "-m", mode, temporary, str(local)]):
            return False
    finally:
        os.unlink(temporary)
    return local.read_text() == content


def backup(pam, backups):
    """Copies an existing sudo_local into SSC's backups. The path, or None."""
    local = pam / "sudo_local"
    if not local.exists():
        return None
    folder = backups / f"{datetime.now():%Y-%m-%d_%H-%M-%S}_touch-id"
    folder.mkdir(parents=True, exist_ok=True)
    target = folder / "sudo_local"
    shutil.copy2(local, target)
    return target


def turn_on(pam=PAM, backups=Path.home() / "SSC Backups", run=sudo):
    """Returns (ok, message)."""
    current, explanation = state(pam)
    if current != "off":
        return current in ("on-ssc", "on-system"), explanation
    saved = backup(pam, backups)
    print("Touch ID for sudo changes a system setting for every account on this Mac:")
    print(f"SSC adds Apple's Touch ID line to {pam / 'sudo_local'}. Your password keeps working.")
    if not write(pam, enabled_content(pam), run):
        return False, f"SSC could not turn on Touch ID for sudo. {pam / 'sudo_local'} is as it was."
    note = f" The previous sudo_local is saved in {saved}." if saved else ""
    return True, ("Touch ID for sudo is on. New sudo commands ask for your fingerprint; "
                  "over SSH, with the lid closed or in tmux, sudo asks for your password." + note)


def turn_off(pam=PAM, run=sudo):
    """Removes only SSC's line. Returns (ok, message)."""
    current, explanation = state(pam)
    if current != "on-ssc":
        if current == "on-system":
            return True, explanation.replace("SSC leaves it as it is.", "SSC did not turn it on, so it leaves it on.")
        return current == "off", explanation
    local = pam / "sudo_local"
    content = disabled_content(pam)
    if content is None:
        ok = run(["rm", "-f", "--", str(local)]) and not local.exists()
    else:
        ok = write(pam, content, run)
    if not ok:
        return False, f"SSC could not turn off Touch ID for sudo. {local} is as it was."
    return True, "Touch ID for sudo is off. sudo asks for your password again."


def restore_note(data, home):
    """What restore says while SSC's Touch ID line is on: it stays, and how to remove it."""
    script = data / "installer" / "touch_id.py"
    shown = ("~/" + shlex.quote(str(script.relative_to(home))) if script.is_relative_to(home)
             else shlex.quote(str(script)))
    return ("Touch ID for sudo, which SSC turned on, stays on. To turn it off:\n"
            f"  python3 {shown} off")


def main(argv=None):
    parser = argparse.ArgumentParser(prog="ssc touch-id", description="Touch ID for sudo on macOS.")
    parser.add_argument("action", nargs="?", default="status", choices=("status", "on", "off"))
    args = parser.parse_args(argv)
    if args.action == "status":
        current, message = state()
        print(message)
        return 0 if current in ("on-ssc", "on-system", "off") else 1
    ok, message = (turn_on if args.action == "on" else turn_off)()
    print(message, file=sys.stdout if ok else sys.stderr)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
