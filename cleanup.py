"""What SSC installed, and how to remove it yourself after a restore (issue #16).

SSC records each component it installs that was not there before, in
~/.local/share/ssc/inventory.json. After a restore it lists the recorded
components that are still installed and prints standard removal commands for
those that are safe to remove. It never runs them: they are text to copy.

The shared part (records, policy, output) knows nothing about a package manager.
Each installation channel has a small adapter with the same four methods:

    supported()          whether the channel exists on this computer
    present(names)       which of the recorded names are still installed
    kept(names)          {name: reason} for those not to remove (dependencies)
    command(names)       the removal command (argv) for the rest, or None

A record of a channel without an adapter, or whose adapter is unsupported
here, is never offered for removal. To add a channel (for example pacman or
DNF for issue #8): write an adapter, add it to ADAPTERS, record its installs
with record(), and test it; nothing else changes. See docs/DEVELOPMENT.md.
"""
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shlex
import subprocess
import tempfile
import time

INVENTORY = "inventory.json"
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9 +._@-]{0,99}\Z")  # Spaces: font file names.
HOMEBREW = "/opt/homebrew/bin/brew"  # Only the native Apple silicon Homebrew.
PYTHON = re.compile(r"python@3\.\d+\Z")  # Homebrew's Python formulae.
FONT = re.compile(r"MesloLGS NF (Regular|Bold|Italic|Bold Italic)\.ttf\Z")  # The fonts SSC installs.


def run(args):
    """Read-only queries only: package lists, dependencies, simulations."""
    try:
        return subprocess.run(args, capture_output=True, text=True, timeout=60,
                              env=dict(os.environ, LC_ALL="C", HOMEBREW_NO_AUTO_UPDATE="1"))
    except (OSError, subprocess.SubprocessError):
        return None


# Records


def load(data):
    """The inventory, or None when there is none (an installation from before it)."""
    try:
        inventory = json.loads((data / INVENTORY).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return None
    if not isinstance(inventory, dict) or inventory.get("version") != 1 \
            or not isinstance(inventory.get("components"), list):
        return None
    components = [c for c in inventory["components"] if isinstance(c, dict)
                  and isinstance(c.get("channel"), str) and isinstance(c.get("name"), str)
                  and NAME.match(c["name"])]
    return {"complete": inventory.get("complete") is True, "components": components}


def save(data, inventory):
    data.mkdir(parents=True, exist_ok=True, mode=0o700)
    content = json.dumps({"version": 1, **inventory}, indent=1, sort_keys=True).encode()
    fd, temporary = tempfile.mkstemp(dir=data, prefix=".inventory.")
    try:
        with os.fdopen(fd, "wb") as output:
            output.write(content)
            os.fchmod(output.fileno(), 0o600)
        os.replace(temporary, data / INVENTORY)
    finally:
        Path(temporary).unlink(missing_ok=True)


def record(data, channel, names, first_install=False, **details):
    """Remember that SSC installed NAMES, which were not installed before, through CHANNEL.
    first_install: the inventory starts with the first installation, so it is complete."""
    inventory = load(data)
    if inventory is None:
        inventory = {"complete": bool(first_install), "components": []}
    known = {(c["channel"], c["name"]) for c in inventory["components"]}
    day = time.strftime("%Y-%m-%d")
    for name in names:
        if NAME.match(name) and (channel, name) not in known:
            inventory["components"].append({"channel": channel, "name": name, "installed": day, **details})
            known.add((channel, name))
    save(data, inventory)


def start(data, first_install):
    """At an installation or update: start the inventory if there is none."""
    if load(data) is None:
        save(data, {"complete": bool(first_install), "components": []})


def forget(data, channel, names):
    """Drop records of components that are no longer installed: if they come back,
    someone else installed them."""
    inventory = load(data)
    if not inventory:
        return
    names = set(names)
    kept = [c for c in inventory["components"] if not (c["channel"] == channel and c["name"] in names)]
    if len(kept) != len(inventory["components"]):
        save(data, {**inventory, "components": kept})


# Adapters


class Apt:
    """Ubuntu and Debian, also under WSL: packages SSC installed with APT
    (including Fastfetch's official .deb, which dpkg manages the same way)."""
    title = "APT packages"
    note = "APT keeps their configuration files and the packages they pulled in."
    protected = {"python3": "SSC's installer needs it to run again",
                 # Often only recommended, so APT's simulation does not see who needs it.
                 "ca-certificates": "secure connections of other programs rely on it"}
    shell_package = "zsh"  # Always kept: the restored configuration and the next step use it.

    def supported(self):
        return platform.system() == "Linux" and os.access("/usr/bin/apt-get", os.X_OK)

    def present(self, names):
        """The names still installed, or None when that cannot be checked."""
        result = run(["dpkg-query", "-W", "-f=${Package} ${Status}\n", *names])
        if result is None:
            return None
        return {line.split()[0] for line in result.stdout.splitlines()
                if line.endswith(" install ok installed")}

    def removes(self, names):
        """What APT would remove with NAMES, from a simulation that changes nothing;
        None when it cannot tell, or when APT would install something in their place."""
        result = run(["apt-get", "-s", "remove", *names])
        if result is None or result.returncode or any(line.startswith("Inst ") for line in result.stdout.splitlines()):
            return None
        return {line.split()[1] for line in result.stdout.splitlines() if line.startswith("Remv ")}

    def kept(self, names):
        kept = {}
        for name in sorted(names):
            removed = self.removes([name])
            if removed is None:
                kept[name] = "APT could not confirm that removing it removes nothing else"
            elif removed - set(names):
                kept[name] = "other installed packages depend on it"
        return kept

    def command(self, names):
        removed = self.removes(names)
        if removed is None or removed != set(names):
            return None
        return ([] if os.geteuid() == 0 else ["sudo"]) + ["apt-get", "remove", *sorted(names)]


class BrewFormulae:
    """Homebrew formulae SSC installed with the native Apple silicon Homebrew."""
    title = "Homebrew formulae"
    note = "Homebrew keeps the formulae they pulled in."
    protected = {}
    shell_package = "zsh"
    cask = False

    def __init__(self):
        self._installed = None
        self.failed = False

    def supported(self):
        return platform.system() == "Darwin" and os.access(HOMEBREW, os.X_OK)

    def installed(self):
        """{full name: (aliases and old names, dependencies)} of every installed formula."""
        if self._installed is None:
            result = run([HOMEBREW, "info", "--json=v2", "--installed"])
            self._installed = {}
            try:
                formulae = json.loads(result.stdout)["formulae"]
            except (AttributeError, ValueError, KeyError, TypeError):
                formulae = []
            if result is None or result.returncode or not isinstance(formulae, list):
                self.failed, formulae = True, []
            for formula in formulae:
                try:
                    names = {formula["name"], formula["full_name"], *formula.get("aliases", []),
                             *formula.get("oldnames", [])}
                    dependencies = set()
                    for keg in formula.get("installed", []):
                        dependencies |= {d["full_name"] for d in keg.get("runtime_dependencies", [])}
                    self._installed[formula["full_name"]] = (names, dependencies)
                except (KeyError, TypeError):
                    continue
        return self._installed

    def resolve(self, name):
        return next((full for full, (names, _) in self.installed().items() if name in names), None)

    def present(self, names):
        present = {name for name in names if self.resolve(name)}
        return None if self.failed else present

    def kept(self, names):
        removing = {self.resolve(name) for name in names}
        kept = {}
        for name in names:
            full = self.resolve(name)
            if PYTHON.match(full or ""):  # As with APT's python3.
                kept[name] = "SSC's installer needs it to run again"
                removing.discard(full)
                continue
            users = [other for other, (_, dependencies) in self.installed().items()
                     if full in dependencies and other not in removing]
            if users:
                kept[name] = "other installed formulae depend on it"
                removing.discard(full)
        return kept

    def command(self, names):
        return [HOMEBREW, "uninstall", *sorted(names)]


class BrewCasks:
    """Apps SSC installed as Homebrew casks (Docker Desktop with the tools, iTerm2)."""
    title = "Homebrew casks"
    note = "Homebrew removes the apps but leaves their settings in place."
    protected = {}
    shell_package = None

    def supported(self):
        return BrewFormulae.supported(self)

    def present(self, names):
        result = run([HOMEBREW, "list", "--cask"])
        return set(result.stdout.split()) & set(names) if result and not result.returncode else None

    def kept(self, names):
        return {}

    def command(self, names):
        # No --zap: the apps' settings stay.
        return [HOMEBREW, "uninstall", "--cask", *sorted(names)]


class Files:
    """Files SSC copied (the MesloLGS NF fonts): offered only while each is
    still exactly the file SSC installed."""
    title = "Fonts"
    protected = {}
    shell_package = None

    def __init__(self, records, home):
        self.records = {c["name"]: c for c in records if c["channel"] == "file"}
        self.fonts = Path(home) / "Library/Fonts"

    def supported(self):
        return platform.system() == "Darwin"

    def path(self, name):
        """Only where SSC puts them: one of its MesloLGS NF files in ~/Library/Fonts."""
        path = self.records.get(name, {}).get("path")
        if isinstance(path, str) and FONT.match(name) and Path(path) == self.fonts / name:
            return self.fonts / name
        return None

    def present(self, names):
        present = set()
        for name in names:
            path = self.path(name)
            try:
                if path and path.is_file() and not path.is_symlink() and \
                        hashlib.sha256(path.read_bytes()).hexdigest() == self.records[name].get("sha256"):
                    present.add(name)
            except OSError:
                continue
        return present

    def kept(self, names):
        return {}

    def command(self, names):
        return ["rm", "--", *(str(self.path(name)) for name in sorted(names))]


def adapters(records, home):
    """The adapters of the channels SSC installs through, by channel name."""
    return {"apt": Apt(), "brew-formula": BrewFormulae(), "brew-cask": BrewCasks(), "file": Files(records, home)}


# Components that SSC installed but suggests no command for, with guidance.
GUIDANCE = {
    "homebrew": ("Homebrew", lambda: platform.system() == "Darwin" and os.access(HOMEBREW, os.X_OK),
                 "other apps and tools may use it. To remove it with everything it installed, "
                 "follow Homebrew's instructions: https://docs.brew.sh/FAQ#how-do-i-uninstall-homebrew"),
    "command-line-tools": ("Apple Command Line Tools",
                           lambda: platform.system() == "Darwin" and
                           (run(["/usr/bin/xcode-select", "-p"]) or subprocess.CompletedProcess([], 1)).returncode == 0,
                           "Homebrew, Git and developer tools use them; Apple recommends keeping them."),
}


# The summary


def summary(records, available):
    """Groups of (title, names, kept {name: reason}, command or None, separate),
    guidance lines, and the titles of channels that could not be checked."""
    groups, guidance, unchecked = [], [], []
    by_channel = {}
    for component in records:
        by_channel.setdefault(component["channel"], []).append(component)
    for channel, components in by_channel.items():
        if channel in GUIDANCE:
            title, present, note = GUIDANCE[channel]
            if present():
                guidance.append((title, note))
            continue
        adapter = available.get(channel)
        if adapter is None or not adapter.supported():
            continue  # Unknown or another platform's channel: never offered.
        names = sorted({c["name"] for c in components})
        present = adapter.present(names)
        if present is None:
            unchecked.append(adapter.title)
            continue
        if not present:
            continue
        # iTerm2 always on its own, so it can stay.
        parts = [(sorted(present - {"iterm2"}), False)]
        if channel == "brew-cask" and "iterm2" in present:
            parts.append((["iterm2"], True))
        for part, separate in parts:
            if not part:
                continue
            kept = {name: adapter.protected[name] for name in part if name in adapter.protected}
            if adapter.shell_package in part:
                kept[adapter.shell_package] = "your restored shell configuration runs in it"
            removable = [name for name in part if name not in kept]
            kept.update(adapter.kept(removable))
            removable = [name for name in removable if name not in kept]
            command = adapter.command(removable) if removable else None
            if removable and command is None:
                kept.update(dict.fromkeys(removable, "SSC could not establish a safe command"))
            title = "iTerm2 (Homebrew cask)" if separate else adapter.title
            groups.append((title, part, kept, command, separate))
    return groups, guidance, unchecked


def render(inventory, data, home, available=None):
    """The lines to print after a restore, or [] when there is nothing to say."""
    lines = []
    if inventory is None:
        if (data / INVENTORY).exists() or (data / INVENTORY).is_symlink():
            return [f"SSC could not read its record of what it installed ({data / INVENTORY}),",
                    "so it suggests no commands to remove anything."]
        return ["SSC does not know which packages this installation added: it was installed",
                "before SSC kept a record of them, so it suggests no commands to remove them."]
    available = adapters(inventory["components"], home) if available is None else available
    available_adapters = {adapter.title: adapter for adapter in available.values()}
    groups, guidance, unchecked = summary(inventory["components"], available)
    shown = lambda path: "~/" + str(path.relative_to(home)) if path.is_relative_to(home) else str(path)
    if groups or guidance:
        lines.append("Still on this computer:")
        for title, names, _, _, separate in groups:
            lines.append(f"  {title}" if separate else f"  {title}: {', '.join(names)}")
        for title, _ in guidance:
            lines.append(f"  {title}")
    if not inventory["complete"]:
        lines.append("Packages that versions of SSC before 1.1 installed are not listed: SSC did not record them.")
    commands = [(title, command, kept, separate) for title, _, kept, command, separate in groups]
    if any(command for _, command, _, _ in commands):
        lines += ["", "Your restored shell does not need these removed. To remove them anyway, run what you want of:"]
        for title, command, _, separate in commands:
            if command and not separate:
                lines.append(f"  {shlex.join(command)}")
        notes = {getattr(available_adapters[title], "note", "") for title, command, _, separate in commands
                 if command and not separate and title in available_adapters}
        lines += sorted(note for note in notes if note)
        lines.append("These remove only the listed items, not your own files. SSC recorded them when it installed "
                     "them: leave out any that you have since reinstalled yourself or that other programs now use.")
    for title, command, _, separate in commands:
        if command and separate:
            lines += ["", f"To remove iTerm2 too (its settings stay): {shlex.join(command)}"]
    kept = [(name, reason) for _, _, reasons, _, _ in groups for name, reason in reasons.items()]
    if kept:
        lines += ["", "Left out of these commands: " +
                  "; ".join(f"{name} ({reason})" for name, reason in sorted(kept)) + "."]
    for title, note in guidance:
        lines += ["", f"{title}: {note}"]
    for title in unchecked:
        lines += ["", f"{title}: SSC could not check which of the ones it installed are still there, "
                      "so it suggests no command for them."]
    return lines


def own_files(data, home):
    """The line every restore ends its summary with, whatever SSC installed (B4)."""
    shown = lambda path: "~/" + str(path.relative_to(home)) if path.is_relative_to(home) else str(path)
    return (f"SSC's own files stay in {shown(data)} and {shown(home / 'SSC Backups')}; "
            "delete them when you no longer need them.")
