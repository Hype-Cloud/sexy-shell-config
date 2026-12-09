"""What SSC installed, and the removal commands shown after a restore (issue #16)."""
import contextlib
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
# Restore asks touch_id.sh about Touch ID for sudo: never the host's /etc/pam.d.
os.environ["SSC_PAM_DIR"] = "/nonexistent/ssc-test-pam.d"
sys.path.insert(0, str(ROOT))
import cleanup  # noqa: E402

spec = importlib.util.spec_from_file_location("ssc_installer_cleanup", ROOT / "install.py")
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)

BREW = cleanup.HOMEBREW


def done(args, stdout="", code=0):
    return subprocess.CompletedProcess(args, code, stdout, "")


class FakeApt:
    """dpkg and APT as a table: installed packages and who depends on whom."""

    def __init__(self, installed, depends=None):
        self.installed, self.depends, self.calls = set(installed), depends or {}, []

    def __call__(self, args):
        self.calls.append(args)
        if args[0] == "dpkg-query":
            return done(args, "".join(f"{name} install ok installed\n" for name in args[3:] if name in self.installed))
        if args[:3] == ["apt-get", "-s", "remove"]:
            removed, queue = set(), [name for name in args[3:] if name in self.installed]
            while queue:  # Removing a package removes what depends on it.
                name = queue.pop()
                if name not in removed:
                    removed.add(name)
                    queue += [user for user, needs in self.depends.items() if name in needs and user in self.installed]
            return done(args, "".join(f"Remv {name} [1.0]\n" for name in sorted(removed)))
        raise AssertionError(f"unexpected command {args}")


class FakeBrew:
    def __init__(self, formulae, casks=()):
        # formulae: {name: (aliases, dependencies)}
        self.formulae, self.casks, self.calls = formulae, set(casks), []

    def __call__(self, args):
        self.calls.append(args)
        if args[1:] == ["info", "--json=v2", "--installed"]:
            return done(args, json.dumps({"formulae": [
                {"name": name, "full_name": name, "aliases": list(aliases), "oldnames": [],
                 "installed": [{"runtime_dependencies": [{"full_name": d} for d in dependencies]}]}
                for name, (aliases, dependencies) in self.formulae.items()]}))
        if args[1:] == ["list", "--cask"]:
            return done(args, "\n".join(sorted(self.casks)))
        raise AssertionError(f"unexpected command {args}")


def records(channel, *names, **details):
    return [{"channel": channel, "name": name, **details} for name in names]


class CleanupTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.home = self.root / "home"
        self.data = self.home / ".local/share/ssc"
        self.data.mkdir(parents=True)

    def on(self, system, run, apt=True, brew=True):
        """Pretend to be on SYSTEM with these package managers and query answers."""
        stack = contextlib.ExitStack()
        stack.enter_context(mock.patch.object(cleanup.platform, "system", return_value=system))
        stack.enter_context(mock.patch.object(cleanup, "run", side_effect=run))
        stack.enter_context(mock.patch.object(cleanup.os, "geteuid", return_value=1000))
        real_access = os.access
        stack.enter_context(mock.patch.object(cleanup.os, "access", side_effect=lambda path, mode: (
            apt if path == "/usr/bin/apt-get" else brew if path == BREW else real_access(path, mode))))
        return stack

    def render(self, components, complete=True, home=None):
        return "\n".join(cleanup.render({"complete": complete, "components": components},
                                        self.data, home or self.home))

    def command_lines(self, text):
        return [shlex.split(line) for line in text.splitlines()
                if line.startswith("  ") and shlex.split(line)[0] in ("sudo", "apt-get", "rm", BREW)]

    # Records

    def test_records_are_private_kept_once_and_old_or_unknown_ones_never_mean_ownership(self):
        cleanup.record(self.data, "apt", ["eza", "eza", "bad name;rm -rf /", "../x"], first_install=True)
        cleanup.record(self.data, "apt", ["fzf"])
        inventory = cleanup.load(self.data)
        self.assertEqual([c["name"] for c in inventory["components"]], ["eza", "fzf"])
        self.assertTrue(inventory["complete"])
        self.assertEqual((self.data / "inventory.json").stat().st_mode & 0o777, 0o600)
        cleanup.forget(self.data, "apt", ["eza"])
        self.assertEqual([c["name"] for c in cleanup.load(self.data)["components"]], ["fzf"])
        # No inventory, or a damaged one: nothing is known, and that is said.
        for content in (None, "{", '{"components": "x"}', "[]"):
            with self.subTest(content=content):
                if content is None:
                    (self.data / "inventory.json").unlink(missing_ok=True)
                else:
                    (self.data / "inventory.json").write_text(content)
                self.assertIsNone(cleanup.load(self.data))
                text = "\n".join(cleanup.render(None, self.data, self.home))
                self.assertIn("SSC does not know which packages" if content is None
                              else "SSC could not read its record of what it installed", text)
                self.assertNotIn("apt-get", text)
        # A record of a channel without an adapter, or of another platform, is not offered.
        with self.on("Linux", FakeApt({"eza"})):
            self.assertEqual(self.render(records("pacman", "eza") + records("brew-formula", "eza")), "")

    def test_nothing_installed_means_no_section(self):
        with self.on("Linux", FakeApt(set())):
            self.assertEqual(self.render([]), "")
            self.assertEqual(self.render(records("apt", "eza")), "")  # Already removed.

    # APT: Ubuntu, Debian and WSL

    def test_apt_offers_one_command_for_what_only_ssc_needs(self):
        apt = FakeApt({"eza", "fzf", "zsh", "git", "curl", "python3", "fastfetch", "gh"}, {"gh": {"git"}})
        components = records("apt", "eza", "fzf", "zsh", "git", "python3", "removed-since") + \
            records("apt", "fastfetch", source="official .deb")
        with self.on("Linux", apt):
            text = self.render(components)
        self.assertIn("APT packages: eza, fastfetch, fzf, git, python3, zsh", text)
        self.assertEqual(self.command_lines(text), [["sudo", "apt-get", "remove", "eza", "fastfetch", "fzf"]])
        self.assertIn("git (other installed packages depend on it)", text)
        self.assertIn("zsh (your restored shell configuration runs in it)", text)
        self.assertIn("python3 (SSC's installer needs it to run again)", text)
        self.assertNotIn("removed-since", text)
        # Only reading and simulating: never a real removal, purge or autoremove.
        for call in apt.calls:
            self.assertTrue(call[0] == "dpkg-query" or call[:2] == ["apt-get", "-s"], call)
        for word in ("purge", "autoremove -y", "--force", "-y", "brew", "/opt/homebrew", "Library/Fonts",
                     "winget", "powershell", ".exe", "cmd"):
            self.assertNotIn(word, "\n".join(" ".join(c) for c in self.command_lines(text)))
        # Zsh stays whatever the login shell: the restore's next step starts it. As root, no sudo.
        with self.on("Linux", FakeApt({"zsh", "eza"})), mock.patch.object(cleanup.os, "geteuid", return_value=0), \
                mock.patch.dict(os.environ, SHELL="/bin/bash"):
            text = self.render(records("apt", "zsh", "eza"))
        self.assertEqual(self.command_lines(text), [["apt-get", "remove", "eza"]])
        self.assertIn("zsh (your restored shell configuration runs in it)", text)

    def test_ca_certificates_stay_although_nothing_depends_on_them(self):
        # curl and Git only recommend it: APT would remove it alone (seen on a clean Ubuntu).
        with self.on("Linux", FakeApt({"ca-certificates", "curl", "eza"})):
            text = self.render(records("apt", "ca-certificates", "curl", "eza"))
        self.assertEqual(self.command_lines(text), [["sudo", "apt-get", "remove", "curl", "eza"]])
        self.assertIn("ca-certificates (secure connections of other programs rely on it)", text)

    def test_apt_without_a_safe_command_lists_and_explains(self):
        class Refusing(FakeApt):
            def __call__(self, args):
                if args[:2] == ["apt-get", "-s"]:
                    self.calls.append(args)
                    return done(args, "", 100)
                return super().__call__(args)

        with self.on("Linux", Refusing({"eza"})):
            text = self.render(records("apt", "eza"))
        self.assertIn("APT packages: eza", text)
        self.assertEqual(self.command_lines(text), [])
        self.assertIn("eza (APT could not confirm that removing it removes nothing else)", text)

    def test_apt_is_not_offered_when_removing_would_install_a_replacement(self):
        class Replacing(FakeApt):
            def __call__(self, args):
                result = super().__call__(args)
                if args[:2] == ["apt-get", "-s"]:
                    return done(args, result.stdout + "Inst nano-tiny (8.4-1 Debian:13/stable [amd64])\n")
                return result

        with self.on("Linux", Replacing({"eza"})):
            text = self.render(records("apt", "eza"))
        self.assertEqual(self.command_lines(text), [])
        self.assertIn("eza (APT could not confirm that removing it removes nothing else)", text)

    def test_a_failed_query_is_said_not_hidden(self):
        with self.on("Linux", lambda args: None):  # dpkg-query cannot run, or timed out.
            text = self.render(records("apt", "eza"))
        self.assertEqual(self.command_lines(text), [])
        self.assertIn("APT packages: SSC could not check which of the ones it installed are still there, "
                      "so it suggests no command for them.", text)
        with self.on("Darwin", lambda args: done(args, "", 1)):
            text = self.render(records("brew-formula", "eza") + records("brew-cask", "docker-desktop"))
        self.assertEqual(self.command_lines(text), [])
        self.assertIn("Homebrew formulae: SSC could not check", text)
        self.assertIn("Homebrew casks: SSC could not check", text)

    def test_an_unreadable_or_unknown_record_is_said_and_offers_nothing(self):
        inventory = self.data / "inventory.json"
        for content in ("{not json", json.dumps({"version": 2, "complete": True, "components": []}),
                        json.dumps({"complete": True, "components": []})):
            with self.subTest(content=content):
                inventory.write_text(content)
                self.assertIsNone(cleanup.load(self.data))
                text = "\n".join(cleanup.render(cleanup.load(self.data), self.data, self.home))
                self.assertIn("SSC could not read its record of what it installed", text)
        inventory.unlink()
        self.assertIn("before SSC kept a record", "\n".join(cleanup.render(None, self.data, self.home)))

    def test_wsl_gets_the_linux_guest_commands_only(self):
        with self.on("Linux", FakeApt({"eza"})), \
                mock.patch.object(cleanup.platform, "release", return_value="5.15.167.4-microsoft-standard-WSL2"):
            text = self.render(records("apt", "eza") + records("brew-cask", "iterm2") + records("homebrew", "homebrew"))
        self.assertEqual(self.command_lines(text), [["sudo", "apt-get", "remove", "eza"]])
        self.assertNotRegex(text, r"(?i)brew|iterm|winget|powershell|\.exe|Command Line Tools")

    # Homebrew on macOS

    def test_homebrew_formulae_casks_and_iterm2_separately(self):
        brew = FakeBrew({"eza": ((), ()), "fzf": ((), ()), "libgit2": ((), ()), "gh": ((), ("libgit2",)),
                         "python@3.13": (("python3", "python"), ()), "zsh": ((), ())},
                        casks={"iterm2", "docker-desktop"})
        components = (records("brew-formula", "eza", "fzf", "libgit2", "python@3.13", "zsh", "gone")
                      + records("brew-cask", "iterm2", "docker-desktop"))
        with self.on("Darwin", brew), mock.patch.object(cleanup.os, "access", side_effect=lambda p, m: p == BREW):
            text = self.render(components)
        commands = self.command_lines(text)
        self.assertIn([BREW, "uninstall", "eza", "fzf"], commands)
        self.assertIn("python@3.13 (SSC's installer needs it to run again)", text)
        self.assertIn([BREW, "uninstall", "--cask", "docker-desktop"], commands)
        self.assertIn("libgit2 (other installed formulae depend on it)", text)
        self.assertIn("zsh (your restored shell configuration runs in it)", text)
        # iTerm2: never in the routine commands, on its own line, without --zap.
        self.assertIn(f"To remove iTerm2 too (its settings stay): {BREW} uninstall --cask iterm2", text)
        self.assertNotIn(["iterm2"], [c[-1:] for c in commands if "docker-desktop" in c])
        self.assertNotRegex(text, r"--zap|--force|--ignore-dependencies|autoremove|apt-get|sudo")
        self.assertLess(text.index("docker-desktop"), text.index("To remove iTerm2"))
        for call in brew.calls:
            self.assertEqual(call[0], BREW)  # Never an Intel Homebrew in /usr/local.
            self.assertIn(call[1], ("info", "list"))

    def test_without_the_native_homebrew_nothing_is_offered(self):
        with self.on("Darwin", FakeBrew({"eza": ((), ())}), brew=False), \
                mock.patch.object(cleanup.os, "access", side_effect=lambda p, m: p == "/usr/local/bin/brew"):
            self.assertEqual(self.render(records("brew-formula", "eza")), "")

    def test_a_formula_kept_for_another_keeps_what_it_needs(self):
        # gh (not SSC's) needs git and, through it, pcre2 (Homebrew lists runtime deps transitively).
        brew = FakeBrew({"gh": ((), ("git", "pcre2")), "git": ((), ("pcre2",)), "pcre2": ((), ()), "eza": ((), ())})
        with self.on("Darwin", brew):
            text = self.render(records("brew-formula", "pcre2", "git", "eza"))
        self.assertEqual(self.command_lines(text), [[BREW, "uninstall", "eza"]])
        self.assertIn("git (other installed formulae depend on it)", text)
        self.assertIn("pcre2 (other installed formulae depend on it)", text)

    def test_homebrew_itself_and_the_command_line_tools_get_guidance_only(self):
        def run(args):
            if args[0] == "/usr/bin/xcode-select":
                return done(args, "/Library/Developer/CommandLineTools\n")
            return FakeBrew({})(args)

        with self.on("Darwin", run), mock.patch.object(cleanup.os, "access", side_effect=lambda p, m: p == BREW):
            text = self.render(records("homebrew", "homebrew") + records("command-line-tools", "command-line-tools"))
        self.assertIn("Homebrew: other apps and tools may use it", text)
        self.assertIn("https://docs.brew.sh/FAQ#how-do-i-uninstall-homebrew", text)
        self.assertIn("Apple Command Line Tools: Homebrew, Git and developer tools use them", text)
        self.assertEqual(self.command_lines(text), [])
        self.assertNotIn("rm -rf", text)

    # Fonts

    def test_fonts_are_offered_only_while_they_are_the_files_ssc_installed(self):
        home = self.root / "home with 'quote'"  # Copyable even so.
        fonts = home / "Library/Fonts"
        fonts.mkdir(parents=True)
        components = []
        for name in ("MesloLGS NF Regular.ttf", "MesloLGS NF Bold.ttf", "MesloLGS NF Italic.ttf"):
            (fonts / name).write_bytes(b"font " + name.encode())
            components += records("file", name, path=str(fonts / name),
                                  sha256=hashlib.sha256(b"font " + name.encode()).hexdigest())
        (fonts / "MesloLGS NF Bold.ttf").write_bytes(b"replaced by the user")
        (fonts / "MesloLGS NF Italic.ttf").unlink()
        (fonts / "MesloLGS NF Italic.ttf").symlink_to(fonts / "MesloLGS NF Regular.ttf")
        # A record naming any other file or place is never offered, even when its checksum matches.
        elsewhere = home / "Documents"
        elsewhere.mkdir()
        for name in ("notes.txt", "MesloLGS NF Bold Italic.ttf"):
            (elsewhere / name).write_bytes(b"mine")
            components += records("file", name, path=str(elsewhere / name), sha256=hashlib.sha256(b"mine").hexdigest())
        components += records("file", "MesloLGS NF Bold.ttf", path=None, sha256=None)  # Malformed: ignored.
        with self.on("Darwin", FakeBrew({})):
            text = self.render(components, home=home)
        self.assertEqual(self.command_lines(text), [["rm", "--", str(fonts / "MesloLGS NF Regular.ttf")]])
        # Copyable as it is: the shell reads back exactly that path.
        line = next(line for line in text.splitlines() if line.startswith("  rm --"))
        output = subprocess.run(["sh", "-c", line.strip().replace("rm --", "printf '%s\\n'", 1)],
                                capture_output=True, text=True).stdout
        self.assertEqual(output, f"{fonts / 'MesloLGS NF Regular.ttf'}\n")
        # Fonts are SSC's on macOS only.
        with self.on("Linux", FakeApt(set())):
            self.assertEqual(self.render(components, home=home), "")

    # Shared logic

    def test_a_new_channel_needs_only_an_adapter(self):
        class Pacman:
            title = "pacman packages"
            protected = {"base": "the system needs it"}
            shell_package = "zsh"

            def supported(self):
                return True

            def present(self, names):
                return set(names) - {"gone"}

            def kept(self, names):
                return {"glibc": "everything needs it"} if "glibc" in names else {}

            def command(self, names):
                return ["sudo", "pacman", "-R", *sorted(names)]

        components = records("pacman", "eza", "glibc", "base", "gone", "zsh")
        lines = cleanup.render({"complete": True, "components": components}, self.data, self.home,
                               available={"pacman": Pacman()})
        text = "\n".join(lines)
        self.assertIn("pacman packages: base, eza, glibc, zsh", text)
        self.assertIn("  sudo pacman -R eza", text)
        self.assertIn("base (the system needs it); glibc (everything needs it); "
                      "zsh (your restored shell configuration runs in it)", text)
        # An adapter that is not supported here offers nothing.
        Pacman.supported = lambda self: False
        self.assertEqual(cleanup.render({"complete": True, "components": components}, self.data, self.home,
                                        available={"pacman": Pacman()}), [])

    def test_an_incomplete_record_says_what_it_cannot_know(self):
        with self.on("Linux", FakeApt({"eza"})):
            text = self.render(records("apt", "eza"), complete=False)
        self.assertIn("versions of SSC before 1.1 installed are not listed", text)
        self.assertIn("sudo apt-get remove eza", text)


class RecordingTests(unittest.TestCase):
    """Only what SSC itself installed, and only once it is really installed."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.data = Path(temp.name) / "ssc"

    def names(self, channel):
        return sorted(c["name"] for c in (cleanup.load(self.data) or {"components": []})["components"]
                      if c["channel"] == channel)

    def apt(self, before, fail=False, available=(), on_path="/usr/bin/fastfetch"):
        state = set(before)

        def command(args, **kwargs):
            if args[0] == "dpkg-query":
                return done(args, "install ok installed" if args[-1] in state else "")
            if args[0] == "apt-cache":
                return done(args, "", 0 if args[-1] in available else 100)
            if "install" in args:
                packages = [a for a in args[args.index("--no-install-recommends") + 1:]]
                state.update(packages[:1] if fail else packages)  # A failure after the first package.
                if fail:
                    raise subprocess.CalledProcessError(100, args)
            return done(args)

        with mock.patch.object(installer.os, "geteuid", return_value=0), \
                mock.patch.object(installer.shutil, "which", return_value=on_path), \
                mock.patch.object(installer.subprocess, "run", side_effect=command):
            installer.install_apt_dependencies(False, self.data)

    def test_apt_records_only_what_was_missing_and_got_installed(self):
        cleanup.start(self.data, first_install=True)
        self.apt(before={"zsh", "git", "curl", "ca-certificates", "nano"})
        self.assertEqual(self.names("apt"), sorted(set(installer.APT_PACKAGES) - {"zsh", "git", "curl", "ca-certificates", "nano"}))
        # An update with everything installed adds nothing; a package removed
        # since loses its record (someone else may install it later).
        self.apt(before=set(installer.APT_PACKAGES) - {"eza"}, fail=False)
        self.assertIn("eza", self.names("apt"))  # SSC installed it again.
        self.assertTrue(cleanup.load(self.data)["complete"])

    def test_fastfetch_from_dpkg_but_not_on_path_is_not_recorded(self):
        # Fastfetch joins the install list when it is not on PATH; dpkg may still have it.
        self.apt(before=set(installer.APT_PACKAGES) | {"fastfetch"}, available=("fastfetch",), on_path=None)
        self.assertEqual(self.names("apt"), [])

    def test_a_failed_apt_install_records_what_it_did_install(self):
        with self.assertRaises(subprocess.CalledProcessError):
            self.apt(before=set(installer.APT_PACKAGES) - {"eza", "fzf"}, fail=True)
        self.assertEqual(self.names("apt"), ["eza"])
        self.assertFalse(cleanup.load(self.data)["complete"])  # Started by record(), not by an installation.

    def test_homebrew_records_new_formulae_by_their_names_and_never_aliases_or_existing_ones(self):
        lists = [{"eza", "git", "python@3.13"}, {"eza", "git", "python@3.13", "fzf", "zoxide", "pcre2"}]

        def check_output(args, **kwargs):
            if args[1:] == ["list", "--formula"]:
                return " ".join(sorted(lists[0] if not installed_calls else lists[1]))
            if args[1:] == ["list", "--cask"]:
                return ""
            if args[1:3] == ["--prefix", "git"]:
                return "/opt/homebrew/opt/git"
            return ""

        installed_calls = []

        def run(args, **kwargs):
            if args[1] == "install":
                installed_calls.append(args)
            return done(args)

        with mock.patch.object(installer, "find_brew", return_value=BREW), \
                mock.patch.object(installer, "system_tool", return_value="/usr/bin/git"), \
                mock.patch.object(installer.subprocess, "check_output", side_effect=check_output), \
                mock.patch.object(installer.subprocess, "run", side_effect=run):
            installer.install_brew_dependencies(True, self.data)
        requested = installed_calls[0][2:]
        self.assertIn("python", requested)  # An alias, whose formula was already installed.
        self.assertEqual(self.names("brew-formula"), ["fzf", "zoxide"])  # Not pcre2 (a dependency), not python.

    def test_fonts_are_recorded_with_their_checksum_and_existing_ones_are_not(self):
        import terminal_setup
        home = Path(tempfile.mkdtemp(dir=self.data.parent))
        fonts = home / "Library/Fonts"
        fonts.mkdir(parents=True)
        existing = terminal_setup.FONTS[0]
        shutil.copy(ROOT / "fonts/meslo" / existing, fonts / existing)
        terminal_setup.install_fonts(home, self.data)
        recorded = {c["name"]: c for c in cleanup.load(self.data)["components"]}
        self.assertEqual(sorted(recorded), sorted(terminal_setup.FONTS[1:]))
        for name, entry in recorded.items():
            self.assertEqual(entry["sha256"], hashlib.sha256((fonts / name).read_bytes()).hexdigest())
            self.assertEqual(entry["path"], str(fonts / name))

    def test_what_get_sh_installed_is_recorded_for_this_platform_only(self):
        installer.record_get_installs(self.data, ["homebrew", "command-line-tools", "python-apt"], mac=False)
        self.assertEqual([(c["channel"], c["name"]) for c in cleanup.load(self.data)["components"]],
                         [("apt", "python3")])


@unittest.skipUnless(sys.platform.startswith("linux") and shutil.which("zsh"), "Linux restore")
class RestoreOutputTests(unittest.TestCase):
    """A real restore: the list comes just before the restart instruction, and nothing is removed."""

    def test_restore_lists_and_suggests_but_removes_nothing(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name).resolve()
        home, bin_ = root / "home", root / "bin"
        home.mkdir()
        bin_.mkdir()
        repo = root / "repo"
        shutil.copytree(ROOT, repo, ignore=shutil.ignore_patterns(".git", "dist", "__pycache__"))
        log = root / "calls"
        # dpkg and APT that only answer and log: eza and fzf are installed, git is needed by gh.
        (bin_ / "dpkg-query").write_text(f'#!/bin/sh\necho "dpkg-query" >> "{log}"\n'
                                         'for p in "$@"; do case $p in eza|fzf|git) echo "$p install ok installed";; esac; done\n')
        (bin_ / "apt-get").write_text(f'#!/bin/sh\necho "apt-get $*" >> "{log}"\n'
                                      '[ "$1" = -s ] || exit 99\nshift 2\n'
                                      'for p in "$@"; do echo "Remv $p [1]"; if [ "$p" = git ]; then echo "Remv gh [1]"; fi; done\n')
        for tool in ("dpkg-query", "apt-get"):
            (bin_ / tool).chmod(0o755)
        env = dict(os.environ, HOME=str(home), XDG_DATA_HOME=str(home / "data"), PATH=f"{bin_}:{os.environ['PATH']}")
        env.pop("ZDOTDIR", None)
        install = subprocess.run([repo / "install.sh", "--skip-deps", "install", "--yes"], env=env,
                                 capture_output=True, text=True)
        self.assertEqual(install.returncode, 0, install.stderr)
        self.assertTrue(cleanup.load(home / "data/ssc")["complete"])
        cleanup.record(home / "data/ssc", "apt", ["eza", "fzf", "git", "nano"])
        result = subprocess.run([repo / "install.sh", "restore", "--yes"], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        out = result.stdout
        self.assertLess(out.index("Original shell configuration restored."), out.index("Installed by SSC"))
        self.assertLess(out.index("Installed by SSC"), out.index("exec zsh -l"))
        self.assertIn("APT packages: eza, fzf, git", out)
        self.assertIn("apt-get remove eza fzf", out)
        self.assertIn("git (other installed packages depend on it)", out)
        self.assertNotRegex(out, r"brew|iTerm2|Library/Fonts")
        calls = log.read_text().splitlines()
        self.assertTrue(all(c.startswith("dpkg-query") or c.startswith("apt-get -s remove") for c in calls), calls)
        # Restore kept the record (for a later installation) and its own exit code.
        self.assertEqual(sorted(c["name"] for c in cleanup.load(home / "data/ssc")["components"]),
                         ["eza", "fzf", "git", "nano"])
        # A failing cleanup check does not fail the restore, and is said.
        with (repo / "cleanup.py").open("a") as source:
            source.write("\n\ndef render(*args):\n    raise RuntimeError('query broke')\n")
        install = subprocess.run([repo / "install.sh", "--skip-deps", "install", "--yes"], env=env,
                                 capture_output=True, text=True)
        self.assertEqual(install.returncode, 0, install.stderr)
        result = subprocess.run([repo / "install.sh", "restore", "--yes"], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Original shell configuration restored.", result.stdout)
        self.assertIn("SSC could not check what it installed (RuntimeError: query broke),", result.stdout)
        self.assertIn("so it suggests no commands to remove anything.", result.stdout)
        self.assertIn("exec zsh -l", result.stdout)


if __name__ == "__main__":
    unittest.main()
