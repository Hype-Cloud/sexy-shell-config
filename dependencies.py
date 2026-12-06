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
        entry = _object(checkouts[name], where, ("source", "commit", "systems"))
        _text(entry["source"], f"{where}.source", SOURCE)
        _text(entry["commit"], f"{where}.commit", COMMIT)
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


def _checkout(folder, commit):
    if folder.is_symlink():
        return {"state": "link"}
    if not folder.exists():
        return {"state": "absent"}
    try:
        head = (folder / ".git" / "HEAD").read_text(encoding="ascii").strip()
    except (OSError, ValueError):
        return {"state": "unknown"}
    if not COMMIT.fullmatch(head):
        return {"state": "unknown"}  # On a branch: not how SSC checks it out.
    return {"state": "pinned" if head == commit else "different", "commit": head}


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
              "checkouts": {}, "artifacts": {}, "packages": {}, "commands": {}}
    for name, entry in manifest["checkouts"].items():
        if system in entry["systems"]:
            report["checkouts"][name] = _checkout(data / name, entry["commit"])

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
