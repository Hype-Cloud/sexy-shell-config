"""SSC's dependency manifest (issue #74).

dependencies.json in this release lists what SSC pins or installs by name: its
Git checkouts at exact commits, the Fastfetch .deb per CPU with its SHA-256,
the Homebrew, APT and WinGet package names, and the values get.sh carries
before the release archive is there. install.py reads its pins and package
names from it; tests keep get.sh and get.ps1 in step with it.

The manifest is data and is checked strictly: exact keys, no key, entry or
package twice, full commits and checksums, sources on github.com only. With a
manifest that does not pass, install.py refuses to install or update; restore
and recover never read it.

    python3 dependencies.py observe

prints, read-only, what this computer has: each checkout against its pin, the
package versions in the package database, whether SSC's inventory says SSC
installed them, and where each command comes from and the CPU it is built
for. It runs none of the tools, changes nothing, sends nothing and prints no
path.
"""
import json
import os
from pathlib import Path
import platform
import re
import shutil
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
import cleanup  # noqa: E402  (next to this file)

MANIFEST = ROOT / "dependencies.json"
SCHEMA = 1
LIMIT = 64 * 1024

# The entries install.py uses by name: a manifest has exactly these.
CHECKOUTS = ("oh-my-zsh", "powerlevel10k", "fzf-legacy")
ARTIFACTS = ("fastfetch-deb",)
SYSTEMS = ("macos", "linux")
MACHINES = ("x86_64", "aarch64")
WINDOWS_ARCHITECTURES = ("x64", "arm64")

SOURCE = re.compile(r"https://github\.com/[A-Za-z0-9-]{1,39}/[A-Za-z0-9._-]{1,100}\.git")
RELEASE = r"https://github\.com/[A-Za-z0-9-]{1,39}/[A-Za-z0-9._-]{1,100}/releases/download/"
COMMIT = re.compile(r"[0-9a-f]{40}")
SHA256 = re.compile(r"[0-9a-f]{64}")
VERSION = re.compile(r"[0-9]{1,4}(\.[0-9]{1,4}){1,3}")
PACKAGE = re.compile(r"[a-z0-9][a-z0-9+._@-]{0,63}")
WINGET_ID = re.compile(r"[A-Za-z0-9][A-Za-z0-9-]{0,49}(\.[A-Za-z0-9][A-Za-z0-9-]{0,49}){1,3}")
LABEL = re.compile(r"[A-Za-z0-9][A-Za-z0-9 ]{0,39}")
COMMAND = re.compile(r"[a-z0-9][a-z0-9-]{0,31}")
OPTION = re.compile(r"--[a-z][a-z-]{0,31}|[a-z][a-z-]{0,31}")
FAMILY = re.compile(r"[A-Za-z0-9.]{1,64}_[a-z0-9]{13}")
TEAM_ID = re.compile(r"[A-Z0-9]{10}")
HOMEBREW_PACKAGE = re.compile(r"https://github\.com/Homebrew/brew/releases/(latest/download|download/[0-9.]{1,20})/"
                              r"Homebrew(-[0-9.]{1,20})?\.pkg")

# A stand-in when the manifest does not load: no pins and no packages.
# install.py then refuses install and update, so nothing uses it to install.
EMPTY = {
    "schema": SCHEMA, "checkouts": {}, "artifacts": {},
    "packages": {"homebrew": {"required": [], "tools": [], "powershell": []},
                 "apt": {"required": [], "tools": []}, "winget": {"powershell": [], "tools": []}},
    "bootstrap": {},
}


class ManifestError(ValueError):
    pass


def load(path=MANIFEST):
    """The checked manifest. ManifestError says what is wrong with it."""
    path = Path(path)
    try:
        if path.is_symlink() or not path.is_file():
            raise ManifestError(f"{path.name} is missing or not a regular file")
        content = path.read_bytes()
    except OSError as error:
        raise ManifestError(f"{path.name} cannot be read ({error.strerror})") from None
    if len(content) > LIMIT:
        raise ManifestError(f"{path.name} is larger than {LIMIT} bytes")
    try:
        data = json.loads(content.decode("utf-8"), object_pairs_hook=_unique_keys,
                          parse_constant=_no_constant)
        return validate(data)
    except ManifestError as error:
        raise ManifestError(f"{path.name}: {error}") from None
    except ValueError as error:  # Not JSON, or not UTF-8.
        raise ManifestError(f"{path.name} is not valid JSON ({error})") from None


def _unique_keys(pairs):
    result = {}
    for key, value in pairs:
        if key in result:
            raise ManifestError(f"the key {key!r} appears twice")
        result[key] = value
    return result


def _no_constant(name):
    raise ManifestError(f"{name} is not a value the manifest may have")


def _object(value, where, keys):
    if not isinstance(value, dict):
        raise ManifestError(f"{where} must be an object")
    missing = [key for key in keys if key not in value]
    unknown = sorted(set(value) - set(keys))
    if missing or unknown:
        problems = ([f"missing {', '.join(missing)}"] if missing else []) + \
                   ([f"unknown {', '.join(unknown)}"] if unknown else [])
        raise ManifestError(f"{where}: {'; '.join(problems)}"[:300])
    return value


def _text(value, where, pattern):
    if not isinstance(value, str) or not pattern.fullmatch(value):
        raise ManifestError(f"{where} is not valid: {value!r}"[:300])
    return value


def _pattern(pattern):
    return lambda value, where: _text(value, where, pattern)


def _choice(choices):
    def check(value, where):
        if not isinstance(value, str) or value not in choices:
            raise ManifestError(f"{where} must be one of: {', '.join(choices)}")
        return value
    return check


def _list(value, where, check, empty=False):
    if not isinstance(value, list) or len(value) > 64 or not (value or empty):
        raise ManifestError(f"{where} must be a list of {0 if empty else 1} to 64 entries")
    items = [check(item, f"{where}[{index}]") for index, item in enumerate(value)]
    keys = [json.dumps(item, sort_keys=True) for item in items]
    if len(set(keys)) != len(keys):
        raise ManifestError(f"{where} lists an entry twice")
    return items


def _winget_package(value, where):
    _object(value, where, ("id", "name", "command", "architectures", "options", "family"))
    _text(value["id"], f"{where}.id", WINGET_ID)
    _text(value["name"], f"{where}.name", LABEL)
    _text(value["command"], f"{where}.command", COMMAND)
    _list(value["architectures"], f"{where}.architectures", _choice(WINDOWS_ARCHITECTURES))
    if not isinstance(value["options"], list) or len(value["options"]) > 4:
        raise ManifestError(f"{where}.options must be a list of up to 4 entries")
    for index, option in enumerate(value["options"]):
        _text(option, f"{where}.options[{index}]", OPTION)
    if value["family"] is not None:
        _text(value["family"], f"{where}.family", FAMILY)
    return value


def _distinct(values, where):
    if len({value.lower() for value in values}) != len(values):
        raise ManifestError(f"{where} repeat a value")


def validate(data):
    """DATA when it is a manifest of this schema; ManifestError otherwise."""
    _object(data, "the manifest", ("schema", "checkouts", "artifacts", "packages", "bootstrap"))
    if type(data["schema"]) is not int or data["schema"] != SCHEMA:
        raise ManifestError(f"schema {data['schema']!r} is not {SCHEMA}"[:300])

    checkouts = _object(data["checkouts"], "checkouts", CHECKOUTS)
    for name in CHECKOUTS:
        where = f"checkouts.{name}"
        entry = _object(checkouts[name], where, ("source", "commit", "replaces", "systems"))
        _text(entry["source"], f"{where}.source", SOURCE)
        _text(entry["commit"], f"{where}.commit", COMMIT)
        # Commits SSC shipped earlier for this checkout: only a checkout at one
        # of these may be replaced by the pin (issue #76).
        _list(entry["replaces"], f"{where}.replaces", lambda value, at: _text(value, at, COMMIT), empty=True)
        if entry["commit"] in entry["replaces"]:
            raise ManifestError(f"{where}.replaces lists the pinned commit")
        _list(entry["systems"], f"{where}.systems", _choice(SYSTEMS))

    artifacts = _object(data["artifacts"], "artifacts", ARTIFACTS)
    for name in ARTIFACTS:
        where = f"artifacts.{name}"
        entry = _object(artifacts[name], where, ("version", "systems", "files"))
        version = _text(entry["version"], f"{where}.version", VERSION)
        _list(entry["systems"], f"{where}.systems", _choice(SYSTEMS))
        files = entry["files"]
        if not isinstance(files, dict) or not files or set(files) - set(MACHINES):
            raise ManifestError(f"{where}.files must name one or more of: {', '.join(MACHINES)}")
        # The URL names the version, so the version and the files cannot disagree.
        url = re.compile(RELEASE + re.escape(version) + r"/[A-Za-z0-9._-]{1,100}")
        for machine, file in files.items():
            _object(file, f"{where}.files.{machine}", ("url", "sha256"))
            _text(file["url"], f"{where}.files.{machine}.url", url)
            _text(file["sha256"], f"{where}.files.{machine}.sha256", SHA256)
        for key in ("url", "sha256"):
            _distinct([file[key] for file in files.values()], f"{where}.files' {key} values")

    packages = _object(data["packages"], "packages", ("homebrew", "apt", "winget"))
    for manager, groups in (("homebrew", ("required", "tools", "powershell")), ("apt", ("required", "tools"))):
        entry = _object(packages[manager], f"packages.{manager}", groups)
        names = [name for group in groups
                 for name in _list(entry[group], f"packages.{manager}.{group}", _pattern(PACKAGE))]
        _distinct(names, f"packages.{manager}'s groups")
    winget = _object(packages["winget"], "packages.winget", ("powershell", "tools"))
    entries = [entry for group in ("powershell", "tools")
               for entry in _list(winget[group], f"packages.winget.{group}", _winget_package)]
    for key in ("id", "command"):
        _distinct([entry[key] for entry in entries], f"packages.winget's {key} values")

    bootstrap = _object(data["bootstrap"], "bootstrap", ("homebrew", "apt"))
    homebrew = _object(bootstrap["homebrew"], "bootstrap.homebrew", ("package", "team-id", "python"))
    _text(homebrew["package"], "bootstrap.homebrew.package", HOMEBREW_PACKAGE)
    _text(homebrew["team-id"], "bootstrap.homebrew.team-id", TEAM_ID)
    _text(homebrew["python"], "bootstrap.homebrew.python", PACKAGE)
    apt = _object(bootstrap["apt"], "bootstrap.apt", ("python",))
    _text(apt["python"], "bootstrap.apt.python", PACKAGE)
    return data


# ---- Read-only observation ----

ELF_MACHINES = {3: "i386", 40: "arm", 62: "x86_64", 183: "aarch64"}
MACH_CPUS = {7: "i386", 12: "arm", 0x01000007: "x86_64", 0x0100000C: "arm64"}
COMMANDS = ("zsh", "git", "curl", "fzf", "eza", "zoxide", "fastfetch", "python3", "pwsh", "oh-my-posh")


def architecture(path):
    """The CPUs a program is built for, read from its header: a list such as
    ["arm64"] or ["x86_64", "arm64"], ["script"], or None if unknown."""
    try:
        with open(path, "rb") as file:
            head = file.read(4096)
    except OSError:
        return None
    if head[:2] == b"#!":
        return ["script"]
    if head[:4] == b"\x7fELF" and len(head) >= 20:
        machine = int.from_bytes(head[18:20], "little" if head[5] == 1 else "big")
        return [ELF_MACHINES.get(machine, "other")]
    if head[:4] in (b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe") and len(head) >= 12:
        return [_mach_cpu(int.from_bytes(head[4:8], "little"), int.from_bytes(head[8:12], "little"))]
    if head[:4] in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf") and len(head) >= 8:
        count, size = int.from_bytes(head[4:8], "big"), (20 if head[3] == 0xBE else 32)
        if not 0 < count <= 16 or 8 + count * size > len(head):
            return None  # Also a Java class file, which starts alike.
        return [_mach_cpu(int.from_bytes(head[8 + i * size:12 + i * size], "big"),
                          int.from_bytes(head[12 + i * size:16 + i * size], "big"))
                for i in range(count)]
    return None


def _mach_cpu(cpu, subtype):
    if cpu == 0x0100000C and subtype & 0xFFFFFF == 2:
        return "arm64e"
    return MACH_CPUS.get(cpu, "other")


def _source(path, home):
    """Where a program comes from, by its folder; never the path itself."""
    places = (("homebrew", ("/opt/homebrew", "/home/linuxbrew/.linuxbrew")),
              ("system", ("/usr/bin", "/bin", "/usr/sbin", "/sbin", "/usr/lib", "/usr/libexec", "/System")),
              ("local", ("/usr/local",)), ("snap", ("/snap",)), ("home", (str(home),)))
    for name, folders in places:
        if any(path == Path(folder) or Path(folder) in path.parents for folder in folders):
            return name
    return "other"


def checkout_head(folder):
    """The commit a checkout is at when its HEAD is detached, as SSC leaves
    it; None for a link, a branch, or anything else. Reads files only."""
    git = folder / ".git"
    try:
        if folder.is_symlink() or git.is_symlink() or not git.is_dir() or (git / "HEAD").is_symlink():
            return None
        head = (git / "HEAD").read_text(encoding="ascii").strip()
    except (OSError, ValueError):
        return None
    return head if COMMIT.fullmatch(head) else None


def _checkout(folder, entry):
    if folder.is_symlink():
        return {"state": "link"}
    if not folder.exists():
        return {"state": "absent"}
    head = checkout_head(folder)
    if head is None:
        return {"state": "unknown"}  # On a branch, say: not how SSC checks it out.
    state = "pinned" if head == entry["commit"] else "earlier" if head in entry["replaces"] else "different"
    return {"state": state, "commit": head}


def _homebrew_versions(names, prefix=Path("/opt/homebrew")):
    """Formula and version by the opt link Homebrew keeps for each formula and
    alias; None when it is not installed. No brew command runs."""
    cellar, result = prefix / "Cellar", {}
    for name in names:
        try:
            keg = (prefix / "opt" / name).resolve(strict=True)
        except (OSError, RuntimeError):
            result[name] = None
            continue
        if keg.parent.parent != cellar.resolve():
            result[name] = None
            continue
        result[name] = {"formula": keg.parent.name, "version": keg.name}
    return result


def _dpkg_versions(names):
    """Version and architecture of each installed package; None if dpkg-query does not answer."""
    try:
        result = subprocess.run(["dpkg-query", "-W", "-f=${Package}\t${Version}\t${Architecture}\t${db:Status-Abbrev}\n",
                                 *names], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.SubprocessError):
        return None
    versions = {}
    for line in result.stdout.splitlines():
        fields = line.split("\t")
        if len(fields) == 4 and fields[3].startswith("ii"):
            versions[fields[0]] = {"version": fields[1], "architecture": fields[2]}
    return {name: versions.get(name) for name in names}


def observe(manifest, home=None, environ=None, homebrew=Path("/opt/homebrew")):
    """What this computer has of the manifest's dependencies, as plain data."""
    environ = os.environ if environ is None else environ
    home = Path(home or Path.home())
    system = {"Darwin": "macos", "Linux": "linux"}.get(platform.system(), "other")
    data = Path(environ.get("XDG_DATA_HOME") or home / ".local/share") / "ssc"
    inventory = cleanup.load(data)  # None when missing or unreadable: unknown.
    recorded = None if inventory is None else {(c["channel"], c["name"]): c for c in inventory["components"]}

    def by_ssc(channel, *names):
        return None if recorded is None else any((channel, name) in recorded for name in names)

    report = {"observation": 1, "system": system, "machine": platform.machine(),
              "inventory": "missing or unreadable" if inventory is None
              else "complete" if inventory["complete"] else "partial",
              "checkouts": {}, "artifacts": {}, "packages": {}, "commands": {}, "last_check": last_check(data)}
    for name, entry in manifest["checkouts"].items():
        if system in entry["systems"]:
            report["checkouts"][name] = _checkout(data / name, entry)

    packages = manifest["packages"]
    if system == "macos":
        groups = packages["homebrew"]
        versions = _homebrew_versions([name for group in groups.values() for name in group], homebrew)
        report["packages"] = {"manager": "homebrew", **{
            group: {name: {"installed": versions[name], "installed_by_ssc": by_ssc(
                "brew-formula", name, (versions[name] or {}).get("formula", name))} for name in names}
            for group, names in groups.items()}}
    elif system == "linux":
        groups = packages["apt"]
        versions = _dpkg_versions(sorted({name for group in groups.values() for name in group} | {"fastfetch"}))
        if versions is None:
            report["packages"] = {"manager": "apt", "state": "unknown"}
        else:
            report["packages"] = {"manager": "apt", **{
                group: {name: {"installed": versions[name], "installed_by_ssc": by_ssc("apt", name)}
                        for name in names}
                for group, names in groups.items()}}
        deb = manifest["artifacts"]["fastfetch-deb"]
        record = (recorded or {}).get(("apt", "fastfetch"), {})
        report["artifacts"]["fastfetch-deb"] = {
            "version": deb["version"], "for_this_cpu": platform.machine() in deb["files"],
            "installed": None if versions is None else versions["fastfetch"],
            "installed_by_ssc": None if recorded is None else record.get("source", "apt") if record else False}

    for name in COMMANDS:
        found = shutil.which(name, path=environ.get("PATH"))
        if found:
            real = Path(os.path.realpath(found))
            report["commands"][name] = {"source": _source(real, home.resolve()), "architecture": architecture(real)}
        else:
            report["commands"][name] = None
    return report


# ---- Capability checks before the configuration is written (issue #75) ----

CHECK_RECORD = "capabilities.json"
OFF_RECORD = "integrations-off"  # Read by config/zshrc.
TIMEOUT = 15
VERSION_TEXT = re.compile(r"[0-9]+(?:\.[0-9]+){1,3}")
# What each optional tool gives the new shell, and what to do when it does not work.
OPTIONAL = {
    "fzf": ("Ctrl+T and Ctrl+R (fzf)", "install fzf 0.48 or later, which has fzf --zsh"),
    "zoxide": ("z and cd by folder name (zoxide)", "update zoxide"),
    "eza": ("ls with icons (eza); plain ls is used", "update eza"),
    "fastfetch": ("the system overview (Fastfetch)", "update Fastfetch, or type status off to stop it at startup"),
}


def shell_path(mac, environ=None):
    """The PATH the Zsh SSC sets up starts with: on a Mac, Homebrew's folders
    first (as ~/.zprofile puts them), then this one."""
    current = (os.environ if environ is None else environ).get("PATH", "")
    return os.pathsep.join(["/opt/homebrew/bin", "/opt/homebrew/sbin", current]) if mac else current


def _run(argv, folder, path, timeout):
    """One fixed command, no shell: a scratch HOME and folder, no input, a
    time limit. (code, output, errors), or None when it did not finish."""
    env = {"PATH": path, "HOME": str(folder), "TERM": "dumb", "NO_COLOR": "1", "LC_ALL": "C"}
    try:
        result = subprocess.run(argv, cwd=folder, env=env, stdin=subprocess.DEVNULL, capture_output=True,
                                timeout=timeout)
    except (OSError, subprocess.SubprocessError):
        return None
    return (result.returncode, result.stdout.decode("utf-8", "replace"),
            result.stderr.decode("utf-8", "replace"))


def _why(run, hide):
    """Why a check failed, in one line without local paths."""
    if run is None:
        return "it did not finish"
    line = next((line.strip() for line in (run[2] + "\n" + run[1]).splitlines() if line.strip()), "")
    for path, name in hide:
        line = line.replace(path, name)
    line = re.sub(r"(?<![\w~.])/[^\s'\"]*", "<path>", line)  # No other local path either.
    return f"exit code {run[0]}" + (f": {line[:160]}" if line else "")


def check(mac, data, root=ROOT, path=None, timeout=TIMEOUT, environ=None,
          distribution=Path("/usr/share/doc/fzf/examples"), powershell=False):
    """What the shell SSC sets up will find, before SSC writes it: for Zsh and
    each optional tool, whether it is there, its version, whether it is built
    for this CPU, and whether SSC's use of it works. Only fixed, read-only
    commands run, each with a scratch HOME and a time limit; nothing of the
    user's startup files is read. With powershell, also PowerShell 7 and
    Oh My Posh with SSC's theme, as the PowerShell profile uses them."""
    path = shell_path(mac, environ) if path is None else path
    native = "arm64" if mac else platform.machine()
    results = {}
    with tempfile.TemporaryDirectory(prefix="ssc-check-") as temp:
        folder = Path(temp).resolve()
        hide = ((str(folder), "~"), (str(root), "SSC"), (str(Path.home()), "~"))

        def tool(name, probe, works, failure):
            found = shutil.which(name, path=path)
            if not found:
                results[name] = {"status": "missing"}
                return
            cpus = architecture(os.path.realpath(found))
            entry = {"status": "ok", "native": None if not cpus or cpus == ["script"]
                     else any(cpu == native or (native, cpu) == ("arm64", "arm64e") for cpu in cpus)}
            if name != "zsh":
                version = _run([found, "--version"], folder, path, timeout)
                match = VERSION_TEXT.search(version[1]) if version and version[0] == 0 else None
                entry["version"] = match.group(0) if match else None
            run = _run([found, *probe], folder, path, timeout)
            result = works(run, entry) if run and run[0] == 0 else None
            if not result:
                entry.update(status="failed", detail=f"{failure} ({_why(run, hide)})")
            results[name] = entry

        def zsh_version(run, entry):
            version = run[1].strip()
            entry["version"] = version if VERSION_TEXT.fullmatch(version) else None
            return bool(entry["version"])

        def fzf_integration(run, entry):
            entry["zsh"] = "fzf --zsh" if run[1].strip() else None
            return bool(entry["zsh"])

        tool("zsh", ["-f", "-c", "print -r -- $ZSH_VERSION"], zsh_version, "Zsh does not start")
        tool("fzf", ["--zsh"], fzf_integration, "it has no Zsh integration (fzf --zsh)")
        fzf = results["fzf"]
        if fzf["status"] == "failed":
            # The same fallbacks, in the same order, as config/zshrc (Linux only).
            fallback = None if mac else "SSC's copy" if (data / "fzf-legacy/shell/key-bindings.zsh").is_file() \
                else "the distribution's files" if (distribution / "key-bindings.zsh").is_file() else None
            if fallback:
                fzf.update(status="ok", zsh=fallback)
                del fzf["detail"]
            else:
                fzf["zsh"] = None
        tool("zoxide", ["init", "zsh"], lambda run, entry: bool(run[1].strip()), "zoxide init zsh does not work")
        tool("eza", ["--icons=always", "-d", "."], lambda run, entry: True, "eza --icons=always does not work")
        config = root / "config/fastfetch" / ("compact.jsonc" if mac else "linux.jsonc")
        tool("fastfetch", ["--config", str(config), "--format", "json"],
             lambda run, entry: _json_list(run[1]), "Fastfetch does not accept SSC's settings")
        if powershell:
            # PowerShell 7 must start (the profile step also runs it), and Oh
            # My Posh must turn SSC's theme into a prompt script, as the
            # profile's oh-my-posh init pwsh does at each start.
            tool("pwsh", ["-NoLogo", "-NoProfile", "-NonInteractive", "-Command",
                          "$PSVersionTable.PSVersion.ToString()"],
                 lambda run, entry: bool(VERSION_TEXT.match(run[1].strip())), "PowerShell 7 does not start")
            tool("oh-my-posh", ["init", "pwsh", "--config", str(root / "config/powershell/ssc.omp.json"), "--print"],
                 lambda run, entry: bool(run[1].strip()), "it does not set up SSC's prompt (oh-my-posh init pwsh)")
    return results


def zsh_parses(mac, file, timeout=TIMEOUT):
    """Whether Zsh reads file without a syntax error (zsh -n runs none of
    it); None when there is no Zsh to ask."""
    path = shell_path(mac)
    zsh = shutil.which("zsh", path=path)
    if not zsh:
        return None
    with tempfile.TemporaryDirectory(prefix="ssc-check-") as temp:
        run = _run([zsh, "-f", "-n", str(file)], Path(temp).resolve(), path, timeout)
    return bool(run) and run[0] == 0


def _json_list(text):
    try:
        return isinstance(json.loads(text), list)
    except ValueError:
        return False


def zsh_problem(results):
    """Why the shell cannot be set up, or None: Zsh must start."""
    zsh = results["zsh"]
    if zsh["status"] == "missing":
        return "Zsh is not installed (it is not on PATH)"
    if zsh["status"] != "ok":
        return zsh.get("detail", "Zsh does not start")
    return None


def notes(results, mac):
    """One line for each optional part of the new shell that will not work,
    and for a tool built for another CPU."""
    lines = []
    for name, (part, remedy) in OPTIONAL.items():
        entry = results.get(name, {"status": "missing"})
        if entry["status"] == "missing":
            lines.append(f"Not available in the new shell: {part}. {name} is not installed.")
        elif entry["status"] != "ok":
            version = f" {entry['version']}" if entry.get("version") else ""
            lines.append(f"Not working in the new shell: {part}. {name}{version}: {entry.get('detail', 'unknown')}; "
                         f"{remedy}.")
            if entry["status"] == "failed":
                lines.append(f"The new shell leaves {name} off until it is updated or replaced.")
    for name, part in (("pwsh", "SSC's profile"), ("oh-my-posh", "SSC's prompt; PowerShell keeps its own")):
        entry = results.get(name, {})
        if entry.get("status") == "failed":
            version = f" {entry['version']}" if entry.get("version") else ""
            lines.append(f"Not working in PowerShell 7: {part}. {name}{version}: {entry.get('detail', 'unknown')}.")
    for name, entry in results.items():
        if entry.get("native") is False:
            lines.append(f"{name} is not built for this {'Mac' if mac else 'computer'}'s CPU, so it runs emulated "
                         "and slower; install the native build.")
    return lines


def _save(data, name, text):
    """Replace data/NAME with TEXT as a whole; a failed write changes nothing."""
    try:
        data.mkdir(parents=True, exist_ok=True, mode=0o700)
        fd, temporary = tempfile.mkstemp(dir=data, prefix=f".{name}.")
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as output:
                output.write(text)
            os.replace(temporary, data / name)
        finally:
            Path(temporary).unlink(missing_ok=True)
    except OSError:
        pass


def save_check(data, results):
    """Keep the result with its time for dependencies.py observe. Not a
    setting and not needed by restore: a failed write changes nothing."""
    record = {"check": 1, "time": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
              "system": "macos" if platform.system() == "Darwin" else "linux", "machine": platform.machine(),
              "tools": results}
    _save(data, CHECK_RECORD, json.dumps(record, indent=1))


def save_off(data, results, mac, environ=None):
    """The optional integrations the check found installed but not working,
    for config/zshrc to leave off: one line each, with the program's real path
    and modification time, so that the shell tries it again once it is
    updated or replaced. No file when nothing is off. Local only: never shown,
    and not part of capabilities.json."""
    path = shell_path(mac, environ)
    lines = []
    for name in OPTIONAL:
        found = shutil.which(name, path=path) if results.get(name, {}).get("status") == "failed" else None
        if not found:
            continue
        real = os.path.realpath(found)
        try:
            changed = int(os.stat(real).st_mtime)
        except OSError:
            continue
        if not any(character in real for character in "\t\n"):
            lines.append(f"{name}\t{real}\t{changed}\n")
    if lines:
        _save(data, OFF_RECORD, "".join(lines))
    else:
        try:
            (data / OFF_RECORD).unlink(missing_ok=True)
        except OSError:
            pass


def last_check(data):
    """The last recorded check, or None when there is none or it cannot be read."""
    try:
        record = json.loads((data / CHECK_RECORD).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    if not isinstance(record, dict) or record.get("check") != 1 or not isinstance(record.get("tools"), dict):
        return None
    return {"time": record.get("time"), "tools": record["tools"]}


def main(arguments):
    if arguments != ["observe"]:
        print("Usage: python3 dependencies.py observe", file=sys.stderr)
        return 2
    try:
        manifest = load()
    except ManifestError as error:
        print(f"SSC: {error}", file=sys.stderr)
        return 1
    print(json.dumps(observe(manifest), indent=2))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
