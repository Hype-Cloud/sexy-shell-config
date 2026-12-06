"""SSC for PowerShell 7 on macOS and Linux (issue #38), for install.py.

What SSC manages for PowerShell 7, as part of install.py's transaction
(backup, journal and recovery):

- its profile and prompt theme, copied from config/powershell to
  $data/powershell (profile.local.ps1 there is yours and never touched);
- a marked block in PowerShell 7's own profile ($PROFILE.CurrentUserAllHosts)
  that loads SSC's profile while it is there;
- the record powershell.json: on or off, and the profile path and whether
  SSC created that file.

pwsh itself adds the block with get.ps1's own functions
(powershell_block.ps1), so that every system places it alike. Removing it
needs no parser and happens here, so that restore works without pwsh.
"""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

RECORD = "powershell.json"
FOLDER = "powershell"
FILES = ("profile.ps1", "ssc.omp.json")
START = "# >>> Sexy Shell Config >>>"
END = "# <<< Sexy Shell Config <<<"
# ASCII, with no user-specific path: SSC's folder as its profile finds it.
BLOCK = (
    START,
    "# Added by SSC (ssc-restore removes it). Your settings after this block win.",
    "$SscProfile = Join-Path $(if ($env:XDG_DATA_HOME) { $env:XDG_DATA_HOME } else { Join-Path $HOME '.local/share' }) "
    "'ssc/powershell/profile.ps1'",
    "if (Test-Path -LiteralPath $SscProfile) { . $SscProfile }",
    END,
)
BOMS = ((b"\xef\xbb\xbf", "utf-8"), (b"\xff\xfe", "utf-16-le"), (b"\xfe\xff", "utf-16-be"))


def find_pwsh():
    """PowerShell 7 of this system: pwsh on PATH, never Windows' pwsh.exe
    through WSL (get.ps1 sets that one up)."""
    found = shutil.which("pwsh")
    if not found:
        return None
    real = os.path.realpath(found)
    if real.startswith("/mnt/") or real.lower().endswith(".exe"):
        return None
    return found


def profile_path(home):
    """$PROFILE.CurrentUserAllHosts of pwsh on macOS and Linux."""
    config = os.environ.get("XDG_CONFIG_HOME")
    return (Path(config) if config else home / ".config") / "powershell" / "profile.ps1"


def read_record(data):
    try:
        record = json.loads((data / RECORD).read_bytes())
    except FileNotFoundError:
        return None
    except ValueError:
        raise ValueError(f"{data / RECORD} is not valid JSON. Move it away and run the installer again.")
    files = record.get("files", {}) if isinstance(record, dict) else None
    if (not isinstance(record, dict) or type(record.get("enabled")) is not bool or not isinstance(files, dict)
            or not all(isinstance(value, str) for value in files.values())):
        raise ValueError(f"{data / RECORD} does not match this installer. Move it away and run the installer again.")
    return record


def allowed_paths(home, data):
    """Every path a recovery journal may name for PowerShell."""
    paths = {data / RECORD, profile_path(home)}
    paths.update(data / FOLDER / name for name in FILES)
    try:
        record = read_record(data)
    except ValueError:
        record = None
    for key in ("profile", "previous"):
        if record and isinstance(record.get(key), str):
            paths.add(Path(record[key]))
    return paths


def decode(content):
    """Text, byte order mark and codec of a profile, as get.ps1 reads it:
    without a BOM it is UTF-8, and text that does not decode is refused."""
    for bom, codec in BOMS:
        if content.startswith(bom):
            break
    else:
        bom, codec = b"", "utf-8"
    try:
        return content[len(bom):].decode(codec), bom, codec
    except UnicodeDecodeError:
        raise ValueError("it is not UTF-8 or UTF-16 text") from None


def without_block(content):
    """The profile without SSC's block (through its line break), and whether
    only blank space is left; None if the block is not there. Only the block
    exactly as SSC wrote it is taken out: one with lines changed inside is
    refused. Mirrors Remove-SscProfileBlock in get.ps1."""
    text, bom, codec = decode(content)
    start = text.find(START)
    if start < 0:
        return None
    end = text.find(END, start)
    if end < 0:
        raise ValueError("SSC's block has no end line")
    end += len(END)
    if text[start:end].replace("\r\n", "\n").split("\n") != list(BLOCK):
        raise ValueError("SSC's block was changed after SSC added it")
    if text.startswith("\r\n", end):
        end += 2
    elif text.startswith("\n", end):
        end += 1
    text = text[:start] + text[end:]
    return bom + text.encode(codec), not text.strip()


def has_link(path, home):
    """Whether the path or a folder on the way to it from home is a link."""
    return any(part.is_symlink() for part in (path, *path.parents) if part == home or home in part.parents)


def add_lines_note(profile):
    return ("To load SSC in PowerShell 7, add these lines at the top of " + str(profile) + " yourself:\n  "
            + "\n  ".join(BLOCK))


def run_block_helper(pwsh, root, before):
    """The profile with SSC's block, from pwsh and get.ps1's functions:
    (path pwsh reports, new bytes or None if unchanged, error or None)."""
    env = dict(os.environ, SSC_PROFILE_BLOCK="\n".join(BLOCK),
               POWERSHELL_TELEMETRY_OPTOUT="1", POWERSHELL_UPDATECHECK="Off")
    with tempfile.TemporaryDirectory() as temp:
        copy = Path(temp) / "profile.ps1"
        if before is not None:
            copy.write_bytes(before[0])
        try:
            result = subprocess.run(
                [pwsh, "-NoLogo", "-NoProfile", "-NonInteractive", "-File", str(root / "powershell_block.ps1"), str(copy)],
                stdin=subprocess.DEVNULL, capture_output=True, text=True, env=env, timeout=120, check=False)
        except (OSError, subprocess.TimeoutExpired) as error:
            return None, None, f"pwsh did not run ({error})"
        lines = [line.strip() for line in result.stdout.splitlines() if line.strip()]
        if result.returncode or len(lines) < 2:
            detail = (result.stderr.strip().splitlines() or ["no output"])[-1]
            return None, None, f"pwsh ended with exit code {result.returncode} ({detail})"
        reported, status = lines[-2], lines[-1]
        if status.startswith("error"):
            return reported, None, status.partition("\t")[2].replace(str(copy), "the profile")
        if status == "unchanged":
            return reported, None, None
        return reported, copy.read_bytes(), None


def take_out_block(result, home, target, created, snapshot):
    """Adds the change that takes SSC's block out of target (and the file,
    if SSC created it and nothing else is left). False, with a note, when
    the block is there but SSC may not take it out."""
    again = f"(the lines from {START} to {END}), or move your own lines out of it and run this again."
    if not target.is_relative_to(home) or has_link(target, home):
        # SSC never writes there; only a block that is there needs a note.
        try:
            present = target.is_file() and without_block(target.read_bytes()) is not None
        except (OSError, ValueError):
            present = True
        if present:
            result.notes.append(f"{target} is outside your home folder or a link, so SSC did not change it. "
                                f"Remove SSC's block from it yourself {again}")
        return not present
    if not target.is_file():
        return True
    before = snapshot(target)
    try:
        removed = without_block(before[0])
    except ValueError as error:
        result.notes.append(f"SSC left its block in {target}: {error}. Remove it yourself {again}")
        return False
    if removed is not None:
        content, blank = removed
        result.changes.append((target, before, None if blank and created else (content, before[1])))
    return True


class Plan:
    def __init__(self):
        self.changes = []  # (path, before, after), as in install.py
        self.originals = {}  # home-relative name -> snapshot, for the backup
        self.notes = []
        self.enabled = False
        self.leftover = False  # Something of SSC's could not be taken out: the record keeps it.
        self.loads = False  # The profile pwsh reads has SSC's block (now, or already).


def digest(content):
    return hashlib.sha256(content).hexdigest()


def plan(home, data, root, previous, enabled, snapshot):
    """Changes for PowerShell 7: set up (enabled True), take out (False), or
    nothing for None (no choice made and none recorded). snapshot is
    install.py's, which refuses links and other non-regular files.

    SSC's two files are SSC's only while the record has their SHA-256 and
    they still match it; a file changed since, or one there before SSC, is
    left. The block is taken out only as SSC wrote it, also from a profile
    pwsh no longer reads. What cannot be taken out stays in the record
    (leftover, or the old profile), so a later run tries again."""
    result = Plan()
    result.enabled = bool(enabled)
    folder = data / FOLDER
    record_path = data / RECORD
    profile = profile_path(home)
    recorded_profile = Path(previous["profile"]) if previous and isinstance(previous.get("profile"), str) else None
    owned = dict(previous.get("files") or {}) if previous else {}
    if enabled is None:
        return result
    # Both, when pwsh reads another profile than the recorded one: SSC may change each.
    for path in {profile, recorded_profile} - {None}:
        if path.is_relative_to(home) and not has_link(path, home) and path.is_file():
            result.originals[str(path.relative_to(home))] = snapshot(path)
    if enabled:
        files = {}
        for name in FILES:
            path = folder / name
            before = snapshot(path)
            content = (root / "config" / "powershell" / name).read_bytes()
            new = digest(content)
            current = digest(before[0]) if before else None
            if current and current != new and current != owned.get(name):
                result.notes.append(f"{path} is not what SSC wrote, so SSC left it. Your own settings go in "
                                    f"profile.local.ps1 next to it; for SSC's version, delete {path} and type: "
                                    "ssc update --powershell")
                continue
            if current == new and not owned.get(name):
                continue  # There before SSC: it stays yours.
            files[name] = new
            if current != new:
                result.changes.append((path, before, (content, 0o644)))
        created = bool(previous and previous.get("created") and recorded_profile == profile)
        pwsh = find_pwsh()
        moved = recorded_profile is not None and recorded_profile != profile
        # pwsh reads another profile now (XDG_CONFIG_HOME changed, say): SSC's
        # block leaves the old one first, so the record never loses a block.
        changes = len(result.changes)
        if moved and not take_out_block(result, home, recorded_profile, bool(previous.get("created")), snapshot):
            result.notes.append(f"PowerShell 7 now reads {profile}, so SSC did not set it up there yet.")
            profile, created = recorded_profile, bool(previous.get("created"))
        elif not profile.is_relative_to(home) or has_link(profile, home) or (profile.exists() and not profile.is_file()):
            result.notes.append(f"{profile} is outside your home folder, a link or not a file, so SSC did not "
                                "change it. " + add_lines_note(profile))
        elif pwsh is None:
            result.notes.append("PowerShell 7 (pwsh) was not found, so SSC did not add its block to "
                                f"{profile}. Once pwsh is installed, type: ssc update --powershell")
        else:
            before = snapshot(profile)
            reported, content, error = run_block_helper(pwsh, root, before)
            if error:
                result.notes.append(f"SSC could not add its block to {profile}: {error} " + add_lines_note(profile))
            elif Path(reported) != profile:
                result.notes.append(f"pwsh reads its profile from {reported}, not {profile}, so SSC did not "
                                    "change it. " + add_lines_note(reported))
            else:
                result.loads = True
                if content is not None:
                    result.changes.append((profile, before, (content, before[1] if before else 0o644)))
                    created = created or before is None
        record = {"enabled": True, "profile": str(profile), "created": created, "files": files}
        if moved and len(result.changes) > changes and result.changes[changes][0] == recorded_profile:
            record["previous"] = str(recorded_profile)  # For a recovery journal that names it.
    else:
        record = {"enabled": False}
        if previous and (previous.get("enabled") or previous.get("leftover")):
            for name in FILES:
                path = folder / name
                before = snapshot(path)
                if before is None or not owned.get(name):
                    continue
                if digest(before[0]) != owned[name]:
                    result.notes.append(f"{path} changed after SSC wrote it, so it is yours now and stays.")
                    continue
                result.changes.append((path, before, None))
            target = recorded_profile or profile
            result.leftover = not take_out_block(result, home, target, bool(previous.get("created")), snapshot)
            if result.leftover:
                record = {"enabled": False, "profile": str(target), "created": bool(previous.get("created")),
                          "leftover": True}
    before = snapshot(record_path)
    after = (json.dumps(record).encode(), 0o600)
    if before != after:
        result.changes.append((record_path, before, after))
    return result


def removal(home, data, previous, snapshot):
    """Changes that take SSC's PowerShell setup out for restore. The record
    goes too, unless something could not be taken out."""
    result = plan(home, data, None, previous, False, snapshot)
    if result.leftover:
        return result
    record_path = data / RECORD
    result.changes = [change for change in result.changes if change[0] != record_path]
    before = snapshot(record_path)
    if before is not None:
        result.changes.append((record_path, before, None))
    return result


def prompt_note(mac, path=None):
    """A note when Oh My Posh, which draws SSC's prompt in PowerShell 7, is
    missing; None when it is there."""
    if shutil.which("oh-my-posh", path=path):
        return None
    where = ("SSC installs it with Homebrew (not with --skip-deps): type ssc update --powershell." if mac else
             "It has no APT package, so SSC does not install it on Linux; to add it yourself, see "
             "https://ohmyposh.dev/docs/installation/linux")
    return ("Oh My Posh, which draws SSC's prompt in PowerShell 7, is not installed, so PowerShell keeps "
            f"its own prompt; everything else works. {where}")
