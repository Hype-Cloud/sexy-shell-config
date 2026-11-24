import argparse
import base64
from contextlib import contextmanager
import fcntl
import hashlib
import json
from itertools import zip_longest
import os
from pathlib import Path
import platform
import shlex
import shutil
import stat
import subprocess
import sys
import tempfile
from textwrap import wrap

ROOT = Path(__file__).resolve().parent
FILES = {
    ".zshrc": "zshrc",
    ".zprofile": "zprofile",
    ".dotfiles-brew.zsh": "dotfiles-brew.zsh",
    ".p10k.zsh": "p10k.zsh",
    ".config/fastfetch/compact.jsonc": "fastfetch/compact.jsonc",
}
FORMULAE = (
    "zsh", "git", "curl", "nano", "eza", "fastfetch", "fzf", "zoxide",
    "powerlevel10k", "zsh-autosuggestions", "zsh-syntax-highlighting",
    "zsh-you-should-use",
)
TOOLS = ("python", "toilet", "jq", "ripgrep", "fd", "bat", "lazygit")
APT_PACKAGES = (
    "zsh", "git", "curl", "ca-certificates", "nano", "eza", "fzf", "zoxide",
    "zsh-autosuggestions", "zsh-syntax-highlighting",
)
APT_TOOLS = ("python3", "toilet", "jq", "ripgrep", "fd-find", "bat", "lazygit")
FZF_LEGACY_VERSION = "d7d2ac39513f2068f70fbe717d212c9bce8750ed"
P10K_VERSION = "35833ea15f14b71dbcebc7e54c104d8d56ca5268"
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


def install_brew_dependencies(allow_bootstrap, with_tools):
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

    if with_tools:
        run("update")

    installed = list_packages("list", "--formula")
    selected = (*FORMULAE, *TOOLS) if with_tools else FORMULAE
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
        casks = list_packages("list", "--cask")
        if "docker-desktop" in casks:
            if "docker-desktop" in list_packages("outdated", "--cask", "--greedy", "--quiet"):
                run("upgrade", "--cask", "--greedy", "docker-desktop")
        elif not Path("/Applications/Docker.app").exists() and not (Path.home() / "Applications/Docker.app").exists():
            run("install", "--cask", "docker-desktop")
    git = shutil.which("git")
    if not git:
        prefix = subprocess.check_output([brew, "--prefix", "git"], text=True, env=env).strip()
        git = Path(prefix) / "bin/git"
    return git


def install_apt_dependencies(with_tools):
    required = (*APT_PACKAGES, *APT_TOOLS) if with_tools else APT_PACKAGES
    if with_tools and not shutil.which("docker"):
        required = (*required, "docker.io")
    optional = ("fastfetch", "docker-compose-v2", "docker-compose") if with_tools else ("fastfetch",)

    def installed(package):
        result = subprocess.run(["dpkg-query", "-W", "-f=${Status}", package],
                                capture_output=True, text=True)
        return result.returncode == 0 and result.stdout == "install ok installed"

    missing = [package for package in required if not installed(package)]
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
        subprocess.run([*prefix, "apt-get", "install", "-y", "--no-install-recommends", *missing],
                       check=True)
    if "fastfetch" not in available and not shutil.which("fastfetch"):
        print("Fastfetch is unavailable in the configured APT repositories. Skipping it.")


def install_dependencies(data, allow_bootstrap, with_tools):
    if platform.system() == "Darwin":
        git = install_brew_dependencies(allow_bootstrap, with_tools)
    else:
        install_apt_dependencies(with_tools)
        git = "git"
        fzf = subprocess.run(["/usr/bin/fzf", "--zsh"], capture_output=True)
        if fzf.returncode or not fzf.stdout:
            install_checkout(data / "fzf-legacy", git,
                             "https://github.com/junegunn/fzf.git", FZF_LEGACY_VERSION)
        install_checkout(data / "powerlevel10k", git,
                         "https://github.com/romkatv/powerlevel10k.git", P10K_VERSION)
    install_checkout(data / "oh-my-zsh", git, "https://github.com/ohmyzsh/ohmyzsh.git", OMZ_VERSION)


def install_checkout(destination, git, upstream, revision):
    if os.path.lexists(destination):
        version = subprocess.check_output([git, "-C", destination, "rev-parse", "HEAD"], text=True).strip()
        if version != revision:
            raise ValueError(f"Existing managed checkout differs from the pinned revision: {destination.name}")
        return
    with tempfile.TemporaryDirectory(dir=destination.parent) as temp:
        checkout = Path(temp) / "checkout"
        subprocess.run([git, "init", "-q", checkout], check=True)
        subprocess.run([git, "-C", checkout, "fetch", "--depth=1",
                        upstream, revision], check=True)
        subprocess.run([git, "-C", checkout, "checkout", "-q", "--detach", "FETCH_HEAD"], check=True)
        checkout.rename(destination)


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
    return backup


def read_manifest(manifest):
    if manifest is None:
        return {}
    previous = json.loads(manifest[0])
    if not isinstance(previous, dict) or set(previous) != set(FILES) or not all(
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


def transaction_record(backup, changes):
    entries = []
    for path, before, after in changes:
        entries.append({
            "path": str(path),
            "before": None if before is None else [base64.b64encode(before[0]).decode("ascii"), before[1]],
            "after": fingerprint(after),
        })
    return json.dumps({"backup": str(backup), "entries": entries}).encode()


def recover_transaction(record, pending, allowed_paths, dry_run):
    repairs = []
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
            raise ValueError(f"{path} changed after the interruption. Review your backup at {record['backup']}.")
        repairs.append((path, original))
    if dry_run:
        for path, original in repairs:
            print(f"Would {'restore' if original else 'remove'} {path}")
        return
    for path, original in repairs:
        write(path, original)
    write(pending, None)
    print("Interrupted configuration changes rolled back. You can now retry the installer.")


def choose_action():
    print("Dotfiles are already installed.")
    print("  1) Update the installed configuration")
    print("  2) Restore your original shell configuration")
    print("Type 1 or 2 and press Enter. Press Ctrl+C to exit, or Enter alone to cancel.")
    try:
        choice = input("Your choice [1/2]: ").strip()
    except (EOFError, KeyboardInterrupt):
        return None
    return {"1": "update", "2": "restore"}.get(choice)


def choose_nano():
    print("By default, dotfiles use Nano instead of your configured editor in Zsh, Git, and sudoedit.")
    while True:
        try:
            answer = input(
                "Force Nano? [Y/n] (Nano is a terminal text editor so simple even your grandma can quit it. "
                "If you're unsure, choose Y or press Enter.) (Ctrl+C to cancel): "
            ).strip().lower()
        except (EOFError, KeyboardInterrupt):
            return None
        if answer in ("", "y", "yes", "n", "no"):
            return answer in ("", "y", "yes")
        print("Enter Y or N.")


def show_shortcuts(mac):
    rows = [
        ("browse", "Open a URL in Chrome", 'open -a "Google Chrome"') if mac else None,
        ("cd", "Jump by folder name (zoxide)", "z"),
        ("convhtml", "Convert a file to HTML", "textutil -convert html") if mac else None,
        ("d", "Run Docker", "docker"),
        ("docs", "Go to Documents", "cd ~/Documents"),
        ("dps", "List running containers", "docker ps"),
        ("ec", "Edit your Zsh settings", "zshconfig"),
        ("gp", "Stage everything, commit and push", 'git add . && git commit --allow-empty-message -m "" && git push'),
        ("ipconfig", "Show local network interfaces", "ifconfig" if mac else "ip address"),
        ("lg", "Open LazyGit", "lazygit"),
        ("ls", "List files with icons (eza)", "eza --icons=always"),
        ("neo", "Show system info with Neowofetch", "neowofetch"),
        ("o", "Open a file or URL", "open" if mac else "xdg-open"),
        ("ohmyzsh", "Open the Oh My Zsh startup file", '_dotfiles_edit "$ZSH/oh-my-zsh.sh"'),
        ("publicip", "Look up your public IP", "dig -4 TXT +short o-o.myaddr.l.google.com @ns1.google.com"),
        ("reload", "Restart Zsh", "exec zsh -l"),
        ("softreload", "Reload Zsh settings in place", 'source ~/.zshrc && echo "ZSH config reloaded from ~/.zshrc"'),
        ("status", "Show system information", "fastfetch" if mac else "_dotfiles_status"),
        ("upgrade", "Update and clean up Homebrew", "brew update && brew upgrade && brew cleanup") if mac else None,
        ("zshconfig", "Edit your Zsh settings", '_dotfiles_edit "${ZDOTDIR:-$HOME}/.zshrc"'),
    ]
    color = sys.stdout.isatty() and os.environ.get("TERM") != "dumb" and "NO_COLOR" not in os.environ
    alias_color, description_color, command_color, reset = (
        ("\033[36m", "\033[32m", "\033[33m", "\033[0m") if color else ("", "", "", "")
    )
    command_width = max(16, shutil.get_terminal_size().columns - 39)
    print("\nDotfiles aliases")
    for name, description, command in [("Alias", "Description", "Command"), *(row for row in rows if row)]:
        for first, second, third in zip_longest(
            [name], wrap(description, 26), wrap(command, command_width), fillvalue=""
        ):
            print(f"{alias_color}{first:<11}{reset} "
                  f"{description_color}{second:<26}{reset} {command_color}{third}{reset}")
    print("Some aliases require additional tools. Oh My Zsh and your local settings may add more aliases.")
    print("File shortcuts (.md, .json, .cs, .ts, .html) open the file in your configured editor.")


def build_plan(home, previous, backups, command, allow_restore_edits=False, force_nano=True):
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
        if previous:
            if not allow_restore_edits and (not before or digest(before[0]) != previous[target]["sha256"]):
                raise ValueError(f"Managed file changed: {target}. To restore and back up your edits, run ./install.sh restore --yes.")
        elif command == "uninstall":
            continue
        if command == "uninstall":
            after = snapshot(backup) if previous[target]["original"] else None
            if previous[target]["original"] and after is None:
                raise ValueError(f"Original backup missing for {target}.")
        else:
            content = (ROOT / "config" / source).read_bytes()
            if target == ".zshrc" and not force_nano:
                marker = b"\n_dotfiles_force_nano=yes\n"
                if content.count(marker) != 1:
                    raise ValueError("Cannot configure the editor preference in zshrc.")
                content = content.replace(marker, b"\n_dotfiles_force_nano=no\n")
            after = (content, before[1] if before else 0o644)
            if not previous and before:
                changes.append((backup, snapshot(backup), before))
            updated[target] = {"sha256": digest(after[0]),
                               "original": previous[target]["original"] if previous else bool(before)}
            if target == ".zshrc":
                updated[target]["force_nano"] = force_nano
        if before != after:
            changes.append((path, before, after))
    return changes, updated, originals


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("install", "update", "restore", "uninstall", "recover"), nargs="?")
    parser.add_argument("--dry-run", action="store_true")
    parser.add_argument("--skip-deps", action="store_true", help="Use existing dependencies.")
    parser.add_argument("--install-homebrew", action="store_true",
                        help="Run the official Homebrew installer if brew is missing.")
    parser.add_argument("--with-tools", action="store_true",
                        help="Install and update general-purpose tools and shell dependencies.")
    parser.add_argument("--yes", action="store_true", help="Allow backing up and replacing existing files.")
    parser.add_argument("--force-nano", action=argparse.BooleanOptionalAction,
                        help="Force Nano in Zsh, Git, and sudoedit (default on for new installations).")
    args = parser.parse_args()
    if (args.skip_deps or args.command in ("uninstall", "restore", "recover")) and (args.install_homebrew or args.with_tools):
        parser.error("--install-homebrew and --with-tools require dependency installation")
    print(detect_platform())
    mac = platform.system() == "Darwin"
    if args.install_homebrew and not mac:
        parser.error("--install-homebrew is for macOS. Ubuntu and Debian use APT.")
    home = Path.home().resolve()
    if os.environ.get("ZDOTDIR") and Path(os.environ["ZDOTDIR"]).expanduser().resolve() != home:
        raise ValueError("Unset ZDOTDIR or use HOME as ZDOTDIR before installing.")
    data = Path(os.environ.get("XDG_DATA_HOME") or home / ".local/share") / "hype-dotfiles"
    if not data.is_absolute():
        raise ValueError("XDG_DATA_HOME must be an absolute path.")
    os.umask(0o077)
    with lock(data, args.dry_run):
        state = data / "state.json"
        pending = data / "write-in-progress"
        interrupted = snapshot(pending)
        if interrupted:
            record = json.loads(interrupted[0])
            if args.command != "recover":
                recover = shlex.quote(str(ROOT / "install.sh"))
                raise ValueError(f"A previous configuration write was interrupted. Backup: {record['backup']}. "
                                 f"Run {recover} recover to undo that attempt.")
            allowed = {home / target for target in FILES}
            allowed.update(data / "original" / source for source in FILES.values())
            allowed.add(state)
            recover_transaction(record, pending, allowed, args.dry_run)
            return
        if args.command == "recover":
            print("No interrupted configuration write to recover.")
            return
        manifest = snapshot(state)
        previous = read_manifest(manifest)
        if args.command is None and previous and not args.dry_run and not args.yes and sys.stdin.isatty() and sys.stdout.isatty():
            args.command = choose_action()
            if args.command is None:
                print("Canceled.")
                return
        restoring = args.command == "restore"
        if restoring and (args.install_homebrew or args.with_tools):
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
                print("Nano will override editor preferences in Zsh, Git, and sudoedit. Use --no-force-nano to keep them.")
            else:
                print("Existing editor preferences will take precedence over Nano.")
        changes, updated, originals = build_plan(
            home, previous, data / "original", args.command, restoring and args.yes, force_nano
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
                if mac and not find_brew():
                    print("Run the official Homebrew installer." if args.install_homebrew
                          else "Homebrew is missing. Use --install-homebrew to enable bootstrap.")
                print("Check Homebrew shell dependencies." if mac else
                      "Install missing APT shell dependencies and pinned Powerlevel10k.")
                print("Check pinned Oh My Zsh checkout.")
                if args.with_tools:
                    print("Optional packages:", ", ".join(TOOLS if mac else APT_TOOLS))
                    print("Docker Desktop." if mac else "Install available Docker Compose package.")
            return
        replacing = [path.name for path, before in managed_changes if before is not None]
        if replacing and not manifest and not args.yes:
            raise ValueError("Existing files would be backed up and replaced: " +
                             ", ".join(replacing) + ". Review --dry-run and rerun with --yes.")
        backup = save_recovery_copy(home, originals) if make_backup else None
        if args.command != "uninstall" and not args.skip_deps:
            install_dependencies(data, args.install_homebrew, args.with_tools)
        after_state = (json.dumps(updated).encode(), 0o600) if updated else None
        if manifest != after_state:
            changes.append((state, manifest, after_state))
        if backup:
            write(pending, (transaction_record(backup, changes), 0o600))
        applied = []
        try:
            for path, before, after in changes:
                if snapshot(path) != before:
                    raise ValueError(f"File changed during installation: {path}")
                applied.append((path, before))
                write(path, after)
        except (OSError, ValueError, KeyboardInterrupt):
            for path, before in reversed(applied):
                if snapshot(path) != before:
                    write(path, before)
            if backup:
                write(pending, None)
            raise
        if backup:
            write(pending, None)
    print("Done.")
    if args.command != "uninstall":
        show_shortcuts(mac)
        print()
        print(f"Restore your original shell: {shlex.quote(str(ROOT / 'install.sh'))} restore")
    elif restoring and manifest:
        print("Open a new terminal tab to load your restored configuration.")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        sys.exit(str(error))
