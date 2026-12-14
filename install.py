import argparse
import base64
from contextlib import contextmanager, nullcontext
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shlex
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parent
sys.path.insert(0, str(ROOT))
import alias_import  # noqa: E402  (next to this file)
import cleanup  # noqa: E402
import dependencies  # noqa: E402
import powershell_setup  # noqa: E402
import vscode_font  # noqa: E402

FILES = {
    ".zshrc": "zshrc",
    ".zprofile": "zprofile",
    ".ssc-brew.zsh": "ssc-brew.zsh",
    ".p10k.zsh": "p10k.zsh",
    ".config/fastfetch/compact.jsonc": "fastfetch/compact.jsonc",
    ".config/fastfetch/linux.jsonc": "fastfetch/linux.jsonc",
    ".ssc-tips.zsh": "tips.zsh",
    ".ssc-extras.zsh": "extras.zsh",
    ".ssc-default-shell.sh": "default-shell.sh",
}
# An assignment to ZDOTDIR in a Zsh startup file, also after export, typeset
# or declare and their options, or after ; && || or ( on the same line.
ZDOTDIR_ASSIGNMENT = re.compile(r"(?:^|[\s;&|(])(?:(?:export|typeset|declare)\s+(?:-\w+\s+)*)?ZDOTDIR=(\S*)")


def startup_folder(home, environ, zshenv=True):
    """Where Zsh would read its startup files instead of home, and what sets
    it: (folder, source), or None when they are read from home. SSC manages
    ~/.zshrc and ~/.zprofile only. Runs nothing of the user's startup code:
    it looks at the exported ZDOTDIR (not in VS Code's terminal, which
    exports a temporary one of its own and then loads the user's files) and,
    with zshenv, at assignments in ~/.zshenv, the file Zsh reads before
    ZDOTDIR matters."""
    value = None if environ.get("VSCODE_INJECTION") else environ.get("ZDOTDIR")
    if value and Path(value).expanduser().resolve() != home:
        return value, "the environment"
    if not zshenv:
        return None
    try:
        lines = (home / ".zshenv").read_text(errors="replace").splitlines()
    except OSError:
        return None
    for line in lines:
        match = None if line.lstrip().startswith("#") else ZDOTDIR_ASSIGNMENT.search(line)
        if match:
            folder = match.group(1).rstrip(";").strip("\"'")
            if folder.rstrip("/") not in ("$HOME", "${HOME}", "~", str(home)):
                return folder or "an empty value", "~/.zshenv"
    return None


# Pins and package names come from dependencies.json in this release (#74).
# A manifest that does not load stops install and update in main(); restore
# and recover never need it.
try:
    DEPENDENCIES, DEPENDENCIES_ERROR = dependencies.load(), None
except dependencies.ManifestError as error:
    DEPENDENCIES, DEPENDENCIES_ERROR = dependencies.EMPTY, error
FORMULAE = tuple(DEPENDENCIES["packages"]["homebrew"]["required"])
TOOLS = tuple(DEPENDENCIES["packages"]["homebrew"]["tools"])
POWERSHELL_FORMULAE = tuple(DEPENDENCIES["packages"]["homebrew"]["powershell"])
APT_PACKAGES = tuple(DEPENDENCIES["packages"]["apt"]["required"])
APT_TOOLS = tuple(DEPENDENCIES["packages"]["apt"]["tools"])
# For the install command only: a package's setup question (tzdata on a minimal
# system) takes its default instead of waiting. Through env, so sudo keeps it;
# nothing is exported and no system setting changes.
APT_INSTALL = ("/usr/bin/env", "DEBIAN_FRONTEND=noninteractive", "apt-get", "install", "-y", "--no-install-recommends")
# SSC's own Git checkouts, each at its pinned commit.
CHECKOUTS = DEPENDENCIES["checkouts"]
NATIVE_BREW = "/opt/homebrew/bin/brew"
# Ubuntu 24.04 (the default WSL release) has no Fastfetch package. Use the
# official .deb for this CPU from the Fastfetch release, pinned to its version
# and checksum.
FASTFETCH = DEPENDENCIES["artifacts"].get("fastfetch-deb", {"version": None, "files": {}})
FASTFETCH_DEBS = {machine: (file["url"], file["sha256"]) for machine, file in FASTFETCH["files"].items()}


def detect_platform():
    system, machine = platform.system(), platform.machine()
    if (system, machine) == ("Darwin", "arm64"):
        return "macOS Apple Silicon"
    if system == "Darwin" and rosetta():
        raise ValueError("This terminal runs under Rosetta. Run the installer natively: "
                         "arch -arm64 ./install.sh, or turn off \"Open using Rosetta\" for your terminal app.")
    # 64-bit Linux on x86-64 or ARM64. A 32-bit system on a 64-bit kernel runs a
    # 32-bit Python, whose packages SSC does not support.
    if system == "Linux" and machine in ("x86_64", "aarch64") and sys.maxsize > 2**32:
        release = Path("/etc/os-release").read_text().splitlines()
        distro = next((line[3:].strip('"') for line in release if line.startswith("ID=")), "")
        if distro in ("ubuntu", "debian"):
            return distro + (" on WSL" if "microsoft" in platform.release().lower() else "")
    raise ValueError("Supported platforms are macOS ARM64 and 64-bit Ubuntu/Debian on x86-64 or ARM64.")


def rosetta():
    result = subprocess.run(["/usr/sbin/sysctl", "-n", "sysctl.proc_translated"], capture_output=True, text=True)
    return result.stdout.strip() == "1"


def find_brew():
    """The native Apple silicon Homebrew. An Intel Homebrew in /usr/local is never used."""
    return NATIVE_BREW if os.access(NATIVE_BREW, os.X_OK) else None


# Homebrew's official settings for a quieter install, as in get.sh: no extra
# question (the installer already asked, also for the iTerm2 cask), no hints
# about its environment variables, no notes about /usr/bin tools that SSC's
# PATH puts after Homebrew's, and no list of new packages after an update.
HOMEBREW_QUIET = ("HOMEBREW_NO_ASK", "HOMEBREW_NO_ENV_HINTS", "HOMEBREW_NO_PATH_SHADOW_CHECK",
                  "HOMEBREW_NO_UPDATE_REPORT_NEW")
# Homebrew ends their installation with notes to add lines to ~/.zshrc.
SHELL_PLUGINS = ("powerlevel10k", "zsh-autosuggestions", "zsh-syntax-highlighting", "zsh-you-should-use", "fzf")
HOMEBREW_MISSING = ("Homebrew is missing. The SSC installer (get.sh) installs it, "
                    "or install it from brew.sh and run this again.")


def install_brew_dependencies(with_tools, data=None, extra=()):
    brew = find_brew()
    if not brew:
        raise ValueError(HOMEBREW_MISSING)

    env = dict(os.environ, HOMEBREW_NO_AUTO_UPDATE="1", HOMEBREW_NO_INSTALL_CLEANUP="1")
    if not with_tools:
        # Homebrew's documented switch (the HOMEBREW_NO_UPGRADE set before is no
        # Homebrew setting): brew install leaves a formula that is installed but
        # outdated as it is, also one SSC names by an alias. --with-tools
        # upgrades the selected formulae on purpose, as before.
        env["HOMEBREW_NO_INSTALL_UPGRADE"] = "1"

    def run(*args):
        subprocess.run([brew, *args], check=True, env=env)

    def list_packages(*args):
        return set(subprocess.check_output([brew, *args], text=True, env=env).split())

    if with_tools:
        run("update")

    installed = list_packages("list", "--formula")
    selected = (*FORMULAE, *extra, *TOOLS) if with_tools else (*FORMULAE, *extra)
    missing = [
        formula for formula in selected
        if formula not in installed
        and not (formula in ("zsh", "git", "curl") and system_tool(formula))
    ]
    if data:
        # Records of formulae that are gone: if they come back, someone else installed them.
        recorded = {c["name"] for c in (cleanup.load(data) or {}).get("components", ())
                    if c["channel"] == "brew-formula"}
        cleanup.forget(data, "brew-formula", recorded - installed)
    def install(formulae):
        try:
            run("install", *formulae)
        finally:
            if data:
                # Only formulae that were not installed before and are now (also after
                # a failure), by the name SSC asked for: an alias (python) maps to
                # another name and stays unrecorded.
                cleanup.record(data, "brew-formula",
                               sorted(set(formulae) & (list_packages("list", "--formula") - installed)))

    # PowerShell 7's formulae (Oh My Posh) on their own: its profile works
    # without them, so their failure leaves the Zsh setup to go on.
    later = [formula for formula in missing if formula in extra]
    missing = [formula for formula in missing if formula not in extra]
    if missing:
        install(missing)
        if set(missing) & set(SHELL_PLUGINS):
            print("SSC already loads these in its shell configuration, so Homebrew's notes about "
                  "adding lines to ~/.zshrc need no action.")
    if later:
        try:
            install(later)
        except subprocess.CalledProcessError as error:
            if error.returncode in (-signal.SIGINT, 130):
                raise
            print(f"Homebrew could not install {', '.join(later)} for PowerShell 7. The Zsh setup goes on; "
                  "PowerShell 7 keeps its own prompt. To try again: ssc update --powershell", file=sys.stderr)

    if with_tools:
        outdated = list_packages("outdated", "--formula", "--quiet")
        upgrades = [formula for formula in selected if formula in installed and formula in outdated]
        if upgrades:
            run("upgrade", *upgrades)
        casks = list_packages("list", "--cask")
        if "docker-desktop" in casks:
            if "docker-desktop" in list_packages("outdated", "--cask", "--greedy", "--quiet"):
                run("upgrade", "--cask", "--greedy", "docker-desktop")
        elif not Path("/Applications/Docker.app").exists() and not (Path.home() / "Applications/Docker.app").exists():
            try:
                run("install", "--cask", "docker-desktop")
            finally:
                if data and "docker-desktop" in list_packages("list", "--cask"):
                    cleanup.record(data, "brew-cask", ["docker-desktop"])
    git = system_tool("git")
    if not git:
        prefix = subprocess.check_output([brew, "--prefix", "git"], text=True, env=env).strip()
        git = Path(prefix) / "bin/git"
    return git


def system_tool(name):
    """The tool on PATH, except macOS's /usr/bin/git without Apple's Command
    Line Tools: that is only a stub that opens their install dialog."""
    path = shutil.which(name)
    if (path and name == "git" and platform.system() == "Darwin"
            and os.path.realpath(path) == "/usr/bin/git"
            and subprocess.run(["/usr/bin/xcode-select", "-p"], capture_output=True).returncode != 0):
        return None
    return path


def install_apt_dependencies(with_tools, data=None):
    required = (*APT_PACKAGES, *APT_TOOLS) if with_tools else APT_PACKAGES
    if with_tools and not shutil.which("docker"):
        required = (*required, "docker.io")
    optional = ("fastfetch", "docker-compose-v2", "docker-compose") if with_tools else ("fastfetch",)

    def installed(package):
        result = subprocess.run(["dpkg-query", "-W", "-f=${Status}", package],
                                capture_output=True, text=True)
        return result.returncode == 0 and result.stdout == "install ok installed"

    missing = [package for package in required if not installed(package)]
    if data:
        # Records of packages that are gone: if they come back, someone else installed them.
        recorded = {c["name"] for c in (cleanup.load(data) or {}).get("components", ()) if c["channel"] == "apt"}
        cleanup.forget(data, "apt", {package for package in recorded if not installed(package)})
    if not missing and not with_tools and shutil.which("fastfetch"):
        return
    prefix = [] if os.geteuid() == 0 else ["sudo"]
    if prefix and not shutil.which("sudo"):
        raise ValueError("Install APT dependencies as root or make sudo available.")
    subprocess.run([*prefix, "apt-get", "update"], check=True)
    available = {
        package for package in optional
        if subprocess.run(["apt-cache", "show", package], capture_output=True).returncode == 0
    }
    if "fastfetch" in available and not shutil.which("fastfetch"):
        missing.append("fastfetch")
    if with_tools:
        compose = next((package for package in optional[1:] if package in available), None)
        if compose and not any(installed(package) for package in optional[1:]):
            missing.append(compose)
    if missing:
        # Fastfetch joins the list by PATH, not by dpkg: never record what dpkg already had.
        before = {package for package in missing if data and installed(package)}
        try:
            subprocess.run([*prefix, *APT_INSTALL, *missing], check=True)
        finally:
            if data:
                cleanup.record(data, "apt", [package for package in missing
                                             if package not in before and installed(package)])
    if "fastfetch" not in available and not shutil.which("fastfetch"):
        before = bool(data) and installed("fastfetch")
        try:
            install_fastfetch_deb(prefix)
        finally:
            if data and not before and installed("fastfetch"):
                cleanup.record(data, "apt", ["fastfetch"], source="official .deb")


def install_fastfetch_deb(prefix):
    if platform.machine() not in FASTFETCH_DEBS:
        print("Fastfetch is unavailable in the configured APT repositories. Skipping it.")
        return
    url, checksum = FASTFETCH_DEBS[platform.machine()]
    print(f"Fastfetch is not in your APT repositories. Installing the official Fastfetch {FASTFETCH['version']} "
          "package from GitHub, verified by its SHA-256 checksum.")
    with tempfile.TemporaryDirectory(prefix="ssc-fastfetch-") as temp:
        package = Path(temp) / url.rsplit("/", 1)[1]
        subprocess.run([
            "curl", "--fail", "--silent", "--show-error", "--location",
            "--proto", "=https", "--proto-redir", "=https", "--output", package, url,
        ], check=True)
        if digest(package.read_bytes()) != checksum:
            raise ValueError("The downloaded Fastfetch package does not match its checksum. Nothing was installed.")
        os.chmod(temp, 0o755)  # apt reads the file as its own user.
        package.chmod(0o644)
        subprocess.run([*prefix, *APT_INSTALL, str(package)], check=True)


def install_dependencies(data, with_tools, formulae=()):
    """formulae: more Homebrew formulae on macOS (Oh My Posh for PowerShell 7).
    Returns the checkout replacements staged for the configuration
    transaction (see install_pinned)."""
    if os.environ.get("SSC_TEST_SANDBOX"):
        # Set by the tests (tests/sandbox.py) and inherited by every child
        # process, also where a script dropped --skip-deps on the way here.
        raise ValueError("SSC_TEST_SANDBOX is set: tests never run Homebrew or APT. No package was installed.")
    if platform.system() == "Darwin":
        git = install_brew_dependencies(with_tools, data, formulae)
        names = ["oh-my-zsh"]
    else:
        install_apt_dependencies(with_tools, data)
        git = "git"
        fzf = subprocess.run(["/usr/bin/fzf", "--zsh"], capture_output=True)
        names = (["fzf-legacy"] if fzf.returncode or not fzf.stdout else []) + ["powerlevel10k", "oh-my-zsh"]
    staged = []
    try:
        for name in names:
            replacement = install_pinned(data, git, name)
            if replacement:
                staged.append(replacement)
    except BaseException:
        for replacement in staged:
            discard(Path(replacement["staged"]))
        raise
    return staged


# What config/zshrc reads from each of SSC's checkouts: a replacement must have it.
CHECKOUT_ENTRY = {"oh-my-zsh": "oh-my-zsh.sh", "powerlevel10k": "powerlevel10k.zsh-theme",
                  "fzf-legacy": "shell/key-bindings.zsh"}
# What an upstream project writes into its own checkout and nothing of the
# user's: Oh My Zsh's cache and log, both ignored by its .gitignore.
REGENERATED = {"oh-my-zsh": ("cache/", "log/")}


def checkout_paths(data, name):
    """The checkout, the staged replacement and the copy kept until the
    transaction commits. Fixed names, so a journal can be checked."""
    return data / name, data / f".ssc-staged-{name}", data / f".ssc-previous-{name}"


def discard(path):
    """Remove one of SSC's own staged or kept copies (never a link's target)."""
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.is_dir():
        shutil.rmtree(path)


def install_pinned(data, git, name):
    """One of SSC's own checkouts at the commit dependencies.json pins.

    A missing one is fetched and put in place. One at the pin stays. One at a
    commit SSC shipped earlier (the manifest's "replaces") that SSC made and
    nobody changed is replaced: the pinned commit is fetched next to it and
    checked, and the replacement is returned for the configuration
    transaction to swap in, so a failed run or an interruption puts the old
    one back without the network (issue #76). Anything else is the user's:
    it is refused and left exactly as it is.
    """
    pin = CHECKOUTS[name]
    destination, staged, previous = checkout_paths(data, name)
    if not os.path.lexists(destination):
        stage_checkout(git, name, pin["source"], pin["commit"], staged)
        staged.rename(destination)
        return None
    if not destination.is_symlink() and destination.is_dir():
        head = subprocess.run([git, "-C", destination, "rev-parse", "HEAD"], capture_output=True, text=True)
        if head.returncode == 0 and head.stdout.strip() == pin["commit"]:
            return None
    before = dependencies.checkout_head(destination)
    problem = "it is not at a commit SSC shipped" if before not in pin["replaces"] else \
        checkout_problem(destination, git, name, pin["source"], before)
    if problem:
        raise ValueError(f"SSC cannot update its copy of {name} in {destination}: {problem}. Your shell "
                         "configuration was not changed and that folder was left as it is. To let SSC download "
                         "the version it needs, move the folder somewhere else, then run the installer again.")
    stage_checkout(git, name, pin["source"], pin["commit"], staged)
    return {"name": name, "path": str(destination), "staged": str(staged), "previous": str(previous),
            "before": before, "after": pin["commit"], "source": pin["source"], "git": git}


def settle_checkouts(data):
    """Under the lock, with no pending journal: copies left by a run that
    stopped before or after its transaction. A staged copy was never
    swapped in, so it goes. A kept copy is from a committed replacement
    (or an older installer's recover cleared the journal): it goes, or goes
    back where the checkout is missing."""
    for name in CHECKOUT_ENTRY:
        destination, staged, previous = checkout_paths(data, name)
        discard(staged)
        if os.path.lexists(previous):
            if os.path.lexists(destination):
                discard(previous)
            else:
                previous.rename(destination)


def checkout_problem(folder, git, name, source, commit):
    """Why folder is not SSC's own, unchanged checkout of source at commit, or
    None. SSC fetches a single commit into an empty repository and detaches
    HEAD at it: no branch, tag, stash or remote, and FETCH_HEAD names that
    commit and source. Files the project regenerates (REGENERATED) may be
    there; any other change, also an ignored or untracked file, is the user's."""
    if folder.is_symlink() or not folder.is_dir() or dependencies.checkout_head(folder) != commit:
        return "it is not at a commit SSC shipped"
    try:
        fetched = (folder / ".git" / "FETCH_HEAD").read_text(encoding="utf-8").splitlines()
    except (OSError, ValueError):
        fetched = []
    prefix = f"{commit}\t\t'{commit}' of "
    if not fetched or not fetched[0].startswith(prefix) or \
            fetched[0][len(prefix):].rstrip("/") not in (source, source.removesuffix(".git")):
        return "SSC did not download it"
    base = [git, "-c", "core.fsmonitor=false", "--no-optional-locks", "-C", str(folder)]
    refs = subprocess.run([*base, "for-each-ref", "--format=%(refname)"], capture_output=True, text=True)
    remotes = subprocess.run([*base, "config", "--get-regexp", r"^remote\."], capture_output=True, text=True)
    if refs.returncode or refs.stdout.strip() or remotes.stdout.strip():
        return "it has branches, tags or remotes of its own"
    status = subprocess.run([*base, "status", "--porcelain=v1", "-z", "--ignored=matching", "--untracked-files=all"],
                            capture_output=True)
    if status.returncode:
        return "Git cannot read it"
    entries = [entry.decode("utf-8", "replace") for entry in status.stdout.split(b"\0") if entry]
    changed = [entry[3:] for entry in entries
               if not (entry.startswith("!! ") and entry[3:].startswith(REGENERATED.get(name, ())))]
    if changed:
        return f"it has changes ({', '.join(changed[:3])}{', ...' if len(changed) > 3 else ''})"
    return None


def stage_checkout(git, name, source, commit, staged):
    """Fetch commit into staged (next to the checkout, on the same file
    system) and check it: HEAD at commit, and the file config/zshrc reads is
    there and Zsh reads it without a syntax error. Removes staged on failure."""
    discard(staged)  # Left by an earlier run that stopped while staging.
    try:
        subprocess.run([git, "init", "-q", staged], check=True)
        # Quiet: a few MB in seconds; Git's own errors still show.
        print(f"Downloading {name}...", flush=True)
        subprocess.run([git, "-C", staged, "fetch", "--quiet", "--depth=1", source, commit], check=True)
        subprocess.run([git, "-C", staged, "checkout", "-q", "--detach", "FETCH_HEAD"], check=True)
        if dependencies.checkout_head(staged) != commit:
            raise ValueError(f"The download of {name} is not at commit {commit}.")
        entry = staged / CHECKOUT_ENTRY[name]
        if entry.is_symlink() or not entry.is_file():
            raise ValueError(f"The download of {name} has no {CHECKOUT_ENTRY[name]}.")
        if dependencies.zsh_parses(platform.system() == "Darwin", entry) is False:
            raise ValueError(f"Zsh cannot read {CHECKOUT_ENTRY[name]} from the download of {name}.")
    except BaseException:
        discard(staged)
        raise


def swap_checkout(replacement):
    """In the transaction, after the journal names it: check again that the
    checkout is still SSC's and unchanged, keep it as previous and move the
    staged replacement into its place. Two renames on one file system."""
    destination, staged, previous = (Path(replacement[key]) for key in ("path", "staged", "previous"))
    problem = checkout_problem(destination, replacement["git"], replacement["name"], replacement["source"],
                               replacement["before"])
    if problem or dependencies.checkout_head(staged) != replacement["after"] or os.path.lexists(previous):
        raise ValueError(f"{replacement['name']} changed during installation ({problem or 'staged copy'}).")
    destination.rename(previous)
    staged.rename(destination)


def record_get_installs(data, installed, mac):
    """Record what get.sh installed before this installer ran (it installs each
    only when it was missing)."""
    if "homebrew" in installed and mac:
        cleanup.record(data, "homebrew", ["homebrew"])
    if "command-line-tools" in installed and mac:
        cleanup.record(data, "command-line-tools", ["command-line-tools"])
    if "python-apt" in installed and not mac:
        cleanup.record(data, "apt", ["python3"])
    if "python-brew" in installed and mac:
        # Homebrew's python3 is an alias of the current python@3.x formula.
        result = cleanup.run([NATIVE_BREW, "info", "--json=v2", "python3"])
        try:
            name = json.loads(result.stdout)["formulae"][0]["full_name"]
        except (AttributeError, ValueError, KeyError, IndexError, TypeError):
            return
        cleanup.record(data, "brew-formula", [name])


def digest(content):
    return hashlib.sha256(content).hexdigest()


def snapshot(path):
    if path.is_symlink() or (path.exists() and not path.is_file()):
        raise ValueError(f"Expected a regular file or an absent path: {path}")
    if path.exists():
        return path.read_bytes(), stat.S_IMODE(path.stat().st_mode)
    return None


def write(path, value):
    if value is None:
        path.unlink(missing_ok=True)
        return
    content, mode = value
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary = tempfile.mkstemp(dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as output:
            output.write(content)
            os.fchmod(output.fileno(), mode)
        os.replace(temporary, path)
    finally:
        Path(temporary).unlink(missing_ok=True)


@contextmanager
def lock(data, dry_run):
    if dry_run:
        yield
        return
    data.mkdir(parents=True, exist_ok=True, mode=0o700)
    with (data / ".lock").open("a") as handle:
        fcntl.flock(handle, fcntl.LOCK_EX)
        yield


# The installer copy SSC keeps next to its state, so ssc-restore and ssc update
# with options work without a network (#48, SSC-A03). get.sh runs the verified
# copy where it unpacked it, in SSC's data folder, with --keep-installer; the
# swap happens under the lock. The version file always names the kept copy.
KEPT, PREVIOUS, VERSION_MARK = "installer", "installer.previous", ".ssc-version"
# In the new copy: state.json's SHA-256 (or "none") when it took over. A state
# that differs since was written by that copy, which must then stay.
STATE_MARK = ".ssc-state-before"


def state_fingerprint(data):
    state = snapshot(data / "state.json")
    return digest(state[0]) if state else "none"


def discard_copy(data, path):
    """Removes an installer copy: renamed first, so a stop leaves no half copy."""
    if path.is_symlink():
        path.unlink()
        return
    if not path.exists():
        return
    trash = Path(tempfile.mkdtemp(prefix="installer.discard-", dir=data))
    os.rename(path, trash)  # Over the new empty folder, in one step.
    shutil.rmtree(trash)


def copy_version(path):
    try:
        return (path / VERSION_MARK).read_text(encoding="utf-8").strip()
    except OSError:
        return None


def settle_installer(data):
    """Finishes a swap that a stop interrupted. Between its two renames only
    the previous copy is there: it comes back. After them the new copy stays
    if the version file already names it (written just before the previous
    copy goes), or if it already wrote the configuration state: its recovery
    journal waits, or state.json changed since it took over (stopped after
    its transaction, before the version file). The state and the copy that
    can read and restore it then agree, and the version file names it.
    Otherwise the previous copy, which matches the unchanged state, comes back."""
    kept, previous = data / KEPT, data / PREVIOUS
    for trash in data.glob("installer.discard-*"):
        if trash.is_dir() and not trash.is_symlink():
            shutil.rmtree(trash)
    if not previous.is_dir() or previous.is_symlink():
        return
    if not (kept.exists() or kept.is_symlink()):
        os.rename(previous, kept)
        return
    version = snapshot(data / "version")
    named = bool(version) and copy_version(kept) == version[0].decode("utf-8", "replace").strip()
    try:
        before = (kept / STATE_MARK).read_text(encoding="utf-8").strip()
    except OSError:
        before = None  # A copy from before this mark: the version file decides.
    wrote = before is not None and ((data / "write-in-progress").exists() or state_fingerprint(data) != before)
    if named or wrote:
        discard_copy(data, previous)
        new = copy_version(kept)
        if wrote and not named and new and (data / "state.json").exists() and not (data / "write-in-progress").exists():
            write(data / "version", ((new + "\n").encode(), 0o644))
    else:
        discard_copy(data, kept)
        os.rename(previous, kept)


def move_root(path):
    """This installer's files moved: later reads and imports use the new place."""
    global ROOT
    old, ROOT = str(ROOT), path.resolve()
    sys.path[:] = [str(ROOT) if entry == old else entry for entry in sys.path]


@contextmanager
def keep_installer(data, args):
    """Makes this verified copy the kept installer for the run. The previous
    copy stays in installer.previous until the run succeeds; if it fails or
    stops, the previous copy comes back. On success the version file names
    the new copy (not after restore), and only then the previous copy goes."""
    kept, previous, version = data / KEPT, data / PREVIOUS, args.keep_installer
    if not ROOT.is_relative_to(data.resolve()) or ROOT in (kept.resolve(), previous.resolve()):
        raise ValueError("--keep-installer is for the copy get.sh unpacks in SSC's data folder.")
    settle_installer(data)
    (ROOT / VERSION_MARK).write_text(version + "\n", encoding="utf-8")
    (ROOT / STATE_MARK).write_text(state_fingerprint(data) + "\n", encoding="utf-8")
    if kept.exists() or kept.is_symlink():
        os.rename(kept, previous)
    try:
        os.rename(ROOT, kept)
    except OSError:
        if previous.exists() and not kept.exists():
            os.rename(previous, kept)
        raise
    move_root(kept)
    succeeded = False
    try:
        yield
        succeeded = True
    except SystemExit as error:
        succeeded = error.code in (0, None)
        raise
    finally:
        try:
            if succeeded:
                if args.command not in ("restore", "uninstall"):  # Restore removed it.
                    write(data / "version", ((version + "\n").encode(), 0o644))
                discard_copy(data, previous)
            elif previous.exists():
                discard_copy(data, kept)
                os.rename(previous, kept)
        except OSError as error:
            print(f"SSC could not finish keeping its installer copy ({error}). "
                  "The next run of the SSC installer finishes it.", file=sys.stderr)


BACKUPS = "SSC Backups"
SETTINGS = ("state.json", "terminal-fonts.json", "iterm2-profile.json", "tips-off", "status-off", "logo-color-off",
            powershell_setup.RECORD, vscode_font.RECORD)


def save_recovery_copy(home, originals, data, reason):
    """Back up every managed file and the SSC settings before a change.

    Each backup gets its own folder, named after the time and the reason, so
    older backups are never overwritten and the folders sort by date.
    """
    folder = home / BACKUPS
    if folder.is_symlink():
        raise ValueError(f"{BACKUPS} must be a local directory, not a symlink.")
    folder.mkdir(mode=0o700, exist_ok=True)
    stamp = time.strftime("%Y-%m-%d_%H-%M-%S")
    for attempt in range(1, 100):
        backup = folder / (f"{stamp}_{reason}" + (f"-{attempt}" if attempt > 1 else ""))
        try:
            backup.mkdir(mode=0o700)
            break
        except FileExistsError:
            continue
    else:
        raise ValueError(f"Could not create a new backup folder in {folder}.")
    inventory = {}
    for target, original in originals.items():
        inventory[target] = None if original is None else {"mode": f"{original[1]:04o}"}
        if original is not None:
            write(backup / "home" / target, (original[0], 0o600))
    for name in SETTINGS:
        setting = snapshot(data / name)
        if setting is not None:
            write(backup / "ssc-data" / name, (setting[0], 0o600))
    write(backup / "backup.json", (json.dumps(inventory, indent=2).encode() + b"\n", 0o600))
    write(backup / "README.txt", (f"""Sexy Shell Config backup
Created {time.strftime("%Y-%m-%d %H:%M:%S")}, {reason.replace("-", " ")}.

home/        Your shell configuration files as they were, for example .zshrc.
             They start with a dot: in Finder press Cmd+Shift+. to show them.
ssc-data/    The SSC settings that belong to these files.
backup.json  Which files existed and their permissions.

To go back to this configuration by hand, copy the files in home/ into your
home folder and the files in ssc-data/ into:
  {data}

To remove SSC and restore your shell from before the first SSC installation,
{restore_instructions(data)}
Homebrew or APT packages, fonts and apps that SSC installed stay installed.
""".encode(), 0o600))
    print(f"Backup of your current configuration: {backup}", flush=True)
    return backup


def kept_installer(data):
    """Whether this is the installer copy get.sh keeps, which ssc-restore runs."""
    return ROOT == (data / "installer").resolve()


WSL_FIRST_RUN_STATE = Path("/var/lib/sexy-shell-config/wsl-first-run")


def wsl_original_shell(state=WSL_FIRST_RUN_STATE, uid=None, shell=None):
    """The login shell this account had before the Windows installer made Zsh
    its login shell in its first run of this WSL distribution
    (wsl/first-run.sh keeps it), while Zsh still is; else None. A shell
    chosen since then is the user's own and is never touched."""
    try:
        lines = state.read_text().splitlines()
    except OSError:
        return None
    values = dict(line.split("=", 1) for line in lines[1:] if "=" in line)
    uid = os.getuid() if uid is None else uid
    if values.get("account") != str(uid):
        return None
    decision = values.get("login-shell", "").split()
    if shell is None:
        try:
            import pwd
            shell = pwd.getpwuid(uid).pw_shell
        except (ImportError, KeyError):
            return None
    if len(decision) != 3 or decision[0] != "changed" or decision[2] != shell:
        return None
    return decision[1]


def wsl_login_shell_note(state=WSL_FIRST_RUN_STATE, uid=None, shell=None):
    """After a restore inside Linux without a terminal to ask in: how to go back."""
    original = wsl_original_shell(state, uid, shell)
    if not original:
        return None
    return (f"Your login shell is still Zsh, which the Windows installer set when it created this account. "
            f"To go back: chsh -s {shlex.quote(original)}")


ZSH_NEW_USER = ("Without a configuration, Zsh offers its own first-time setup when it starts "
                "(zsh-newuser-install): press q to leave it for now, or 0 for an empty ~/.zshrc.")


def offer_wsl_login_shell(original, interactive, from_windows, ask=None, run=subprocess.run):
    """After a restore inside Linux (#93), when Zsh is still the login shell the
    Windows installer set: offer ORIGINAL back. chsh asks for the account's own
    password; nothing is elevated. Run by get.ps1 (from_windows), the Windows
    installer asks instead, as root. Returns the lines to print and the login
    shell new terminals start: 'original', 'zsh' or 'unchanged'."""
    command = f"chsh -s {shlex.quote(original)}"
    if from_windows:
        return [], "unchanged"
    if not interactive:
        return [f"Your login shell is still Zsh, which the Windows installer set when it created this account. "
                f"To go back: {command}", ZSH_NEW_USER], "zsh"
    print(f"Your login shell is Zsh, which the Windows installer set when it created this account; before, it was {original}.")
    answer = (ask or ask_choice)(f"Set {original} back as your login shell? [Y/n]: ", ["y", "n"])
    if answer == "y":
        try:
            done = run(["chsh", "-s", original]).returncode == 0
        except OSError:
            done = False
        if done:
            return [f"Your login shell is {original} again. New terminal windows start it."], "original"
        return [f"The login shell was not changed. To do it yourself: {command}", ZSH_NEW_USER], "zsh"
    return [f"Zsh stays your login shell. To use {original} again later: {command}", ZSH_NEW_USER], "zsh"


def remove_windows_profile(environ=os.environ, run=subprocess.run, which=shutil.which):
    """After SSC is restored inside a WSL distribution by hand (#107): its
    Windows Terminal profile goes too, through the Windows installer's own
    scoped restore (config/default-shell.sh restore-profile), which removes
    only this distribution's profile. get.ps1, which runs a restore itself
    (SSC_RESULT), does that on its side. Returns whether it ran."""
    if not environ.get("WSL_DISTRO_NAME") or environ.get("SSC_RESULT"):
        return False
    script = ROOT / "config" / "default-shell.sh"
    if not which("powershell.exe") or not script.is_file():
        print("If Windows Terminal still lists SSC's profile for this distribution, remove it in "
              "native SSC PowerShell with ssc restore, or in Windows Terminal's settings.")
        return False
    try:
        run(["/bin/sh", str(script), "restore-profile"])
    except OSError as error:
        print(f"SSC's Windows Terminal profile for this distribution was not removed ({error}).")
        return False
    return True


def restore_instructions(data):
    script = shlex.quote(str(ROOT / "install.sh"))
    if kept_installer(data):
        return (f"type ssc-restore (or ssc restore) in a terminal. If the shell does not start, run:\n"
                f"  {script} restore")
    return f"run:\n  {script} restore"


def read_manifest(manifest):
    if manifest is None:
        return {}
    previous = json.loads(manifest[0])
    # Older releases managed fewer files. Files they did not know are treated
    # like files that are new to this installation.
    if not isinstance(previous, dict) or not previous or not set(previous) <= set(FILES) or not all(
        isinstance(entry, dict)
        and type(entry.get("original")) is bool
        and isinstance(entry.get("sha256"), str)
        and len(entry["sha256"]) == 64
        for entry in previous.values()
    ):
        raise ValueError("Managed file manifest does not match this installer.")
    return previous


def fingerprint(value):
    return None if value is None else [digest(value[0]), value[1]]


def transaction_record(backup, changes, profiles, checkouts=()):
    entries = []
    for path, before, after in changes:
        entries.append({
            "path": str(path),
            "before": None if before is None else [base64.b64encode(before[0]).decode("ascii"), before[1]],
            "after": fingerprint(after),
        })
    keys = ("name", "path", "staged", "previous", "before", "after")
    return json.dumps({"backup": str(backup), "entries": entries, "profiles": profiles,
                       "checkouts": [{key: replacement[key] for key in keys} for replacement in checkouts]}).encode()


def recover_checkouts(entries, allowed_paths, dry_run):
    """Put back each checkout the journal says was being replaced, using only
    the renamed folders: no network and no Git. Returns what needs review."""
    conflicts = []
    for entry in reversed(entries):
        path, staged, previous = (Path(entry[key]) for key in ("path", "staged", "previous"))
        if entry["name"] not in CHECKOUT_ENTRY or (path, staged, previous) != checkout_paths(
                path.parent, entry["name"]) or not {path, staged, previous} <= allowed_paths or \
                not all(dependencies.COMMIT.fullmatch(str(entry[key])) for key in ("before", "after")):
            raise ValueError("The recovery journal contains an unexpected path.")
        head = dependencies.checkout_head
        if not os.path.lexists(previous) and head(path) == entry["before"]:
            action = None  # Not swapped yet: only the staged copy goes.
        elif os.path.lexists(previous) and head(previous) == entry["before"] and (
                not os.path.lexists(path) or head(path) == entry["after"]):
            action = "swap"
        else:
            conflicts.append(str(path))
            continue
        if dry_run:
            if action:
                print(f"Would put back {entry['name']} at {entry['before'][:12]}")
            continue
        discard(staged)
        if action:
            if os.path.lexists(path):
                path.rename(staged)  # The copy this run downloaded.
            previous.rename(path)
            discard(staged)
    return conflicts


def recover_transaction(record, pending, allowed_paths, dry_run):
    repairs = []
    conflicts = []
    for entry in reversed(record["entries"]):
        path = Path(entry["path"])
        if path not in allowed_paths:
            raise ValueError("The recovery journal contains an unexpected path.")
        before = entry["before"]
        original = (base64.b64decode(before[0], validate=True), before[1]) if before is not None else None
        current = snapshot(path)
        if current == original:
            continue
        if fingerprint(current) != entry["after"]:
            conflicts.append(str(path))
            continue
        repairs.append((path, original))
    if dry_run:
        for path, original in repairs:
            print(f"Would {'restore' if original else 'remove'} {path}")
        for profile, _, _ in record.get("profiles", []):
            print(f"Would check and restore the Terminal font in {profile!r}.")
        conflicts += recover_checkouts(record.get("checkouts", []), allowed_paths, True)
        if conflicts:
            print("Needs manual review:", ", ".join(conflicts))
        return
    for path, original in repairs:
        write(path, original)
    if record.get("profiles"):
        from terminal_setup import set_profile_font, terminal_font

        for profile, before, after in reversed(record["profiles"]):
            current = terminal_font("get", profile)
            if current == after:
                set_profile_font(profile, before)
            elif current != before:
                conflicts.append(f"Terminal profile {profile!r}")
    conflicts += recover_checkouts(record.get("checkouts", []), allowed_paths, False)
    if conflicts:
        raise ValueError(f"Changed after interruption: {', '.join(conflicts)}. Review {record['backup']}.")
    write(pending, None)
    print("The configuration changes were rolled back; your shell is as before. You can run the installer again.")


@contextmanager
def finish_rollback():
    signals = (signal.SIGINT, signal.SIGHUP, signal.SIGTERM)
    handlers = {sig: signal.signal(sig, signal.SIG_IGN) for sig in signals}
    try:
        yield
    finally:
        for sig, handler in handlers.items():
            signal.signal(sig, handler)


def styled():
    return sys.stdout.isatty() and os.environ.get("TERM") != "dumb" and "NO_COLOR" not in os.environ


def heading(text, hint=""):
    """A step heading in get.sh's look: pink, with an optional dim explanation,
    on its own line when both do not fit the window."""
    gap = "  " if len(text) + 2 + len(hint) < shutil.get_terminal_size((80, 24)).columns else "\n"
    if styled():
        print(f"\n\033[1;38;5;163m{text}\033[0m" + (f"{gap}\033[38;5;243m{hint}\033[0m" if hint else ""), flush=True)
    else:
        print(f"\n{text}" + (f"{gap}{hint}" if hint else ""), flush=True)


def style_cleanup(lines, on):
    """cleanup.render's lines in the roles of docs/COLORS.md (#109): the removal
    commands as commands, the explanations around them as secondary text."""
    if not on:
        return list(lines)
    command, secondary, reset = "\033[1;38;5;30m", "\033[38;5;243m", "\033[0m"
    out, commands = [], False
    for line in lines:
        if not line:
            commands = False
        elif commands and line.startswith("  "):
            line = f"  {command}{line[2:]}{reset}"
        elif line.startswith(("These remove only", "Left out of", "Packages that versions")):
            line = f"{secondary}{line}{reset}"
        if line.endswith("run what you want of:"):
            commands = True
        out.append(line)
    return out


def cancel_hint(stage):
    heading(stage, "Ctrl+C to cancel and roll back configuration changes.")


def orchestrated(environ=None):
    """Whether get.ps1 runs this installer for a WSL distribution and shows
    the next steps itself, in one summary for every environment (#108)."""
    environ = os.environ if environ is None else environ
    return bool(environ.get("SSC_RESULT"))


def show_next_step(purpose="to start using SSC", window="Or open a new terminal window that starts Zsh."):
    # The installer cannot change the running shell, and on Linux a new window may
    # still start Bash, so the command comes first.
    # The same command color as get.sh, readable on light and dark backgrounds.
    bold, command, reset = ("\033[1m", "\033[1;38;5;30m", "\033[0m") if styled() else ("", "", "")
    heading("Next step")
    print(f"{bold}Run this command {purpose}:{reset}")
    print(f"  {command}exec zsh -l{reset}")
    print(window)


def choose_action():
    print("Sexy Shell Config is already installed.")
    print("  1) Update the installed configuration")
    print("  2) Restore your original shell configuration")
    print("  X) Cancel")
    print("Type 1 or 2 and press Enter. Press Ctrl+C to exit, or Enter alone to cancel.")
    try:
        choice = input("Your choice [1/2]: ").strip()
    except (EOFError, KeyboardInterrupt):
        return None
    return {"1": "update", "2": "restore"}.get(choice)


def choose_nano():
    print("Nano is a terminal text editor so simple even your grandma can quit it.")
    print("Yes uses Nano in your shell, Git and sudoedit.\nNo keeps your current editor preferences.")
    print("If you're unsure, press Enter.")
    while True:
        try:
            answer = input(
                "Use Nano as your default terminal editor? [Y/n] (X or Ctrl+C to cancel): "
            ).strip().lower()
        except (EOFError, KeyboardInterrupt):
            return None
        if answer == "x":
            return None
        if answer in ("", "y", "yes", "n", "no"):
            return answer in ("", "y", "yes")
        print("Enter Y or N.")


def choose_powershell():
    print("PowerShell 7 is installed. SSC can set it up too: the same prompt, shortcuts and")
    print("system overview, loaded from PowerShell's own profile. Zsh stays your shell.")
    while True:
        try:
            answer = input("Set up PowerShell 7 as well? [y/N] (X or Ctrl+C to cancel): ").strip().lower()
        except (EOFError, KeyboardInterrupt):
            return None
        if answer == "x":
            return None
        if answer in ("", "y", "yes", "n", "no"):
            return answer in ("y", "yes")
        print("Enter Y or N.")


def show_powershell(plan, data, command, suggest):
    """What happened to PowerShell 7, after the shell configuration."""
    changed = any(path != data / powershell_setup.RECORD for path, _, _ in plan.changes)
    if plan.enabled:
        heading("PowerShell 7")
        local = data / powershell_setup.FOLDER / "profile.local.ps1"
        if plan.loads:
            print("SSC loads in new PowerShell 7 (pwsh) windows. Your own PowerShell settings go in\n"
                  f"  {local}")
        else:
            print("SSC's files for PowerShell 7 are in place, but PowerShell 7 does not load them yet:")
    elif changed or plan.notes:
        heading("PowerShell 7")
        if plan.leftover:
            print("SSC's PowerShell 7 setup is not completely removed; SSC keeps a note of it and tries again "
                  "next time.")
        elif changed:
            print("SSC's PowerShell 7 setup was removed." if command == "uninstall" else
                  "SSC no longer loads in PowerShell 7. Turn it on again with: ssc update --powershell")
    elif suggest:
        print("\nPowerShell 7 is installed too. To set up SSC there as well, type: ssc update --powershell")
    for note in plan.notes:
        print(note)


def shortcut_rows(mac, source="zshrc"):
    """SSC's aliases with their descriptions, read from the inline comments of a config
    file: `_ssc_alias NAME=VALUE  # Description` (or a plain alias, as for ls and cd)."""
    rows = []
    platform_tag = "macOS" if mac else "Linux"
    config = ROOT / "config" / source
    for line in config.read_text(encoding="utf-8").splitlines():
        match = re.match(r"^\s*(?:.*?\|\|\s*)?(?:_ssc_)?alias\s+(.+)$", line)
        if not match:
            continue
        definition, _, description = match[1].rpartition(" # ")
        if not description.strip():
            raise ValueError(f"Missing description for alias in {config}: {match[1]}")
        tag, _, text = description.partition(": ")
        if tag in ("macOS", "Linux"):
            if tag != platform_tag:
                continue
            description = text
        parts = shlex.split(definition)
        name, command = parts[-1].split("=", 1)
        if parts[0] == "-s":
            extensions = name.removeprefix("{").removesuffix("}").split(",")
            rows.extend((f".{extension}", description, command) for extension in extensions)
        else:
            rows.append((name, description, command))
    return sorted(rows)


def extras_conflicts(mac):
    """Extras aliases whose name the main configuration uses for another command."""
    main = {name: command for name, _, command in shortcut_rows(mac)}
    return sorted(name for name, _, command in shortcut_rows(mac, "extras.zsh")
                  if name in main and main[name] != command)


def show_welcome(restore):
    """The first commands to try, from the same code as `tips`, so they match
    what the new shell has. tips and aliases keep the full tables. Only SSC's
    part of ~/.zshrc runs for it: it returns before plugins and ~/.zshrc.local,
    which the names are checked against as text, as for the startup tip."""
    print()
    zsh = shutil.which("zsh")
    script = ('_ssc_welcome_only=1; source "${ZDOTDIR:-$HOME}/.zshrc" >/dev/null 2>&1 </dev/null; '
              '(( $+functions[_ssc_tips_welcome] )) || exit 1; '
              '_ssc_tips_welcome ' + shlex.quote(restore))
    sys.stdout.flush()
    try:
        failed = not zsh or subprocess.run([zsh, "-c", script], stdin=subprocess.DEVNULL, timeout=20).returncode
    except subprocess.TimeoutExpired:
        failed = True
    if failed:
        # Without the new shell's list, still say how to get help and how to go back.
        print("Type tips in a new terminal window to see your aliases, keyboard shortcuts and more.")
        print(f"To restore your original shell configuration, run: {restore}")


# Aliases from the configuration before SSC (issue #10). The file is written
# once, never changed by SSC again, and loaded after SSC's shortcuts and plugins
# and before ~/.zshrc.local.
IMPORTED = ".ssc-imported-aliases.zsh"
ALIAS_STATES = ("imported", "declined", "none", "later", "existing")


def ssc_names(mac, data):
    """The names SSC's configuration and its Oh My Zsh plugins use, each with the
    alias values it can have (None for a function). Read, never run."""
    zshrc = (ROOT / "config" / "zshrc").read_text(encoding="utf-8")
    names = {}
    plugins = re.search(r"^plugins=\((.*)\)$", zshrc, re.M)[1].split() + (["macos"] if mac else [])
    omz = data / "oh-my-zsh"
    for file in sorted((omz / "lib").glob("*.zsh")) + [omz / "plugins" / name / f"{name}.plugin.zsh"
                                                        for name in plugins]:
        try:
            text = file.read_bytes()
        except OSError:
            continue
        for name, (value, _) in alias_import.parse(text)[0].items():
            names.setdefault(name, set()).add(value)
    for name, _, command in shortcut_rows(mac) + shortcut_rows(mac, "extras.zsh"):
        if not name.startswith("."):
            names.setdefault(name, set()).add(command)
    for name in re.findall(r"^_ssc_want function (\S+) ", zshrc, re.M):
        names.setdefault(name, set()).add(None)
    return names


def local_alias_names(home):
    """Names ~/.zshrc.local defines or mentions as aliases. It wins anyway."""
    local = home / ".zshrc.local"
    if not local.is_file():
        return set()
    try:
        found, skipped = alias_import.parse(local.read_bytes())
    except OSError:
        return set()
    return set(found) | {name for _, name, _ in skipped if name}


def listing(names, limit=8):
    names = sorted(names)
    return ", ".join(names[:limit]) + (f" and {len(names) - limit} more" if len(names) > limit else "")


def plural(count, word, words=None):
    return f"{count} {word if count == 1 else words or word + 's'}"


def taken_by_you(name, home):
    """Whether ~/.zshrc.local or the import file may define or turn off NAME
    (as in the startup tip in config/zshrc): only read, never run."""
    word = re.compile(r"(?:^|[^\w.-])" + re.escape(name) + r"(?:$|[^\w.-])")
    definition = re.compile(r"\s*" + re.escape(name) + r"\s*\(")
    for file in (home / ".zshrc.local", home / IMPORTED):
        try:
            text = file.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for line in text.splitlines():
            if definition.match(line) or (re.search(r"alias|function|ssc_skip_shortcuts", line)
                                           and word.search(line)):
                return True
    return False


def import_command(data, home):
    """The command that imports the aliases later. SSC's own commands only where
    no other program and nothing in your configuration has their name (#11)."""
    if kept_installer(data):
        for name, command in (("ssc-update", "ssc-update"), ("ssc", "ssc update"),
                              ("sexy-shell-config", "sexy-shell-config update")):
            if not shutil.which(name) and not taken_by_you(name, home):
                return f"{command} --import-aliases"
    return shlex.join([str(ROOT / "install.sh"), "update", "--import-aliases"])


def recommended_setup(environ=None):
    """Whether get.ps1's Recommended setup (#115) runs this installer: routine
    questions take their default. Only get.sh passes it on, from get.ps1."""
    return (os.environ if environ is None else environ).get("SSC_SETUP_MODE") == "recommended"


def ask_choice(prompt, choices):
    """One of CHOICES (the first is the default) for the answer, or None to cancel."""
    while True:
        try:
            answer = input(prompt).strip().lower()
        except (EOFError, KeyboardInterrupt):
            return None
        if answer == "x":
            return None
        if answer in ("", "yes") or answer in choices or answer == "no" and "n" in choices:
            return choices[0] if answer in ("", "yes") else answer[0]
        print(f"Enter {', '.join(c.upper() for c in choices[:-1])} or {choices[-1].upper()}.")


def import_file(label, found, skipped, off, local, data, home):
    """The import file: the aliases, safely quoted, with what was left out."""
    original = data / "original" / "zshrc"
    shown = "~/" + str(original.relative_to(home)) if original.is_relative_to(home) else str(original)
    # Paths and names go into comments: no line breaks or other control characters.
    def printable(text):
        return "".join(c if c.isprintable() else "?" for c in text)
    shown = printable(shown)
    lines = [
        f"# Your aliases from before Sexy Shell Config, imported from {label} on {time.strftime('%Y-%m-%d')}.",
        "# SSC loads this file after its own shortcuts and plugins, so these aliases win",
        "# over them; ~/.zshrc.local loads after this file and wins over both.",
        "# SSC never changes this file again: edit it, or delete it to stop using them.",
        f"# Your original configuration: {shown} and the backups in ~/SSC Backups.",
        "",
    ]
    active = [alias_import.definition(name, value) for name, (value, _) in found.items()
              if name not in off and name not in local]
    lines += active or ["# (none)"]
    if any(name in local for name in found):
        lines += ["", "# Also in ~/.zshrc.local, which wins over this file:"]
        lines += ["# " + alias_import.definition(name, value) for name, (value, _) in found.items() if name in local]
    if any(name in off and name not in local for name in found):
        lines += ["", "# SSC's version of these names is used. To use yours instead, remove the #:"]
        lines += ["# " + alias_import.definition(name, value) for name, (value, _) in found.items()
                  if name in off and name not in local]
    if skipped:
        lines += ["", f"# Not imported from {label} (copy them into ~/.zshrc.local yourself if you need them):"]
        lines += [f"#   line {line}: {printable(name or 'an alias')} ({alias_import.describe(reason)})"
                  for line, name, reason in skipped]
    text = "\n".join(lines) + "\n"
    # Nothing but comments and alias definitions, whatever the paths and names.
    if not all(not line or line.startswith(("#", "\\builtin alias -- ")) for line in text.split("\n")):
        raise ValueError("The import file would contain more than comments and aliases.")
    return text.encode()


def plan_alias_import(home, data, previous, originals, choice, interactive, dry_run, mac):
    """Decide on importing the aliases from the configuration before SSC.

    Returns (change, state, note): the import file to write (or None), the
    manifest entry and a line to show at the end. Asks only on a first
    interactive installation that found aliases; otherwise the choice made
    before, --import-aliases or --no-import-aliases decides, and a
    noninteractive run imports nothing without that option.
    """
    state = previous.get(".zshrc", {}).get("aliases")
    if choice is None and state is not None:
        return None, state, None
    path = home / IMPORTED
    if path.exists() or path.is_symlink():
        info = path.lstat()
        safe = stat.S_ISREG(info.st_mode) and info.st_uid == os.geteuid() and not info.st_mode & 0o022
        note = (f"{path} already exists. SSC leaves it as it is and loads it." if safe else
                f"{path} already exists. SSC leaves it as it is, but does not load it: only a plain file "
                "that is yours and that nobody else can change is loaded.")
        note = note if choice or not previous else None
        return None, state or {"status": "existing"}, note
    if not previous:
        before = originals.get(".zshrc")
        label, source = "~/.zshrc", before[0] if before else None
    else:
        original = data / "original" / "zshrc"
        before = snapshot(original) if previous.get(".zshrc", {}).get("original") else None
        label, source = "your .zshrc from before SSC", before[0] if before else None
    found, skipped = alias_import.parse(source) if source else ({}, [])
    if not found:
        note = None
        if choice:
            note = "Your configuration from before SSC has no aliases that SSC can import."
        elif skipped and not previous:
            note = (f"{plural(len(skipped), 'alias definition')} in {label} could not be imported safely "
                    "(conditional, computed or unclear). Copy them into ~/.zshrc.local if you need them.")
        return None, {"status": "none"}, note
    if choice is False:
        return None, {"status": "declined"}, None
    names = ssc_names(mac, data)
    conflicts = {name for name, (value, _) in found.items() if name in names and value not in names[name]}
    local = local_alias_names(home) & set(found)
    keep = True
    if choice is None:
        if previous or not interactive or dry_run:
            if dry_run and not previous and interactive:
                print(f"Would ask whether to import {plural(len(found), 'alias', 'aliases')} from {label}.")
                return None, state, None
            count = len(found)
            note = (f"{plural(count, 'alias', 'aliases')} from your shell configuration before SSC "
                    f"{'is' if count == 1 else 'are'} not in use. To import {'it' if count == 1 else 'them'}, "
                    f"run: {import_command(data, home)}")
            return None, {"status": "later"}, note
        heading("Your aliases")
        print(f"{label[0].upper()}{label[1:]} has {plural(len(found), 'alias', 'aliases')} that SSC can keep "
              f"in ~/{IMPORTED}.")
        if conflicts - local:
            print(f"{plural(len(conflicts - local), 'name')} SSC or its plugins also use: "
                  f"{listing(conflicts - local)}.")
        if local:
            print(f"Already in ~/.zshrc.local, which wins: {listing(local)}.")
        if skipped:
            print(f"{plural(len(skipped), 'other alias definition')} cannot be imported safely "
                  "(conditional, computed or unclear); the file lists them by line.")
        print("Your aliases load after SSC's shortcuts and plugins. Nothing from your old configuration runs.")
        if recommended_setup():
            # Recommended setup (#115, chosen in get.ps1): the default, said once.
            print("Recommended setup: your aliases are imported, and yours win.")
            answer = "y"
        elif conflicts - local:
            print("Y imports them and yours win; S imports them, but SSC's version of the names above wins "
                  "(yours stay in the file, turned off); N imports nothing.")
            answer = ask_choice("Import your aliases? [Y/s/n] (X or Ctrl+C to cancel): ", ("y", "s", "n"))
        else:
            answer = ask_choice("Import your aliases? [Y/n] (X or Ctrl+C to cancel): ", ("y", "n"))
        if answer is None:
            raise KeyboardInterrupt
        if answer == "n":
            return None, {"status": "declined"}, None
        keep = answer == "y"
    if dry_run:
        print(f"Would import {plural(len(found), 'alias', 'aliases')} from {label} into {path}.")
        return None, state, None
    content = import_file(label, found, skipped, set() if keep else conflicts, local, data, home)
    used = len([name for name in found if name not in local and (keep or name not in conflicts)])
    note = f"Imported {plural(used, 'alias', 'aliases')} into {path}."
    if len(found) > used:
        rest = len(found) - used
        note += f" {plural(rest, 'other')} {'is' if rest == 1 else 'are'} in it, turned off, with the reason."
    return (path, None, (content, 0o600)), {"status": "imported", "sha256": digest(content)}, note


def plan_alias_removal(home, previous):
    """On restore: remove the import file only when it is exactly as SSC wrote it."""
    path = home / IMPORTED
    if not (path.exists() or path.is_symlink()):
        return None, None
    state = previous.get(".zshrc", {}).get("aliases") or {}
    if state.get("status") == "imported" and path.is_file() and not path.is_symlink():
        current = snapshot(path)
        if digest(current[0]) == state.get("sha256"):
            return (path, current, None), None
        return None, f"Kept {path}: you changed it. Your restored configuration does not load it."
    return None, None


def build_plan(home, previous, backups, command, allow_restore_edits=False, force_nano=True, extras=False):
    changes = []
    updated = {}
    originals = {}
    for target, source in FILES.items():
        path = home / target
        for parent in path.relative_to(home).parents:
            if (home / parent).is_symlink():
                raise ValueError(f"Refusing to write through a symlink: {parent}")
        before = snapshot(path)
        originals[target] = before
        backup = backups / source
        managed = previous.get(target)
        if managed:
            if not allow_restore_edits and (not before or digest(before[0]) != managed["sha256"]):
                raise ValueError(
                    f"You changed {home / target}, which SSC manages, so it was not replaced. "
                    "Move your changes to ~/.zshrc.local, which SSC never changes. To back up your edits "
                    f"and restore the shell from before SSC, run: {shlex.quote(str(ROOT / 'install.sh'))} restore --yes"
                )
        elif command == "uninstall":
            continue
        if command == "uninstall":
            after = snapshot(backup) if managed["original"] else None
            if managed["original"] and after is None:
                raise ValueError(f"Original backup missing for {target}.")
        else:
            content = (ROOT / "config" / source).read_bytes()
            if target == ".zshrc":
                for marker, enabled in ((b"_ssc_force_nano", force_nano), (b"_ssc_extras", extras)):
                    default = marker + (b"=yes\n" if marker == b"_ssc_force_nano" else b"=no\n")
                    if content.count(b"\n" + default) != 1:
                        raise ValueError("Cannot configure the settings in zshrc.")
                    content = content.replace(b"\n" + default,
                                              b"\n" + marker + (b"=yes\n" if enabled else b"=no\n"))
            after = (content, before[1] if before else 0o644)
            if not managed and before:
                changes.append((backup, snapshot(backup), before))
            updated[target] = {"sha256": digest(after[0]),
                               "original": managed["original"] if managed else bool(before)}
            if target == ".zshrc":
                updated[target]["force_nano"] = force_nano
                updated[target]["extras"] = extras
        if before != after:
            changes.append((path, before, after))
    return changes, updated, originals


def show_iterm2_status(status):
    from terminal_setup import ITERM2_PROFILE, inside_iterm2

    settings = "iTerm2 > Settings > Profiles"
    if status == "default":
        print(f"New iTerm2 windows use the {ITERM2_PROFILE!r} profile with MesloLGS NF.")
    elif status == "added":
        print(f"Added the {ITERM2_PROFILE!r} iTerm2 profile with MesloLGS NF. To use it for new windows, "
              f"open {settings}, select it, and choose Other Actions > Set as Default.")
    elif status == "restored":
        print("Removed the Sexy Shell Config iTerm2 profile and restored your default profile.")
    elif status == "manual":
        print(f"Removed the Sexy Shell Config iTerm2 profile. Choose your previous default in {settings} "
              "> Other Actions > Set as Default.")
    if status in ("default", "added") and inside_iterm2() and not os.environ.get("TMUX") \
            and sys.stdout.isatty():
        # iTerm2's escape sequence for switching the current session's profile,
        # so the icons appear right away. Give iTerm2 a moment to load the file.
        import time

        time.sleep(1)
        print(f"\033]1337;SetProfile={ITERM2_PROFILE}\a", end="", flush=True)
        print("This tab switched to the new profile.")


class Parser(argparse.ArgumentParser):
    """With SSC_USAGE (set by `ssc update`), a wrong option is explained with
    that command's usage instead of the installer's own (B3)."""

    def error(self, message):
        usage = os.environ.get("SSC_USAGE")
        if not usage:
            super().error(message)
        self.exit(2, f"SSC update: {message}\n{usage}\n")


def touch_id(action):
    """Runs touch_id.sh, SSC's only code that reads or changes PAM (issue #34).

    state returns its one-word answer; on and off return whether they worked."""
    script = [shutil.which("sh") or "/bin/sh", str(ROOT / "touch_id.sh"), action]
    if action == "state":
        return subprocess.run(script, capture_output=True, text=True, check=False).stdout.strip()
    return subprocess.run(script, check=False).returncode == 0


def main():
    for name in HOMEBREW_QUIET:
        os.environ.setdefault(name, "1")
    parser = Parser()
    parser.add_argument("command", choices=("install", "update", "restore", "uninstall", "recover"), nargs="?")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--skip-deps", action="store_true", help="Use existing dependencies.")
    # Accepted from installers up to v0.1.15; Homebrew now comes from get.sh only.
    parser.add_argument("--install-homebrew", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--with-tools", action="store_true",
                        help="Install and update general-purpose tools and shell dependencies.")
    parser.add_argument("--yes", action="store_true", help="Allow backing up and replacing existing files.")
    parser.add_argument("--force-nano", action=argparse.BooleanOptionalAction,
                        help="Force Nano in Zsh, Git, and sudoedit (default on for new installations).")
    parser.add_argument("--extras", action=argparse.BooleanOptionalAction,
                        help="Turn the optional extra aliases on or off (off for new installations, then remembered).")
    parser.add_argument("--import-aliases", action=argparse.BooleanOptionalAction,
                        help="Import the static aliases of your shell configuration from before SSC "
                             "into ~/.ssc-imported-aliases.zsh (asked on a first interactive installation).")
    parser.add_argument("--macos-terminal", action="store_true", help="Manage Apple Terminal profile fonts.")
    parser.add_argument("--fonts", action="store_true",
                        help="Install the bundled MesloLGS NF fonts for your account (macOS).")
    parser.add_argument("--iterm2-profile", action="store_true",
                        help="Add an iTerm2 profile with MesloLGS NF and make it the default (macOS).")
    parser.add_argument("--with-iterm2", action="store_true", help="Install or update stable iTerm2 first.")
    parser.add_argument("--powershell", action=argparse.BooleanOptionalAction,
                        help="Set up SSC for PowerShell 7 (pwsh) on macOS and Linux as well, or take it out "
                             "again (asked on a first interactive installation when pwsh is found; remembered).")
    parser.add_argument("--touch-id", action=argparse.BooleanOptionalAction,
                        help="Turn on Touch ID for sudo after installing (macOS 14 and later; asks for the "
                             "password unless sudo is still authorized). Off unless given; never remembered.")
    # From get.sh: what it installed in this run before starting the installer.
    # get.sh sets up PowerShell 7 in a step of its own after this update (#71),
    # so this run does not suggest it.
    parser.add_argument("--powershell-next", action="store_true", help=argparse.SUPPRESS)
    parser.add_argument("--installed-by-get", action="append", default=[], help=argparse.SUPPRESS,
                        choices=("homebrew", "command-line-tools", "python-apt", "python-brew"))
    # From get.sh: keep this copy as the installer for later runs (#48, SSC-A03).
    parser.add_argument("--keep-installer", metavar="VERSION", help=argparse.SUPPRESS)
    args = parser.parse_args()
    # Set by the tests (tests/sandbox.py) and inherited by every child process:
    # terminal settings live outside the test's home. install_dependencies
    # stops in the same way.
    if os.environ.get("SSC_TEST_SANDBOX") and not args.dry_run and (
            args.macos_terminal or args.iterm2_profile or args.with_iterm2):
        parser.error("SSC_TEST_SANDBOX is set: this run would change terminal settings outside the test home. "
                     "Nothing was changed.")
    if (args.skip_deps or args.command in ("uninstall", "restore", "recover")) and args.with_tools:
        parser.error("--with-tools requires dependency installation")
    print(detect_platform())
    mac = platform.system() == "Darwin"
    if not mac and (args.macos_terminal or args.with_iterm2 or args.fonts or args.iterm2_profile):
        parser.error("--macos-terminal, --fonts, --iterm2-profile and --with-iterm2 require macOS.")
    if args.with_iterm2 and (args.skip_deps or args.command in ("uninstall", "restore", "recover")):
        parser.error("--with-iterm2 requires dependency installation")
    home = Path.home().resolve()
    # Restore and recovery put back files in home whatever Zsh reads now.
    elsewhere = startup_folder(home, os.environ, args.command in ("install", "update"))
    if elsewhere:
        raise ValueError(f"Zsh reads its startup files from {elsewhere[0]} (ZDOTDIR, set in {elsewhere[1]}), not "
                         "from your home folder. SSC sets up ~/.zshrc and ~/.zprofile only, so it would not load "
                         "there. Nothing was changed.")
    data = Path(os.environ.get("XDG_DATA_HOME") or home / ".local/share") / "ssc"
    if not data.is_absolute():
        raise ValueError("XDG_DATA_HOME must be an absolute path.")
    if DEPENDENCIES_ERROR and args.command in (None, "install", "update"):
        raise ValueError(f"This SSC download is damaged ({DEPENDENCIES_ERROR}), so it cannot install or update. "
                         "Nothing was changed. Download SSC again; restoring does not need this file.")
    os.umask(0o077)
    if args.keep_installer is not None and not re.fullmatch(r"v[0-9][0-9A-Za-z.+-]*", args.keep_installer):
        parser.error("--keep-installer needs a version such as v1.2.0")
    keeping = args.keep_installer and not args.dry_run
    with lock(data, args.dry_run), (keep_installer(data, args) if keeping
                                    else nullcontext()):
        state = data / "state.json"
        pending = data / "write-in-progress"
        font_record = data / "terminal-fonts.json"
        iterm2_record = data / "iterm2-profile.json"
        allowed = {home / target for target in FILES}
        allowed.update(data / "original" / source for source in FILES.values())
        allowed.update((state, font_record, home / IMPORTED))
        allowed.update(powershell_setup.allowed_paths(home, data))
        allowed.update(path for name in CHECKOUT_ENTRY for path in checkout_paths(data, name))
        interactive = sys.stdin.isatty() and sys.stdout.isatty()
        interrupted = snapshot(pending)
        if interrupted:
            record = json.loads(interrupted[0])
            if args.command != "recover":
                if not interactive or args.dry_run:
                    recover = shlex.join((sys.executable, str(ROOT / "install.py"), "recover"))
                    raise ValueError(f"A previous configuration write was interrupted. Backup: {record['backup']}. "
                                     f"Run {recover} to undo that attempt.")
                print(f"A previous configuration write was interrupted. Backup: {record['backup']}")
                if input("Recover the previous configuration? [y/N/X]: ").strip().lower() not in ("y", "yes"):
                    print("Canceled.")
                    raise SystemExit(130)
            with finish_rollback():
                recover_transaction(record, pending, allowed, args.dry_run)
            if args.command != "recover":
                raise SystemExit("Recovery completed. Start the installer again to install or update.")
            return
        if args.command == "recover":
            print("No interrupted configuration write to recover.")
            return
        if not args.dry_run:
            settle_checkouts(data)
        manifest = snapshot(state)
        previous = read_manifest(manifest)
        if args.command is None and previous and not args.dry_run and not args.yes and sys.stdin.isatty() and sys.stdout.isatty():
            args.command = choose_action()
            if args.command is None:
                print("Canceled.")
                return
        restoring = args.command == "restore"
        if restoring and args.with_tools:
            parser.error("restore does not install dependencies")
        args.command = "uninstall" if restoring else (args.command or "install")
        if args.command == "update" and not manifest:
            raise ValueError("Run install before update.")
        force_nano = args.force_nano
        if args.command != "uninstall":
            if force_nano is None:
                if not previous and not args.yes and not args.dry_run and sys.stdin.isatty() and sys.stdout.isatty():
                    force_nano = choose_nano()
                    if force_nano is None:
                        print("Canceled.")
                        return
                else:
                    force_nano = previous.get(".zshrc", {}).get("force_nano", True)
            if force_nano:
                print("Nano will override editor preferences in Zsh, Git, and sudoedit.\n"
                      "Use --no-force-nano to keep them.")
            else:
                print("Existing editor preferences will take precedence over Nano.")
        extras = args.extras
        if args.command != "uninstall":
            if extras is None:
                extras = previous.get(".zshrc", {}).get("extras", False)
            if extras:
                print("Extras are on. Turn them off with: ssc-update --no-extras")
                for name in extras_conflicts(mac):
                    print(f"Note: the extras alias {name!r} differs from the main configuration and is skipped.")
            elif args.extras is False:
                print("Extras are off. Turn them on with: ssc-update --extras")
        powershell_previous = powershell_setup.read_record(data)
        powershell = None
        pwsh_found = bool(powershell_setup.find_pwsh())
        if args.command != "uninstall":
            powershell = args.powershell
            if powershell is None and powershell_previous is not None:
                powershell = powershell_previous["enabled"]
            elif powershell is None and pwsh_found and not previous and interactive and not args.yes and not args.dry_run:
                # Asked on a first installation only, like Nano; an update suggests it instead.
                powershell = choose_powershell()
                if powershell is None:
                    print("Canceled.")
                    return
        changes, updated, originals = build_plan(
            home, previous, data / "original", args.command, restoring and args.yes, force_nano, bool(extras)
        )
        imported = home / IMPORTED
        if imported.is_file() and not imported.is_symlink():
            originals[IMPORTED] = snapshot(imported)  # In the backup, too.
        if args.command == "uninstall":
            alias_change, alias_note = plan_alias_removal(home, previous)
        else:
            alias_change, alias_state, alias_note = plan_alias_import(
                home, data, previous, originals, args.import_aliases, interactive, args.dry_run, mac)
            if alias_state is not None:
                updated[".zshrc"]["aliases"] = alias_state
        if alias_change:
            changes.append(alias_change)
        if args.command == "uninstall":
            powershell_plan = powershell_setup.removal(home, data, powershell_previous, snapshot)
        else:
            powershell_plan = powershell_setup.plan(home, data, ROOT, powershell_previous, powershell, snapshot)
        changes.extend(powershell_plan.changes)
        originals.update(powershell_plan.originals)
        managed_paths = {home / target for target in FILES}
        # PowerShell 7's own profile is the user's file too: backed up before SSC changes it.
        managed_paths.update(home / name for name in powershell_plan.originals)
        managed_changes = [(path, before) for path, before, _ in changes if path in managed_paths]
        make_backup = bool(managed_changes) or (not manifest and args.command == "install")
        if args.dry_run and make_backup:
            print(f"Would create a configuration backup under {home / BACKUPS}")
        if args.dry_run:
            for path, _, after in changes:
                print(f"{'write' if after else 'remove'} {path}")
            if args.command != "uninstall" and not args.skip_deps:
                if mac and not find_brew():
                    print(HOMEBREW_MISSING)
                print("Check Homebrew shell dependencies." if mac else
                      "Install missing APT shell dependencies and pinned Powerlevel10k.")
                print("Check pinned Oh My Zsh checkout.")
                if args.with_tools:
                    print("Optional packages:", ", ".join(TOOLS if mac else APT_TOOLS))
                    print("Docker Desktop." if mac else "Install available Docker Compose package.")
            if args.with_iterm2 and args.command != "uninstall":
                print("Would install or update stable iTerm2 through Homebrew first.")
            if powershell_plan.enabled and mac and not args.skip_deps:
                print("Would install Oh My Posh through Homebrew for PowerShell 7 if it is missing.")
            for note in powershell_plan.notes:
                print(note)
            if args.macos_terminal:
                print(f"Would {'restore' if restoring else 'configure'} Apple Terminal profile fonts.")
            elif (args.fonts or args.iterm2_profile) and args.command != "uninstall":
                print(f"Would install MesloLGS NF into {home / 'Library/Fonts'}")
            if args.iterm2_profile and args.command != "uninstall":
                print("Would add the Sexy Shell Config profile to iTerm2 and make it the default.")
            if args.command == "uninstall" and mac and iterm2_record.exists():
                print("Would remove the Sexy Shell Config iTerm2 profile.")
            return
        replacing = [path.name for path, before in managed_changes if before is not None]
        if replacing and not manifest and not args.yes:
            raise ValueError("Existing files would be backed up and replaced: " +
                             ", ".join(replacing) + ". Review --dry-run and rerun with --yes.")
        if args.command != "uninstall":
            # Fail before any change if an alias lacks the description its table needs.
            shortcut_rows(mac)
            shortcut_rows(mac, "extras.zsh")
        reason = "pre-restore" if args.command == "uninstall" else "pre-update" if manifest else "pre-install"
        backup = save_recovery_copy(home, originals, data, reason) if make_backup else None
        replacements = []
        if args.command != "uninstall":
            cleanup.start(data, first_install=not manifest)
            record_get_installs(data, args.installed_by_get, mac)
        if args.command != "uninstall" and not args.skip_deps:
            if args.with_iterm2:
                from terminal_setup import install_iterm2

                cancel_hint("Installing or updating iTerm2")
                try:
                    install_iterm2(home, data)
                except (OSError, ValueError, subprocess.CalledProcessError) as error:
                    if isinstance(error, subprocess.CalledProcessError) and error.returncode in (-signal.SIGINT, 130):
                        raise KeyboardInterrupt from error
                    print(f"iTerm2 setup failed. Continuing with the shell configuration. {error}", file=sys.stderr)
            cancel_hint("Setting up required tools")
            replacements = install_dependencies(data, args.with_tools,
                                                POWERSHELL_FORMULAE if powershell_plan.enabled and mac else ())
        if args.command != "uninstall":
            # What the new shell will find, also with --skip-deps (#75): Zsh
            # must start, or the configuration is not written; optional parts
            # that will not work are named. Read-only, a fraction of a second.
            # ROOT, not dependencies' default: keep_installer may have moved
            # this copy out of get.sh's download folder (#87, WSL run 47698112070).
            checked = dependencies.check(mac, data, root=ROOT, powershell=powershell_plan.enabled)
            dependencies.save_check(data, checked)
            dependencies.save_off(data, checked, mac)
            problem = dependencies.zsh_problem(checked)
            if problem:
                raise ValueError(f"{problem}, so SSC did not change your shell configuration. "
                                 "Install Zsh with your package manager and run the installer again.")
            for note in dependencies.notes(checked, mac):
                print(note)
        profiles = []
        if (args.fonts or args.iterm2_profile) and not args.macos_terminal and args.command != "uninstall":
            from terminal_setup import install_fonts

            install_fonts(home, data)
        if args.macos_terminal:
            from terminal_setup import font_plan, install_fonts, set_profile_font, terminal_font

            cancel_hint("Preparing Apple Terminal profiles")
            if args.command != "uninstall":
                install_fonts(home, data)
            profiles, font_change = font_plan(font_record, args.command == "uninstall")
            if font_change[1] != font_change[2]:
                changes.append(font_change)
        after_state = (json.dumps(updated).encode(), 0o600) if updated else None
        if manifest != after_state:
            changes.append((state, manifest, after_state))
        if changes or profiles or replacements:
            cancel_hint("Restoring your shell configuration" if args.command == "uninstall" else "Setting up your shell")
            backup = backup or save_recovery_copy(home, originals, data, reason)
            journal = transaction_record(backup, changes, profiles, replacements)
            try:
                write(pending, (journal, 0o600))
                for replacement in replacements:
                    swap_checkout(replacement)
                for path, before, after in changes:
                    if snapshot(path) != before:
                        raise ValueError(f"File changed during installation: {path}")
                    write(path, after)
                for profile, before, after in profiles:
                    if terminal_font("get", profile) != before:
                        raise ValueError(f"Terminal profile {profile!r} changed during installation.")
                    set_profile_font(profile, after)
                write(pending, None)
            except (OSError, ValueError, subprocess.CalledProcessError, KeyboardInterrupt):
                if snapshot(pending) is not None:
                    with finish_rollback():
                        recover_transaction(json.loads(journal), pending, allowed, False)
                raise
            for replacement in replacements:
                print(f"Updated {replacement['name']} to {replacement['after'][:12]}.")
                try:
                    discard(Path(replacement["previous"]))  # The transaction committed.
                except OSError:
                    pass  # settle_checkouts removes it next time.
        if args.command == "uninstall":
            (data / "version").unlink(missing_ok=True)  # SSC is no longer installed.
        iterm2_status = None
        if mac and (args.iterm2_profile or args.command == "uninstall"):
            import terminal_setup

            try:
                if args.command == "uninstall":
                    iterm2_status = terminal_setup.remove_iterm2_profile(home, iterm2_record)
                else:
                    iterm2_status = terminal_setup.setup_iterm2_profile(home, iterm2_record)
            except (OSError, ValueError, subprocess.CalledProcessError) as error:
                print(f"The iTerm2 profile could not be updated. {error}", file=sys.stderr)
        # ssc vscode's font in VS Code's terminal (#109), while it is still
        # what SSC wrote; nothing when SSC never set it.
        if args.command == "uninstall" and not args.dry_run:
            vscode_font.turn_off(home, data, os.environ, quiet_if_none=True)
    applied = bool(changes or profiles)
    if args.command == "install":
        heading("Installation complete")
        print("Your shell configuration is ready." if applied else "Your shell configuration was already up to date.")
        print(f"Backup: {backup}" if backup else "No backup was needed: your configuration files did not change.")
    elif args.command == "update":
        print("Shell configuration applied." if applied else "Your shell configuration did not change.")
    elif manifest:
        heading("Restore complete")
        print("Original shell configuration restored.")
        original = wsl_original_shell()
        if original:
            lines, _ = offer_wsl_login_shell(original, sys.stdin.isatty() and sys.stdout.isatty(),
                                             bool(os.environ.get("SSC_RESULT")))
            for line in lines:
                print(line)
        remove_windows_profile()
    else:
        print("Done.")
    if alias_note:
        print(alias_note)
    if iterm2_status:
        show_iterm2_status(iterm2_status)
    if powershell_plan.enabled:
        search = os.pathsep.join(filter(None, (os.environ.get("PATH"), str(Path(NATIVE_BREW).parent) if mac else "")))
        note = powershell_setup.prompt_note(mac, search)
        if note:
            powershell_plan.notes.append(note)
    # pwsh is there, but no choice was made or recorded (ssc update asks nothing).
    suggest = pwsh_found and powershell is None and args.command in ("install", "update") and not args.powershell_next
    show_powershell(powershell_plan, data, args.command, suggest)
    if args.command == "uninstall" and manifest:
        # Only text to copy: nothing is removed, and nothing is asked.
        try:
            lines = cleanup.render(cleanup.load(data), data, home)
        except Exception as error:  # The restore itself succeeded: say why, and carry on.
            lines = [f"SSC could not check what it installed ({type(error).__name__}: {error}),",
                     "so it suggests no commands to remove anything."]
        if lines:
            heading("Installed by SSC")
            print("\n".join(style_cleanup(lines, styled())))
        # Touch ID for sudo is a system setting: restore names it and leaves it (issue #34).
        if mac and touch_id("state") == "on-ssc":
            script = data / "installer" / "touch_id.sh"
            relative = str(script.relative_to(home)) if script.is_relative_to(home) else ""
            shown = "~/" + relative if relative and shlex.quote(relative) == relative else shlex.quote(str(script))
            print("\nTouch ID for sudo, which SSC turned on, stays on. To turn it off:\n"
                  f"  sh {shown} off")
        # Also when SSC installed nothing that is still there: its own folders remain.
        print("\n" + cleanup.own_files(data, home))
    if args.touch_id and args.command in ("install", "update") and not args.dry_run:
        # Optional: whatever happens here, SSC stays installed. get.sh turns it
        # on earlier when Homebrew or the Command Line Tools already asked for
        # the password; then this finds it on and asks for nothing.
        heading("Touch ID for sudo")
        try:
            ok = touch_id("on")
        except KeyboardInterrupt:
            print()
            ok = False
        if not ok:
            print("SSC is installed; Touch ID for sudo is not on. To try again: ssc touch-id on")
    # Run by get.ps1 for a WSL distribution (SSC_RESULT): Windows' own summary
    # says how to start and how to restore, once for every environment (#108).
    if args.command == "install" and not orchestrated():
        show_next_step()
        if kept_installer(data):
            restore = "ssc-restore"
        else:
            restore = shlex.join([str(ROOT / "install.sh"), "restore"] + (["--macos-terminal"] if args.macos_terminal else []))
        show_welcome(restore)
    elif args.command == "uninstall" and manifest:
        show_next_step("to load it", "Or open a new terminal window.")


if __name__ == "__main__":
    def request_cancel(signum, frame):
        raise KeyboardInterrupt

    signal.signal(signal.SIGHUP, request_cancel)
    signal.signal(signal.SIGTERM, request_cancel)
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        print("Canceled. Installed or updated packages may remain.", file=sys.stderr)
        sys.exit(130)
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        # Ctrl+C during a step run with sudo reaches only that command (sudo
        # gives it a terminal of its own), so the step ends with SIGINT.
        if isinstance(error, subprocess.CalledProcessError) and error.returncode in (-signal.SIGINT, 130):
            print("Canceled. Installed or updated packages may remain.", file=sys.stderr)
            sys.exit(130)
        sys.exit(str(error))
