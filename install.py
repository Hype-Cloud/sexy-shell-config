import argparse
from contextlib import contextmanager
import fcntl
import hashlib
import json
import os
from pathlib import Path
import platform
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent
FILES = {
    ".zshrc": "zshrc",
    ".zprofile": "zprofile",
    ".dotfiles-brew.zsh": "dotfiles-brew.zsh",
    ".p10k.zsh": "p10k.zsh",
    ".config/fastfetch/compact.jsonc": "fastfetch/compact.jsonc",
}
FORMULAE = (
    "zsh", "git", "curl", "eza", "fastfetch", "fzf", "zoxide",
    "powerlevel10k", "zsh-autosuggestions", "zsh-syntax-highlighting",
    "zsh-you-should-use",
)
TOOLS = ("python", "toilet", "jq", "ripgrep", "fd", "bat", "lazygit")
BREW_INSTALLER = "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh"
OMZ_VERSION = "d745fbf3bd49a5038e089d7d343ca89db0cbaaff"


def detect_platform():
    system, machine = platform.system(), platform.machine()
    if (system, machine) == ("Darwin", "arm64"):
        return "macOS Apple Silicon"
    if (system, machine) == ("Linux", "x86_64"):
        release = Path("/etc/os-release").read_text().splitlines()
        distro = next((line[3:].strip('"') for line in release if line.startswith("ID=")), "")
        if distro in ("ubuntu", "debian"):
            return distro + (" on WSL" if "microsoft" in platform.release().lower() else "")
    raise ValueError("Supported platforms are macOS ARM64 and Ubuntu/Debian x86-64.")


def find_brew():
    candidates = (
        shutil.which("brew"),
        "/opt/homebrew/bin/brew",
        "/home/linuxbrew/.linuxbrew/bin/brew",
        Path.home() / ".linuxbrew/bin/brew",
    )
    return next((str(item) for item in candidates if item and os.access(item, os.X_OK)), None)


def bootstrap_brew():
    with tempfile.TemporaryDirectory(prefix="dotfiles-brew-") as temp:
        installer = Path(temp) / "install.sh"
        subprocess.run([
            "curl", "--fail", "--silent", "--show-error", "--location",
            "--proto", "=https", "--proto-redir", "=https", "--output", installer, BREW_INSTALLER,
        ], check=True)
        subprocess.run(["/bin/bash", installer], check=True)
    brew = find_brew()
    if not brew:
        raise ValueError("Homebrew installer finished, but brew could not be located.")
    return brew


def install_dependencies(data, allow_bootstrap, with_tools):
    brew = find_brew()
    if not brew:
        if not allow_bootstrap:
            raise ValueError("Homebrew is missing. Rerun with --install-homebrew to run its official installer.")
        brew = bootstrap_brew()

    env = dict(os.environ, HOMEBREW_NO_AUTO_UPDATE="1", HOMEBREW_NO_INSTALL_CLEANUP="1",
               HOMEBREW_NO_UPGRADE="1")

    def run(*args):
        subprocess.run([brew, *args], check=True, env=env)

    def list_packages(*args):
        return set(subprocess.check_output([brew, *args], text=True, env=env).split())

    mac = platform.system() == "Darwin"
    tools = TOOLS if mac else (*TOOLS, "docker", "docker-compose")
    if with_tools:
        run("update")

    installed = list_packages("list", "--formula")
    selected = (*FORMULAE, *tools) if with_tools else FORMULAE
    missing = [
        formula for formula in selected
        if formula not in installed
        and not (formula in ("zsh", "git", "curl") and shutil.which(formula))
    ]
    if missing:
        run("install", *missing)

    if with_tools:
        outdated = list_packages("outdated", "--formula", "--quiet")
        upgrades = [formula for formula in selected if formula in installed and formula in outdated]
        if upgrades:
            run("upgrade", *upgrades)
        if mac:
            casks = list_packages("list", "--cask")
            if "docker-desktop" in casks:
                if "docker-desktop" in list_packages("outdated", "--cask", "--greedy", "--quiet"):
                    run("upgrade", "--cask", "--greedy", "docker-desktop")
            elif not Path("/Applications/Docker.app").exists() and not (Path.home() / "Applications/Docker.app").exists():
                run("install", "--cask", "docker-desktop")
    omz = data / "oh-my-zsh"
    git = shutil.which("git")
    if not git:
        prefix = subprocess.check_output([brew, "--prefix", "git"], text=True, env=env).strip()
        git = Path(prefix) / "bin/git"
    if os.path.lexists(omz):
        version = subprocess.check_output([git, "-C", omz, "rev-parse", "HEAD"], text=True).strip()
        if version != OMZ_VERSION:
            raise ValueError("Existing managed Oh My Zsh checkout differs from the pinned revision.")
        return
    with tempfile.TemporaryDirectory(dir=data) as temp:
        checkout = Path(temp) / "checkout"
        subprocess.run([git, "init", "-q", checkout], check=True)
        subprocess.run([git, "-C", checkout, "fetch", "--depth=1",
                        "https://github.com/ohmyzsh/ohmyzsh.git", OMZ_VERSION], check=True)
        subprocess.run([git, "-C", checkout, "checkout", "-q", "--detach", "FETCH_HEAD"], check=True)
        checkout.rename(omz)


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


def save_recovery_copy(home, originals):
    folder = home / "Dotfiles Backups"
    if folder.is_symlink():
        raise ValueError("Dotfiles Backups must be a local directory, not a symlink.")
    folder.mkdir(mode=0o700, exist_ok=True)
    backup = Path(tempfile.mkdtemp(prefix="zsh-", dir=folder))
    inventory = {}
    for target, original in originals.items():
        inventory[target] = None if original is None else {"mode": f"{original[1]:04o}"}
        if original is not None:
            write(backup / target, (original[0], 0o600))
    write(backup / "backup.json", (json.dumps(inventory, indent=2).encode() + b"\n", 0o600))
    print(f"Configuration backup: {backup}", flush=True)


def build_plan(home, manifest, backups, command, allow_restore_edits=False):
    previous = json.loads(manifest[0]) if manifest else {}
    if manifest and set(previous) != set(FILES):
        raise ValueError("Managed file manifest does not match this installer.")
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
        if manifest:
            if not allow_restore_edits and (not before or digest(before[0]) != previous[target]["sha256"]):
                raise ValueError(f"Managed file changed: {target}. To restore and back up your edits, run ./install.sh restore --yes.")
        elif command == "uninstall":
            continue
        if command == "uninstall":
            after = snapshot(backup) if previous[target]["original"] else None
            if previous[target]["original"] and after is None:
                raise ValueError(f"Original backup missing for {target}.")
        else:
            after = ((ROOT / "config" / source).read_bytes(), before[1] if before else 0o644)
            if not manifest and before:
                changes.append((backup, snapshot(backup), before))
            updated[target] = {"sha256": digest(after[0]),
                               "original": previous[target]["original"] if manifest else bool(before)}
        if before != after:
            changes.append((path, before, after))
    return changes, updated, originals


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("install", "update", "restore", "uninstall"), nargs="?", default="install")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--skip-deps", action="store_true", help="Use existing dependencies.")
    parser.add_argument("--install-homebrew", action="store_true",
                        help="Run the official Homebrew installer if brew is missing.")
    parser.add_argument("--with-tools", action="store_true",
                        help="Install and update general-purpose tools and shell dependencies.")
    parser.add_argument("--yes", action="store_true", help="Allow backing up and replacing existing files.")
    args = parser.parse_args()
    restoring = args.command == "restore"
    if restoring:
        args.command = "uninstall"
    if (args.skip_deps or args.command == "uninstall") and (args.install_homebrew or args.with_tools):
        parser.error("--install-homebrew and --with-tools require dependency installation")
    print(detect_platform())
    home = Path.home().resolve()
    if os.environ.get("ZDOTDIR") and Path(os.environ["ZDOTDIR"]).expanduser().resolve() != home:
        raise ValueError("Unset ZDOTDIR or use HOME as ZDOTDIR before installing.")
    data = Path(os.environ.get("XDG_DATA_HOME") or home / ".local/share") / "hype-dotfiles"
    if not data.is_absolute():
        raise ValueError("XDG_DATA_HOME must be an absolute path.")
    os.umask(0o077)
    with lock(data, args.dry_run):
        state = data / "state.json"
        manifest = snapshot(state)
        if args.command == "update" and not manifest:
            raise ValueError("Run install before update.")
        changes, updated, originals = build_plan(
            home, manifest, data / "original", args.command, restoring and args.yes
        )
        managed_paths = {home / target for target in FILES}
        managed_changes = [(path, before) for path, before, _ in changes if path in managed_paths]
        make_backup = bool(managed_changes) or (not manifest and args.command == "install")
        if args.dry_run and make_backup:
            print(f"Would create a configuration backup under {home / 'Dotfiles Backups'}")
        if args.dry_run:
            for path, _, after in changes:
                print(f"{'write' if after else 'remove'} {path}")
            if args.command != "uninstall" and not args.skip_deps:
                if not find_brew():
                    print("Run the official Homebrew installer." if args.install_homebrew
                          else "Homebrew is missing. Use --install-homebrew to enable bootstrap.")
                print("Check Homebrew shell dependencies and pinned Oh My Zsh checkout.")
                if args.with_tools:
                    print("Refresh Homebrew metadata and install or upgrade:", ", ".join(TOOLS))
                    print("Docker Desktop on macOS, Docker CLI and Compose on Linux.")
            return
        replacing = [path.name for path, before in managed_changes if before is not None]
        if replacing and not manifest and not args.yes:
            raise ValueError("Existing files would be backed up and replaced: " +
                             ", ".join(replacing) + ". Review --dry-run and rerun with --yes.")
        if make_backup:
            save_recovery_copy(home, originals)
        if args.command != "uninstall" and not args.skip_deps:
            install_dependencies(data, args.install_homebrew, args.with_tools)
        after_state = (json.dumps(updated).encode(), 0o600) if updated else None
        if manifest != after_state:
            changes.append((state, manifest, after_state))
        applied = []
        try:
            for path, before, after in changes:
                if snapshot(path) != before:
                    raise ValueError(f"File changed during installation: {path}")
                write(path, after)
                applied.append((path, before))
        except (OSError, ValueError):
            for path, before in reversed(applied):
                write(path, before)
            raise
    print("Done.")
    if args.command != "uninstall":
        print(f"Restore your original shell: {shlex.quote(str(ROOT / 'install.sh'))} restore")
    elif restoring and manifest:
        print("Open a new terminal tab to load your restored configuration.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
