import contextlib
import importlib.util
import io
import json
import os
import platform
from pathlib import Path
import pty
import re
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
spec = importlib.util.spec_from_file_location("ssc_installer", ROOT / "install.py")
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)



class WindowsProfileAfterWslRestoreTests(unittest.TestCase):
    """#107: a restore inside WSL also removes that distribution's own
    Windows Terminal profile, through the scoped Windows restore only."""

    def test_runs_the_scoped_bridge_only_in_wsl_and_not_for_get_ps1(self):
        calls = []
        run = lambda argv: calls.append(argv)
        which = lambda name: "/mnt/c/Windows/powershell.exe"
        self.assertTrue(installer.remove_windows_profile({"WSL_DISTRO_NAME": "Debian"}, run, which))
        self.assertEqual(calls, [["/bin/sh", str(installer.ROOT / "config" / "default-shell.sh"), "restore-profile"]])
        calls.clear()
        self.assertFalse(installer.remove_windows_profile({}, run, which))
        self.assertFalse(installer.remove_windows_profile({"WSL_DISTRO_NAME": "Debian", "SSC_RESULT": "/tmp/r"}, run, which))
        self.assertEqual(calls, [])

    def test_without_interop_it_says_where_to_remove_the_profile(self):
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            self.assertFalse(installer.remove_windows_profile({"WSL_DISTRO_NAME": "Debian"}, None, lambda name: None))
        self.assertIn("ssc restore", output.getvalue())


class KeptInstallerTests(unittest.TestCase):
    """The installer copy get.sh hands over and install.py keeps (#48, SSC-A03)."""
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.data = Path(temp.name).resolve() / "ssc"
        self.data.mkdir()
        saved_root, saved_path = installer.ROOT, list(sys.path)

        def put_back():
            installer.ROOT = saved_root
            sys.path[:] = saved_path
        self.addCleanup(put_back)

    def copy(self, name, version=None, content="x"):
        """An installer copy: install.py with CONTENT, marked with VERSION."""
        path = self.data / name
        path.mkdir(parents=True)
        (path / "install.py").write_text(content)
        if version:
            (path / ".ssc-version").write_text(version + "\n")
        return path

    def state(self):
        names = sorted(path.name for path in self.data.iterdir())
        content = {name: (self.data / name / "install.py").read_text() for name in names
                   if (self.data / name / "install.py").is_file()}
        version = (self.data / "version").read_text().strip() if (self.data / "version").exists() else None
        return names, content, version

    def test_settle_finishes_each_interrupted_swap(self):
        cases = {
            # Stopped between the two renames: only the previous copy is there.
            "between renames": ([("installer.previous", "v1.1.0", "old")], "v1.1.0",
                                (["installer", "version"], {"installer": "old"}, "v1.1.0")),
            # Stopped before the version file named the new copy: the previous one comes back.
            "before the version": ([("installer", "v1.2.0", "new"), ("installer.previous", "v1.1.0", "old")], "v1.1.0",
                                   (["installer", "version"], {"installer": "old"}, "v1.1.0")),
            # Stopped after it: the new copy stays.
            "after the version": ([("installer", "v1.2.0", "new"), ("installer.previous", "v1.1.0", "old")], "v1.2.0",
                                  (["installer", "version"], {"installer": "new"}, "v1.2.0")),
            # v1.1.0's get.sh stopped while its installer ran: no mark, so the previous copy.
            "v1.1.0 layout": ([("installer", None, "new"), ("installer.previous", None, "old")], "v1.1.0",
                              (["installer", "version"], {"installer": "old"}, "v1.1.0")),
            # Nothing to finish: left as it is.
            "settled": ([("installer", None, "kept")], "v1.0.3",
                        (["installer", "version"], {"installer": "kept"}, "v1.0.3")),
        }
        for name, (copies, version, expected) in cases.items():
            with self.subTest(name):
                shutil.rmtree(self.data)
                self.data.mkdir()
                for folder, mark, content in copies:
                    self.copy(folder, mark, content)
                (self.data / "version").write_text(version + "\n")
                (self.data / "installer.discard-abc").mkdir()  # A removal that was stopped.
                installer.settle_installer(self.data)
                self.assertEqual(self.state(), expected)

    def test_settle_keeps_the_copy_that_wrote_the_state(self):
        state = self.data / "state.json"
        cases = {
            # Stopped after the new copy's transaction, before the version file.
            "state written": (b'{"new": true}', False, ("new", "v1.2.0")),
            # Stopped during it: its journal waits, and only it knows every path in it.
            "journal waits": (b'{"old": true}', True, ("new", "v1.1.0")),
            # Nothing written: the previous copy matches the state.
            "state unchanged": (b'{"old": true}', False, ("old", "v1.1.0")),
            # A restore removed the state: no version to name.
            "state removed": (None, False, ("new", None)),
        }
        for name, (content, journal, (kept, version)) in cases.items():
            with self.subTest(name):
                shutil.rmtree(self.data)
                self.data.mkdir()
                state.write_bytes(b'{"old": true}')
                self.copy("installer.previous", "v1.1.0", "old")
                new = self.copy("installer", "v1.2.0", "new")
                (new / installer.STATE_MARK).write_text(installer.state_fingerprint(self.data) + "\n")
                (self.data / "version").write_text("v1.1.0\n")
                if content is None:
                    state.unlink()
                    (self.data / "version").unlink()
                else:
                    state.write_bytes(content)
                if journal:
                    (self.data / "write-in-progress").write_text("{}")
                installer.settle_installer(self.data)
                names, copies, named = self.state()
                self.assertEqual(copies, {"installer": kept})
                self.assertNotIn("installer.previous", names)
                self.assertEqual(named, version)

    def keep(self, command="update", error=None):
        """Runs keep_installer for a copy unpacked like get.sh does; ERROR ends the run."""
        staged = self.copy("download.abc/ssc-v1.2.0", content="new")
        installer.ROOT = staged
        sys.path.insert(0, str(staged))  # As install.py adds its own folder.
        args = mock.Mock(keep_installer="v1.2.0", command=command)
        with installer.keep_installer(self.data, args):
            self.assertEqual(installer.ROOT, (self.data / "installer").resolve())
            self.assertEqual(sys.path[0], str(installer.ROOT))
            self.assertEqual((self.data / "installer.previous/install.py").read_text(), "old")
            if error:
                raise error

    def test_a_finished_run_keeps_the_new_copy_and_names_it(self):
        for command, version in (("update", "v1.2.0"), ("restore", None)):
            with self.subTest(command):
                shutil.rmtree(self.data)
                self.data.mkdir()
                self.copy("installer", None, "old")
                (self.data / "version").write_text("v1.1.0\n")
                if command == "restore":  # install.py's restore removes it.
                    (self.data / "version").unlink()
                self.keep(command)
                names, content, kept = self.state()
                self.assertEqual(content, {"installer": "new"})
                self.assertEqual(kept, version)
                self.assertEqual((self.data / "installer/.ssc-version").read_text(), "v1.2.0\n")
                self.assertNotIn("installer.previous", names)
                self.assertEqual([name for name in names if name.startswith("installer.discard")], [])

    def test_a_failed_or_stopped_run_brings_the_previous_copy_back(self):
        for error in (ValueError("refused"), KeyboardInterrupt(), SystemExit(1), SystemExit("Canceled.")):
            with self.subTest(repr(error)):
                shutil.rmtree(self.data)
                self.data.mkdir()
                self.copy("installer", None, "old")
                (self.data / "version").write_text("v1.1.0\n")
                with self.assertRaises(type(error)):
                    self.keep(error=error)
                names, content, version = self.state()
                self.assertEqual(content, {"installer": "old"})
                self.assertEqual(version, "v1.1.0")
                self.assertEqual([name for name in names if name.startswith("installer")], ["installer"])

    def test_exit_zero_counts_as_finished(self):
        self.copy("installer", None, "old")
        with self.assertRaises(SystemExit):
            self.keep(error=SystemExit(0))
        self.assertEqual(self.state()[1:], ({"installer": "new"}, "v1.2.0"))

    def test_only_a_copy_in_the_data_folder_is_kept(self):
        self.copy("installer", None, "old")
        outside = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, outside)
        for root in (outside, self.data / "installer"):
            with self.subTest(str(root)):
                installer.ROOT = root
                with self.assertRaisesRegex(ValueError, "--keep-installer"):
                    with installer.keep_installer(self.data, mock.Mock(keep_installer="v1.2.0", command="update")):
                        pass
                self.assertEqual(self.state(), (["installer"], {"installer": "old"}, None))


class InstallerTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir()
        self.repo = self.root / "repo"
        shutil.copytree(ROOT, self.repo, ignore=shutil.ignore_patterns(".git", "dist", "__pycache__"))
        self.env = dict(os.environ, HOME=str(self.home), XDG_DATA_HOME=str(self.home / "data"))
        self.env.pop("ZDOTDIR", None)
        # The prompts these tests answer do not depend on PowerShell 7 being
        # installed here (tests/test_powershell_setup.py covers that).
        patcher = mock.patch.object(installer.powershell_setup, "find_pwsh", return_value=None)
        patcher.start()
        self.addCleanup(patcher.stop)

    def execute(self, *args, success=True):
        result = subprocess.run([self.repo / "install.sh", "--skip-deps", *args],
                                env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result

    def test_the_test_sandbox_stops_package_managers_and_terminal_settings(self):
        # 2026-12-06: a script dropped --skip-deps on its way to install.py, and
        # a test installed a real Homebrew formula. SSC_TEST_SANDBOX reaches
        # every child process, whatever its arguments (tests/sandbox.py).
        self.assertEqual(self.env.get("SSC_TEST_SANDBOX"), "1")

        def without_skip_deps(*args):
            result = subprocess.run([self.repo / "install.sh", *args], env=self.env, capture_output=True,
                                    text=True, stdin=subprocess.DEVNULL)
            self.assertNotEqual(result.returncode, 0, result.stdout)
            self.assertIn("tests never run Homebrew or APT", result.stderr)

        without_skip_deps("install", "--yes")
        self.assertFalse((self.home / ".zshrc").exists())
        self.execute("install", "--yes")
        zshrc = (self.home / ".zshrc").read_bytes()
        for args in (("update", "--yes"), ("update", "--yes", "--powershell")):
            with self.subTest(args=args):
                without_skip_deps(*args)
                self.assertEqual((self.home / ".zshrc").read_bytes(), zshrc)
        self.execute("restore", "--yes")
        if platform.system() == "Darwin":
            for option in ("--macos-terminal", "--iterm2-profile"):
                with self.subTest(option=option):
                    result = self.execute("install", "--yes", option, success=False)
                    self.assertIn("would change terminal settings", result.stderr)
                    self.assertFalse((self.home / ".zshrc").exists())
        # Touch ID for sudo: never the real /etc/pam.d.
        env = {key: value for key, value in self.env.items() if key != "SSC_PAM_DIR"}
        result = subprocess.run(["sh", self.repo / "touch_id.sh", "state"], env=env, capture_output=True, text=True)
        self.assertEqual((result.returncode, result.stdout), (1, ""))
        self.assertIn("never use the real /etc/pam.d", result.stderr)

    def test_every_test_module_runs_in_the_sandbox(self):
        for module in sorted(Path(__file__).parent.glob("test_*.py")):
            with self.subTest(module.name):
                self.assertRegex(module.read_text(), r"\nimport sandbox\b")

    def test_zsh_startup_files_from_another_folder_are_refused(self):
        self.env.pop("VSCODE_INJECTION", None)  # The cases set it themselves.
        (self.home / ".zshrc").write_text("# original\n")
        cases = (({}, 'export ZDOTDIR="${XDG_CONFIG_HOME:-$HOME/.config}/zsh"\n', "~/.zshenv"),
                 ({"ZDOTDIR": str(self.root / "zsh")}, "", "the environment"),
                 # In VS Code's terminal ~/.zshenv still counts.
                 ({"ZDOTDIR": str(self.root / "vscode"), "VSCODE_INJECTION": "1"}, "ZDOTDIR=~/.zsh\n", "~/.zshenv"))
        for env, zshenv, source in cases:
            with self.subTest(source=source, env=env):
                (self.home / ".zshenv").write_text(zshenv)
                self.env.update(env)
                result = self.execute("install", "--yes", success=False)
                for name in env:
                    del self.env[name]
                self.assertIn(f"(ZDOTDIR, set in {source}), not from your home folder", result.stderr)
                self.assertEqual(sorted(path.name for path in self.home.iterdir()), [".zshenv", ".zshrc"])

    def test_zdotdir_that_is_home_is_not_another_folder(self):
        (self.home / ".zshenv").write_text("# ZDOTDIR=~/.zsh\nZDOTDIR=$HOME; export ZDOTDIR\n")
        self.env.update(ZDOTDIR=str(self.root / "vscode"), VSCODE_INJECTION="1")
        self.execute("install", "--yes")
        self.assertTrue((self.home / ".zshrc").exists())

    def test_restore_is_not_refused_for_zdotdir_in_zshenv(self):
        self.execute("install", "--yes")
        (self.home / ".zshenv").write_text('export ZDOTDIR="$HOME/.config/zsh"\n')
        self.execute("restore", "--yes")
        self.assertFalse((self.home / ".zshrc").exists())

    def test_dry_run_writes_nothing(self):
        result = self.execute("--dry-run")
        self.assertEqual(list(self.home.iterdir()), [])
        self.assertNotIn("SSC aliases", result.stdout)

    def test_install_run_by_windows_leaves_the_next_step_to_its_summary(self):
        # get.ps1 (SSC_RESULT) shows how to start and restore once, for every
        # environment (#108).
        self.env["SSC_RESULT"] = str(self.home.parent / "result")
        result = self.execute("install", "--yes")
        self.assertIn("Installation complete\nYour shell configuration is ready.\n", result.stdout)
        self.assertNotIn("Next step", result.stdout)
        self.assertNotIn("exec zsh -l", result.stdout)
        self.assertNotIn("Make yourself at home", result.stdout)
        self.assertTrue(installer.orchestrated({"SSC_RESULT": "/tmp/r"}))
        self.assertFalse(installer.orchestrated({}))

    def test_install_ends_with_the_next_step_and_the_first_commands(self):
        config = self.repo / "config" / "zshrc"
        with config.open("a") as file:
            file.write("\nalias example='printf test' # Example shortcut\n")
        (self.home / ".zshrc").write_text("# original\n")
        result = self.execute("install", "--yes")
        backup = next((self.home / "SSC Backups").glob("*_pre-install"))
        self.assertIn(f"Installation complete\nYour shell configuration is ready.\nBackup: {backup}\n", result.stdout)
        self.assertIn("Next step\nRun this command to start using SSC:\n  exec zsh -l\n"
                      "Or open a new terminal window that starts Zsh.\n", result.stdout)
        self.assertIn("Make yourself at home", result.stdout)
        for command in ("tips", "reload", "tips off"):
            self.assertEqual(len(re.findall(rf"^  {command} +[A-Z]", result.stdout, re.M)), 1, command)
        # Only commands this computer has: status off needs Fastfetch.
        self.assertEqual("status off" in result.stdout, bool(shutil.which("fastfetch", path=self.env["PATH"])))
        # From a checkout, restore runs its install.sh.
        self.assertIn(f"To restore your original shell configuration, run:\n  {self.repo / 'install.sh'} restore\n",
                      result.stdout)
        # The full alias table stays in tips and aliases.
        self.assertNotIn("Example shortcut", result.stdout)
        self.assertNotIn("Aliases", result.stdout)
        self.assertNotIn("\033[", result.stdout)
        # Without zsh's list, the installer still says how to get help and how to go back.
        with mock.patch.object(installer.shutil, "which", return_value=None), \
                mock.patch("sys.stdout", new_callable=io.StringIO) as output:
            installer.show_welcome("ssc-restore")
        self.assertIn("Type tips in a new terminal window", output.getvalue())
        self.assertIn("To restore your original shell configuration, run: ssc-restore", output.getvalue())
        result = self.execute("install")
        self.assertIn("Your shell configuration was already up to date.\n"
                      "No backup was needed: your configuration files did not change.", result.stdout)
        result = self.execute("update")
        self.assertIn("Your shell configuration did not change.", result.stdout)
        self.assertNotIn("Make yourself at home", result.stdout)
        result = self.execute("restore")
        self.assertIn("Restoring your shell configuration", result.stdout)
        self.assertIn("Restore complete\nOriginal shell configuration restored.\n\n"
                      "SSC's own files stay in ~/data/ssc and ~/SSC Backups; "
                      "delete them when you no longer need them.\n\n"
                      "Next step\nRun this command to load it:\n  exec zsh -l\nOr open a new terminal window.\n",
                      result.stdout)
        self.assertNotIn("Make yourself at home", result.stdout)

    def test_the_welcome_runs_none_of_your_own_settings(self):
        # #58: ~/.zshrc.local is read for the names it takes, never run, before the new shell starts.
        ran = self.root / "local-ran"
        (self.home / ".zshrc.local").write_text(f"touch {shlex.quote(str(ran))}\ntips() {{ print mine; }}\n")
        result = self.execute("install", "--yes")
        self.assertFalse(ran.exists())
        self.assertIn("Make yourself at home", result.stdout)
        self.assertRegex(result.stdout, r"(?m)^  ssc tips +Explore your new terminal")
        self.assertNotRegex(result.stdout, r"(?m)^  tips +Explore")

    def test_alias_rows_split_between_main_and_extras_by_platform(self):
        for mac in (True, False):
            main = {name: command for name, _, command in installer.shortcut_rows(mac)}
            extras = {name: command for name, _, command in installer.shortcut_rows(mac, "extras.zsh")}
            self.assertEqual(main["gp"], "git push")
            self.assertNotIn("ipconfig", main)
            self.assertNotIn("Google Chrome", " ".join(main.values()))
            self.assertIn("browse", main)
            self.assertEqual("ipconfig" in extras, not mac)
            self.assertEqual("convhtml" in extras, mac)
            for name in ("d", "dps", "lg", "neo", "ohmyzsh", "publicip", "softreload", ".md"):
                self.assertIn(name, extras)
            self.assertNotIn("gp", extras)
            self.assertEqual(installer.extras_conflicts(mac), [])

    def test_bootstrap_and_tools_dry_run_writes_nothing(self):
        result = subprocess.run([
            self.repo / "install.sh", "--dry-run", "--with-tools"
        ], env=self.env, check=True, capture_output=True, text=True)
        self.assertIn("toilet", result.stdout)
        self.assertEqual(list(self.home.iterdir()), [])

    def test_homebrew_runs_with_its_quiet_settings(self):
        with mock.patch.dict(os.environ, {}, clear=True), mock.patch.object(sys, "argv", ["install.py", "--help"]):
            with contextlib.redirect_stdout(io.StringIO()), self.assertRaises(SystemExit):
                installer.main()
            for name in ("HOMEBREW_NO_ASK", "HOMEBREW_NO_ENV_HINTS", "HOMEBREW_NO_PATH_SHADOW_CHECK",
                         "HOMEBREW_NO_UPDATE_REPORT_NEW"):
                self.assertEqual(os.environ.get(name), "1", name)

    def test_the_git_stub_of_macos_without_developer_tools_is_not_used(self):
        def xcode_select(installed):
            return mock.Mock(returncode=0 if installed else 2)

        with mock.patch.object(installer.shutil, "which", return_value="/usr/bin/git"), \
                mock.patch.object(installer.platform, "system", return_value="Darwin"), \
                mock.patch.object(installer.os.path, "realpath", side_effect=lambda path: path):
            with mock.patch.object(installer.subprocess, "run", return_value=xcode_select(False)):
                self.assertIsNone(installer.system_tool("git"))  # Only the install dialog stub.
                self.assertEqual(installer.system_tool("curl"), "/usr/bin/git")  # Other tools are real.
            with mock.patch.object(installer.subprocess, "run", return_value=xcode_select(True)):
                self.assertEqual(installer.system_tool("git"), "/usr/bin/git")
        with mock.patch.object(installer.shutil, "which", return_value="/usr/bin/git"), \
                mock.patch.object(installer.platform, "system", return_value="Linux"):
            self.assertEqual(installer.system_tool("git"), "/usr/bin/git")

    def test_missing_brew_points_to_the_ssc_installer(self):
        with mock.patch.object(installer, "find_brew", return_value=None):
            with self.assertRaisesRegex(ValueError, "get.sh"):
                installer.install_brew_dependencies(False)

    def test_scoped_macos_upgrades(self):
        (self.home / "oh-my-zsh").mkdir()

        def packages(command, **kwargs):
            listings = {
                ("list", "--formula"): "python unrelated",
                ("outdated", "--formula", "--quiet"): "python unrelated",
                ("--prefix", "git"): "/testbrew/opt/git",
                ("list", "--cask"): "docker-desktop",
                ("outdated", "--cask", "--greedy", "--quiet"): "",
            }
            if command[0] == "brew":
                return listings[tuple(command[1:])]
            return installer.CHECKOUTS["oh-my-zsh"]["commit"]

        with mock.patch.object(installer, "find_brew", return_value="brew"), mock.patch.object(
            installer.subprocess, "check_output", side_effect=packages
        ), mock.patch.object(installer.shutil, "which", return_value=None), mock.patch.object(
            installer.subprocess, "run"
        ) as run:
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                git = installer.install_brew_dependencies(True)
        self.assertIn("Homebrew's notes about adding lines to ~/.zshrc need no action", output.getvalue())

        commands = [call.args[0] for call in run.call_args_list]
        self.assertEqual(commands[0], ["brew", "update"])
        self.assertIn("git", commands[1])
        self.assertIn("toilet", commands[1])
        self.assertEqual(commands[2], ["brew", "upgrade", "python"])
        self.assertEqual(git, Path("/testbrew/opt/git/bin/git"))
        # --with-tools upgrades on purpose, also a formula named by an alias.
        self.assertNotIn("HOMEBREW_NO_INSTALL_UPGRADE", run.call_args_list[1].kwargs["env"])

    def test_default_homebrew_install_adds_only_missing_formulae_and_upgrades_nothing(self):
        # Issue #74: no update, no outdated query, no upgrade; brew install gets
        # only what is missing, with Homebrew's documented no-upgrade switch.
        def packages(command, **kwargs):
            return {("list", "--formula"): "eza fzf unrelated", ("--prefix", "git"): "/testbrew/opt/git"}[tuple(command[1:])]

        with mock.patch.object(installer, "find_brew", return_value="brew"), mock.patch.object(
            installer.subprocess, "check_output", side_effect=packages
        ), mock.patch.object(installer.shutil, "which", return_value=None), mock.patch.object(
            installer.subprocess, "run"
        ) as run:
            with contextlib.redirect_stdout(io.StringIO()):
                installer.install_brew_dependencies(False)
        self.assertEqual([call.args[0] for call in run.call_args_list],
                         [["brew", "install", *[f for f in installer.FORMULAE if f not in ("eza", "fzf")]]])
        env = run.call_args_list[0].kwargs["env"]
        self.assertEqual((env.get("HOMEBREW_NO_INSTALL_UPGRADE"), env.get("HOMEBREW_NO_AUTO_UPDATE")), ("1", "1"))
        self.assertNotIn("HOMEBREW_NO_UPGRADE", env)  # Not a Homebrew setting.

    def test_a_failed_powershell_formula_leaves_the_zsh_packages_alone(self):
        # Oh My Posh is for PowerShell 7 only, whose profile works without it:
        # its failure must not stop the Zsh setup (one brew install for both did).
        def packages(command, **kwargs):
            return {("list", "--formula"): "unrelated", ("--prefix", "git"): "/testbrew/opt/git"}[tuple(command[1:])]

        code = 1

        def run(command, **kwargs):
            if "oh-my-posh" in command:
                raise subprocess.CalledProcessError(code, command)
            return subprocess.CompletedProcess(command, 0)

        with mock.patch.object(installer, "find_brew", return_value="brew"), mock.patch.object(
            installer.subprocess, "check_output", side_effect=packages
        ), mock.patch.object(installer.shutil, "which", return_value=None), mock.patch.object(
            installer.subprocess, "run", side_effect=run
        ) as calls:
            output = io.StringIO()
            with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
                git = installer.install_brew_dependencies(False, extra=installer.POWERSHELL_FORMULAE)
        commands = [call.args[0] for call in calls.call_args_list]
        self.assertEqual(commands, [["brew", "install", *installer.FORMULAE], ["brew", "install", "oh-my-posh"]])
        self.assertEqual(git, Path("/testbrew/opt/git/bin/git"))
        self.assertIn("could not install oh-my-posh for PowerShell 7", output.getvalue())
        # Ctrl+C during that step still cancels the run.
        code = 130
        with mock.patch.object(installer, "find_brew", return_value="brew"), mock.patch.object(
            installer.subprocess, "check_output", side_effect=packages
        ), mock.patch.object(installer.shutil, "which", return_value=None), mock.patch.object(
            installer.subprocess, "run", side_effect=run
        ), self.assertRaises(subprocess.CalledProcessError) as canceled, contextlib.redirect_stdout(io.StringIO()):
            installer.install_brew_dependencies(False, extra=installer.POWERSHELL_FORMULAE)
        self.assertEqual(canceled.exception.returncode, 130)

    def test_linux_installs_missing_apt_packages_and_skips_unavailable_fastfetch(self):
        def command(args, **kwargs):
            if args[0] == "dpkg-query":
                return subprocess.CompletedProcess(args, 0, "install ok installed" if args[-1] == "git" else "")
            if args[0] == "apt-cache":
                return subprocess.CompletedProcess(args, 100)
            return subprocess.CompletedProcess(args, 0)

        with mock.patch.object(installer.os, "geteuid", return_value=1000), mock.patch.object(
            installer.shutil, "which", side_effect=lambda name: "/usr/bin/sudo" if name == "sudo" else None
        ), mock.patch.object(installer.subprocess, "run", side_effect=command) as run, \
                mock.patch.object(installer, "install_fastfetch_deb") as deb:
            installer.install_apt_dependencies(False)

        commands = [call.args[0] for call in run.call_args_list]
        self.assertIn(["sudo", "apt-get", "update"], commands)
        self.assertEqual(commands[-1], ["sudo", "/usr/bin/env", "DEBIAN_FRONTEND=noninteractive", "apt-get",
                         "install", "-y", "--no-install-recommends",
                         *[p for p in installer.APT_PACKAGES if p != "git"]])
        deb.assert_called_once_with(["sudo"])

    def test_only_the_native_homebrew_is_used(self):
        intel = "/usr/local/bin/brew"
        with mock.patch.object(installer.shutil, "which", return_value=intel), \
                mock.patch.object(installer.os, "access", side_effect=lambda path, mode: path == intel):
            self.assertIsNone(installer.find_brew())
        with mock.patch.object(installer.os, "access", return_value=True):
            self.assertEqual(installer.find_brew(), "/opt/homebrew/bin/brew")

    def test_rosetta_is_explained_instead_of_installing_intel_builds(self):
        with mock.patch.object(installer.platform, "system", return_value="Darwin"), \
                mock.patch.object(installer.platform, "machine", return_value="x86_64"):
            with mock.patch.object(installer, "rosetta", return_value=True):
                with self.assertRaisesRegex(ValueError, "Rosetta"):
                    installer.detect_platform()
            with mock.patch.object(installer, "rosetta", return_value=False):
                with self.assertRaisesRegex(ValueError, "Supported platforms"):
                    installer.detect_platform()

    @unittest.skipUnless(Path("/opt/homebrew/bin/brew").exists() and platform.machine() == "arm64",
                         "needs the native Homebrew on Apple silicon")
    def test_shell_prefers_the_native_homebrew_over_an_intel_prefix(self):
        script = 'HOMEBREW_PREFIX=/usr/local; source "$1"; print -r -- $HOMEBREW_PREFIX $path[1]'
        output = subprocess.check_output(["zsh", "-fc", script, "zsh", ROOT / "config/ssc-brew.zsh"],
                                         text=True).split()
        self.assertEqual(output, ["/opt/homebrew", "/opt/homebrew/bin"])

    @unittest.skipUnless(Path("/opt/homebrew/bin/brew").exists() and platform.machine() == "arm64",
                         "needs the native Homebrew on Apple silicon")
    def test_the_native_homebrew_is_named_whether_or_not_shellenv_prints_anything(self):
        # Newer Homebrew prints nothing from shellenv when its folders already lead
        # PATH (a nested shell); older Homebrew, and newer with another PATH, print
        # everything. Either way the shell must name the native Homebrew, once.
        script = ('source "$1"; native=(${(M)fpath:#/opt/homebrew/share/zsh/site-functions}); '
                  'print -r -- "$HOMEBREW_PREFIX $HOMEBREW_CELLAR $path[1] $#native"')
        leading = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin"
        for label, path, prefix in (("nested, unset", leading, None), ("nested, Intel", leading, "/usr/local"),
                                    ("new shell, unset", "/usr/bin:/bin", None),
                                    ("new shell, Intel", "/usr/local/bin:/usr/bin:/bin", "/usr/local")):
            with self.subTest(label):
                env = {"HOME": str(self.root), "PATH": path}
                if prefix:
                    env["HOMEBREW_PREFIX"] = prefix
                output = subprocess.check_output(["/bin/zsh", "-fc", script, "zsh", ROOT / "config/ssc-brew.zsh"],
                                                 text=True, env=env).split()
                self.assertEqual(output, ["/opt/homebrew", "/opt/homebrew/Cellar", "/opt/homebrew/bin", "1"])

    def test_fastfetch_deb_is_installed_only_when_its_checksum_matches(self):
        def fake_run(content):
            def run(args, **kwargs):
                if args[0] == "curl":
                    Path(args[args.index("--output") + 1]).write_bytes(content)
                return subprocess.CompletedProcess(args, 0)
            return run

        url, _ = installer.FASTFETCH_DEBS["x86_64"]
        self.assertTrue(url.startswith("https://github.com/fastfetch-cli/fastfetch/releases/download/"))
        good = b"the expected package"
        with mock.patch.dict(installer.FASTFETCH_DEBS, {"x86_64": (url, installer.digest(good))}), \
                mock.patch.object(installer.platform, "machine", return_value="x86_64"):
            with mock.patch.object(installer.subprocess, "run", side_effect=fake_run(good)) as run:
                installer.install_fastfetch_deb(["sudo"])
            curl, apt = [call.args[0] for call in run.call_args_list]
            self.assertIn("=https", curl)
            self.assertEqual(apt[:7], ["sudo", "/usr/bin/env", "DEBIAN_FRONTEND=noninteractive", "apt-get",
                                       "install", "-y", "--no-install-recommends"])
            self.assertTrue(apt[-1].endswith("fastfetch-linux-amd64.deb"))
            with mock.patch.object(installer.subprocess, "run", side_effect=fake_run(b"tampered")) as run:
                with self.assertRaisesRegex(ValueError, "does not match its checksum"):
                    installer.install_fastfetch_deb(["sudo"])
            self.assertEqual(len(run.call_args_list), 1)  # Only the download, never apt.
        # ARM64 gets the package for its own CPU, never the x86-64 one.
        arm_url, _ = installer.FASTFETCH_DEBS["aarch64"]
        self.assertEqual(arm_url, url.replace("-amd64.deb", "-aarch64.deb"))
        with mock.patch.dict(installer.FASTFETCH_DEBS, {"aarch64": (arm_url, installer.digest(good))}), \
                mock.patch.object(installer.platform, "machine", return_value="aarch64"), \
                mock.patch.object(installer.subprocess, "run", side_effect=fake_run(good)) as run:
            installer.install_fastfetch_deb(["sudo"])
            curl, apt = [call.args[0] for call in run.call_args_list]
            self.assertEqual(curl[-1], arm_url)
            self.assertTrue(apt[-1].endswith("fastfetch-linux-aarch64.deb"))
        with mock.patch.object(installer.platform, "machine", return_value="armv7l"), \
                mock.patch.object(installer.subprocess, "run") as run:
            installer.install_fastfetch_deb([])
            run.assert_not_called()

    def test_64_bit_ubuntu_and_debian_on_x86_64_and_arm64_are_supported(self):
        def detect(machine, distro="ubuntu", release="6.8.0-generic", maxsize=sys.maxsize):
            with mock.patch.object(installer.platform, "system", return_value="Linux"), \
                    mock.patch.object(installer.platform, "machine", return_value=machine), \
                    mock.patch.object(installer.platform, "release", return_value=release), \
                    mock.patch.object(installer.sys, "maxsize", maxsize), \
                    mock.patch.object(installer.Path, "read_text", return_value=f'NAME="Test"\nID={distro}\n'):
                return installer.detect_platform()

        self.assertEqual(detect("x86_64"), "ubuntu")
        self.assertEqual(detect("aarch64"), "ubuntu")
        self.assertEqual(detect("aarch64", "debian"), "debian")
        self.assertEqual(detect("aarch64", release="6.6.87.2-microsoft-standard-WSL2"), "ubuntu on WSL")
        for machine in ("armv7l", "i686", "riscv64"):
            with self.subTest(machine), self.assertRaisesRegex(ValueError, "64-bit Ubuntu/Debian on x86-64 or ARM64"):
                detect(machine)
        with self.assertRaisesRegex(ValueError, "Supported platforms"):
            detect("aarch64", maxsize=2**31 - 1)  # A 32-bit system on a 64-bit kernel.
        with self.assertRaisesRegex(ValueError, "Supported platforms"):
            detect("aarch64", "fedora")

    def test_clean_install_reinstall_and_uninstall(self):
        self.execute()
        config = self.home / ".zshrc"
        first = config.stat().st_mtime_ns
        self.execute()
        self.assertEqual(config.stat().st_mtime_ns, first)
        self.execute("uninstall")
        self.assertFalse(config.exists())
        self.execute("uninstall")

    def test_existing_files_and_local_override_are_preserved(self):
        rc = self.home / ".zshrc"
        rc.write_text("# existing settings\n")
        rc.chmod(0o640)
        local = self.home / ".zshrc.local"
        local.write_text("# local settings\n")
        self.execute(success=False)
        self.assertEqual(rc.read_text(), "# existing settings\n")
        self.execute("--yes")
        self.execute("uninstall")
        self.assertEqual(rc.read_text(), "# existing settings\n")
        self.assertEqual(rc.stat().st_mode & 0o777, 0o640)
        self.assertEqual(local.read_text(), "# local settings\n")

    def test_restore_saves_edits_and_restores_pre_install_state(self):
        rc = self.home / ".zshrc"
        rc.write_text("# original\n")
        rc.chmod(0o640)
        result = self.execute("--yes")
        folder = self.home / "SSC Backups"
        original, = list(folder.iterdir())
        self.assertRegex(original.name, r"^\d{4}-\d\d-\d\d_\d\d-\d\d-\d\d_pre-install$")
        self.assertIn(f"Backup of your current configuration: {original}\n", result.stdout)
        self.assertEqual((original / "home/.zshrc").read_text(), "# original\n")
        self.assertEqual((original / "home/.zshrc").stat().st_mode & 0o777, 0o600)
        self.assertEqual(folder.stat().st_mode & 0o777, 0o700)
        self.assertEqual(original.stat().st_mode & 0o777, 0o700)
        self.assertIsNone(json.loads((original / "backup.json").read_text())[".zprofile"])
        self.assertIn("restore", (original / "README.txt").read_text())
        rc.write_text("# later edits\n")
        self.execute("restore", success=False)
        result = self.execute("restore", "--yes")
        edited, = set(folder.iterdir()) - {original}
        self.assertTrue(edited.name.endswith("_pre-restore"))
        self.assertIn(str(edited), result.stdout)
        self.assertEqual((edited / "home/.zshrc").read_text(), "# later edits\n")
        self.assertTrue((edited / "ssc-data/state.json").exists())
        self.assertEqual(rc.read_text(), "# original\n")
        self.assertEqual(rc.stat().st_mode & 0o777, 0o640)
        self.assertFalse((self.home / ".zprofile").exists())

    def test_restore_names_ssc_s_own_folders_even_when_it_installed_nothing(self):
        (self.home / ".zshrc").write_text("# original\n")
        self.execute("install", "--yes")
        result = self.execute("restore", "--yes")
        self.assertNotIn("Installed by SSC", result.stdout)
        self.assertIn("SSC's own files stay in ", result.stdout)
        self.assertIn(" and ~/SSC Backups; delete them when you no longer need them.", result.stdout)

    def test_backups_keep_the_startup_and_logo_settings(self):
        data = self.home / "data/ssc"
        data.mkdir(parents=True)
        for name in ("tips-off", "status-off", "logo-color-off"):
            (data / name).write_text("")
        backup = installer.save_recovery_copy(self.home, {}, data, "pre-update")
        self.assertEqual(sorted(p.name for p in (backup / "ssc-data").iterdir()),
                         ["logo-color-off", "status-off", "tips-off"])

    def test_backup_exists_before_dependencies_run(self):
        rc = self.home / ".zshrc"
        rc.write_text("# original\n")

        def fail_dependencies(*args):
            backup, = list((self.home / "SSC Backups").iterdir())
            self.assertEqual((backup / "home/.zshrc").read_bytes(), rc.read_bytes())
            raise OSError("simulated dependency failure")

        with mock.patch.dict(os.environ, self.env), mock.patch("sys.argv", [
            "install.py", "--yes"
        ]), mock.patch.object(installer, "install_dependencies", side_effect=fail_dependencies):
            with self.assertRaisesRegex(OSError, "simulated dependency failure"):
                installer.main()
        self.assertEqual(rc.read_text(), "# original\n")
        self.assertFalse((self.home / ".zprofile").exists())

    def test_interactive_menu_only_after_install(self):
        with mock.patch.dict(os.environ, self.env), mock.patch("sys.argv", [
            "install.py", "--skip-deps"
        ]), mock.patch("sys.stdin.isatty", return_value=True), mock.patch(
            "sys.stdout.isatty", return_value=True
        ), mock.patch("builtins.input", side_effect=["", "2"]) as prompt:
            installer.main()
            prompt.assert_called_once()
            nano_prompt, = prompt.call_args.args
            self.assertIn("Use Nano as your default terminal editor? [Y/n]", nano_prompt)
            installer.main()
            self.assertEqual(prompt.call_count, 2)
            self.assertEqual(prompt.call_args.args, ("Your choice [1/2]: ",))
        self.assertFalse((self.home / ".zshrc").exists())

    def test_interactive_menu_lists_controls_and_ctrl_c_cancels(self):
        output = io.StringIO()
        with mock.patch("sys.stdout", output), mock.patch("builtins.input", side_effect=KeyboardInterrupt):
            self.assertIsNone(installer.choose_action())
        screen = output.getvalue()
        self.assertIn("1) Update", screen)
        self.assertIn("2) Restore", screen)
        self.assertIn("press Enter", screen)
        self.assertIn("Ctrl+C to exit", screen)

    def test_interrupted_write_blocks_retry_until_recovered(self):
        rc = self.home / ".zshrc"
        rc.write_text("# original\n")
        real_write = installer.write

        def interrupt_at_profile(path, value):
            if path == self.home / ".zprofile":
                raise SystemExit(99)
            real_write(path, value)

        with mock.patch.dict(os.environ, self.env), mock.patch("sys.argv", [
            "install.py", "--skip-deps", "--yes"
        ]), mock.patch.object(installer, "write", side_effect=interrupt_at_profile):
            with self.assertRaises(SystemExit):
                installer.main()
        self.assertNotEqual(rc.read_text(), "# original\n")
        result = self.execute(success=False)
        self.assertIn("recover", result.stderr)
        self.execute("recover", "--dry-run")
        self.assertNotEqual(rc.read_text(), "# original\n")
        self.execute("recover")
        self.assertEqual(rc.read_text(), "# original\n")
        self.assertFalse((self.home / ".zprofile").exists())
        self.execute("--yes")

    def test_update_and_conflict(self):
        self.execute()
        rc = self.home / ".zshrc"
        candidate = self.repo / "config/zshrc"
        with candidate.open("a") as stream:
            stream.write("\n# new release\n")
        self.execute("update")
        self.assertEqual(rc.read_bytes(), candidate.read_bytes())
        rc.write_text("# user edit\n")
        self.execute("update", success=False)
        self.execute("uninstall", success=False)
        self.assertEqual(rc.read_text(), "# user edit\n")

    def test_linux_overview_shows_only_the_system_disk(self):
        # On WSL, Fastfetch's default disk list adds every Windows drive and
        # read-only system mount. SSC's Linux layout limits it to / and /home.
        text = (ROOT / "config/fastfetch/linux.jsonc").read_text()
        layout = json.loads("\n".join(line for line in text.splitlines() if not line.strip().startswith("//")))
        self.assertEqual(installer.FILES[".config/fastfetch/linux.jsonc"], "fastfetch/linux.jsonc")
        disk = [module for module in layout["modules"] if isinstance(module, dict) and module["type"] == "disk"]
        self.assertEqual(disk, [{"type": "disk", "folders": "/:/home"}])
        self.assertEqual(layout["logo"], {"type": "small"})
        # The Zsh greeting and status use it from 100 columns (test_shell.py).
        zshrc = (ROOT / "config/zshrc").read_text()
        self.assertIn('layout=(--config "$folder/linux.jsonc")', zshrc)
        self.execute("install")
        self.assertEqual((self.home / ".config/fastfetch/linux.jsonc").read_text(), text)

    def test_invalid_target_stops_before_any_configuration_write(self):
        target = self.home / ".config/fastfetch/compact.jsonc"
        target.mkdir(parents=True)
        self.execute("--yes", success=False)
        self.assertFalse((self.home / ".zshrc").exists())
        self.assertTrue(target.is_dir())

    @unittest.skipUnless(platform.system() == "Linux", "the APT path")
    def test_ctrl_c_in_a_sudo_step_cancels(self):
        # sudo gives apt-get a terminal of its own, so Ctrl+C ends only apt-get,
        # with SIGINT. The installer says it was canceled, as for its own Ctrl+C.
        (self.home / ".zshrc").write_text("# original\n")
        harness = (
            "import runpy, shutil, signal, subprocess, sys\n"
            "real_run, real_which = subprocess.run, shutil.which\n"
            "def run(args, *rest, **options):\n"
            "    if args[:1] == ['dpkg-query']:\n"
            "        return subprocess.CompletedProcess(args, 1, '', '')\n"
            "    if 'apt-get' in args:\n"
            "        raise subprocess.CalledProcessError(-signal.SIGINT, args)\n"
            "    return real_run(args, *rest, **options)\n"
            "subprocess.run = run\n"
            "shutil.which = lambda name, *rest, **options: (\n"
            "    '/usr/bin/sudo' if name == 'sudo' else real_which(name, *rest, **options))\n"
            "sys.argv = [sys.argv[1], 'install', '--yes']\n"
            "runpy.run_path(sys.argv[0], run_name='__main__')\n"
        )
        # The harness fakes apt-get, the first package command, so the sandbox's stop is off here.
        result = subprocess.run([sys.executable, "-c", harness, str(self.repo / "install.py")],
                                env=dict(self.env, SSC_TEST_SANDBOX=""), capture_output=True, text=True)
        self.assertEqual(result.returncode, 130, result.stdout + result.stderr)
        self.assertIn("Canceled. Installed or updated packages may remain.", result.stderr)
        self.assertNotIn("SIGINT", result.stderr)
        self.assertEqual((self.home / ".zshrc").read_text(), "# original\n")

    def test_rollback_after_failure_during_write(self):
        rc = self.home / ".zshrc"
        rc.write_text("# original\n")
        real_write = installer.write

        def fail_at_profile(path, value):
            if path == self.home / ".zprofile":
                raise OSError("simulated write failure")
            real_write(path, value)

        with mock.patch.dict(os.environ, self.env), mock.patch("sys.argv", [
            "install.py", "--skip-deps", "--yes"
        ]), mock.patch.object(installer, "write", side_effect=fail_at_profile):
            with self.assertRaisesRegex(OSError, "simulated write failure"):
                installer.main()
        self.assertEqual(rc.read_text(), "# original\n")
        self.assertFalse((self.home / ".zprofile").exists())
        self.assertFalse((self.home / "data/ssc/state.json").exists())

    def test_shell_start_with_local_override(self):
        self.execute("--no-force-nano")
        self.execute("update")
        env = {key: value for key, value in self.env.items()
               if key not in ("EDITOR", "VISUAL", "GIT_EDITOR")}
        subprocess.run(["zsh", "-lic", """
            [[ $EDITOR == nano ]] &&
            [[ $(git -c core.editor=vim var GIT_EDITOR) == vim ]]
        """], env=env, check=True, capture_output=True)
        (self.home / ".zshrc.local").write_text(
            "alias local_smoke='true'\nexport EDITOR='printf %s'\n"
        )
        subprocess.run(["zsh", "-lic", """
            alias local_smoke >/dev/null && alias reload >/dev/null &&
            [[ $EDITOR == 'printf %s' ]] &&
            [[ $(_ssc_edit 'file with spaces') == 'file with spaces' ]]
        """], env=env, check=True, capture_output=True)

    def test_greeting_runs_before_instant_prompt_redirects_stdout(self):
        self.execute()
        env = dict(self.env, XDG_CACHE_HOME=str(self.root / "cache"),
                   HOMEBREW_PREFIX=str(self.root / "brew"), TERM="xterm-256color")
        username = subprocess.check_output(
            ["zsh", "-fc", "print -r -- ${(%):-%n}"], env=env, text=True
        ).strip()
        cache = Path(env["XDG_CACHE_HOME"])
        cache.mkdir()
        (cache / f"p10k-instant-prompt-{username}.zsh").write_text("exec >/dev/null\n")
        binary = self.root / "bin"
        binary.mkdir()
        fastfetch = binary / "fastfetch"
        fastfetch.write_text('#!/bin/sh\n[ -t 1 ] && echo greeting >> "$HOME/greeting"\n')
        fastfetch.chmod(0o755)
        env["PATH"] = f"{binary}:{env['PATH']}"
        master, slave = pty.openpty()
        try:
            subprocess.run(["zsh", "-lic", "true"], stdout=slave, stderr=subprocess.PIPE,
                           env=env, check=True, timeout=10)
        finally:
            os.close(slave)
            os.close(master)
        self.assertEqual((self.home / "greeting").read_text(), "greeting\n")

    def test_the_check_reads_settings_from_the_kept_installer(self):
        # get.sh runs install.py from a download folder that keep_installer
        # moves to installer/: the check must read SSC's settings there.
        # 2026-12-06: it read the moved-away folder, and Fastfetch was turned off.
        data = self.home / "data/ssc"
        staged = data / "download.abc/ssc-v1.2.0"
        shutil.copytree(self.repo, staged)
        binary = self.root / "bin"
        binary.mkdir()
        fastfetch = binary / "fastfetch"
        fastfetch.write_text('#!/bin/sh\n[ "$1" = --version ] && { echo fastfetch 2.57.1; exit 0; }\n'
                             '[ "$1" = --config ] && [ -f "$2" ] || exit 158\necho "[]"\n')
        fastfetch.chmod(0o755)
        env = dict(self.env, PATH=f"{binary}:{self.env['PATH']}")
        result = subprocess.run([staged / "install.sh", "--skip-deps", "--keep-installer=v1.2.0", "install", "--yes"],
                                env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse(staged.exists())
        tools = json.loads((data / "capabilities.json").read_text())["tools"]
        self.assertEqual(tools["fastfetch"]["status"], "ok", tools["fastfetch"])

    def test_force_nano_can_be_toggled(self):
        self.execute("--yes")
        (self.home / ".zshrc.local").write_text("export EDITOR=vim VISUAL=vim\n")
        subprocess.run(["zsh", "-lic", """
            [[ $EDITOR == nano && $VISUAL == nano && $SUDO_EDITOR == nano &&
               $GIT_EDITOR == nano && $GIT_SEQUENCE_EDITOR == nano ]] &&
            [[ $(git -c core.editor=vim var GIT_EDITOR) == nano ]]
        """], env=self.env, check=True, capture_output=True)
        self.execute("update", "--no-force-nano")
        subprocess.run(["zsh", "-lic", "[[ $EDITOR == vim && $VISUAL == vim ]]"],
                       env=self.env, check=True, capture_output=True)


    # Importing the aliases from before SSC (issue #10)

    def main_with(self, *args, answers=(), interactive=True):
        output = io.StringIO()
        output.isatty = lambda: interactive
        with mock.patch.dict(os.environ, self.env), mock.patch("sys.argv", ["install.py", "--skip-deps", *args]), \
                mock.patch("sys.stdin.isatty", return_value=interactive), \
                mock.patch("builtins.input", side_effect=list(answers)) as prompt, \
                mock.patch("sys.stdout", output):
            installer.main()
        return output.getvalue(), [call.args[0] for call in prompt.call_args_list]

    def aliases_state(self):
        return json.loads((self.home / "data/ssc/state.json").read_text())[".zshrc"].get("aliases")

    def shell_aliases(self, names):
        script = "for n in " + " ".join(names) + '; do print -r -- "$n=${aliases[$n]-none}"; done'
        result = subprocess.run(["zsh", "--no-globalrcs", "-ic", script], env=self.env,
                                capture_output=True, text=True, stdin=subprocess.DEVNULL)
        return dict(line.split("=", 1) for line in result.stdout.splitlines())

    def test_a_clean_install_asks_nothing_about_aliases(self):
        for zshrc in (None, "# nothing\nif x; then alias a=1; fi\n"):
            with self.subTest(zshrc=zshrc):
                shutil.rmtree(self.home)
                self.home.mkdir()
                if zshrc:
                    (self.home / ".zshrc").write_text(zshrc)
                output, prompts = self.main_with("install", "--yes", "--force-nano")
                self.assertEqual(prompts, [])
                self.assertFalse((self.home / installer.IMPORTED).exists())
                self.assertEqual(self.aliases_state(), {"status": "none"})
                self.assertEqual("could not be imported safely" in output, bool(zshrc))

    def test_import_accepted_declined_and_canceled(self):
        original = "alias ll='ls -la'\nalias gst='git status -sb'\nalias q='it'\\''s'\n"
        (self.home / ".zshrc").write_text(original)
        # X cancels before anything changes.
        with self.assertRaises(KeyboardInterrupt):
            self.main_with("install", "--yes", "--force-nano", answers=["x"])
        self.assertEqual((self.home / ".zshrc").read_text(), original)
        self.assertFalse((self.home / "SSC Backups").exists())
        # No: nothing is imported, and nothing is asked again.
        output, prompts = self.main_with("install", "--yes", "--force-nano", answers=["n"])
        self.assertEqual(len(prompts), 1)
        self.assertIn("Import your aliases? [Y/n]", prompts[0])
        self.assertIn("has 3 aliases that SSC can keep", output)
        self.assertFalse((self.home / installer.IMPORTED).exists())
        self.assertEqual(self.aliases_state(), {"status": "declined"})
        output, prompts = self.main_with("update")
        self.assertEqual(prompts, [])
        self.assertNotIn("alias", output.lower().replace("aliases", ""))
        # Yes, later, with the option: the aliases are used, exactly as written.
        output, prompts = self.main_with("update", "--import-aliases")
        self.assertEqual(prompts, [])
        imported = self.home / installer.IMPORTED
        self.assertIn(f"Imported 3 aliases into {imported}.", output)
        self.assertEqual(oct(imported.stat().st_mode & 0o777), "0o600")
        self.assertEqual(self.shell_aliases(["ll", "gst", "q"]),
                         {"ll": "ls -la", "gst": "git status -sb", "q": "it's"})

    def test_conflicts_are_named_and_yours_win_unless_you_say_no(self):
        (self.home / ".zshrc").write_text("alias reload='echo mine'\nalias ls='ls -G'\nalias ll='ls -la'\n"
                                          "alias gp='git push'\nalias o='echo local'\n")
        (self.home / ".zshrc.local").write_text("alias o='echo local wins'\n")
        mode = (self.home / ".zshrc.local").stat().st_mode
        output, prompts = self.main_with("install", "--yes", "--force-nano", answers=["s"])
        self.assertIn("2 names SSC or its plugins also use: ls, reload.", output)  # gp is the same as SSC's.
        self.assertIn("Already in ~/.zshrc.local, which wins: o.", output)
        self.assertEqual(len(prompts), 1)
        text = (self.home / installer.IMPORTED).read_text()
        self.assertIn("# SSC's version of these names is used. To use yours instead, remove the #:\n"
                      "# \\builtin alias -- reload='echo mine'\n# \\builtin alias -- ls='ls -G'\n", text)
        self.assertIn("# Also in ~/.zshrc.local, which wins over this file:\n# \\builtin alias -- o='echo local'\n", text)
        self.assertEqual((self.home / ".zshrc.local").read_text(), "alias o='echo local wins'\n")
        self.assertEqual((self.home / ".zshrc.local").stat().st_mode, mode)
        found = self.shell_aliases(["reload", "ll", "gp", "o"])
        self.assertEqual(found, {"reload": "_ssc_command reload", "ll": "ls -la", "gp": "git push", "o": "echo local wins"})

    def test_recommended_setup_imports_without_asking(self):
        # get.ps1's Recommended setup (#115): the default (Y), said in one line.
        (self.home / ".zshrc").write_text("alias reload='echo mine'\nalias ll='ls -la'\n")
        self.env["SSC_SETUP_MODE"] = "recommended"
        output, prompts = self.main_with("install", "--yes", "--force-nano")
        self.assertEqual(prompts, [])
        self.assertIn("Recommended setup: your aliases are imported, and yours win.", output)
        self.assertEqual(self.shell_aliases(["reload", "ll"]), {"reload": "echo mine", "ll": "ls -la"})
        self.assertTrue(installer.recommended_setup({"SSC_SETUP_MODE": "recommended"}))
        self.assertFalse(installer.recommended_setup({"SSC_SETUP_MODE": "custom"}))
        self.assertFalse(installer.recommended_setup({}))

    def test_yours_win_over_ssc_and_zshrc_local_wins_over_yours(self):
        (self.home / ".zshrc").write_text("alias reload='echo mine'\nalias o='echo mine'\n")
        (self.home / ".zshrc.local").write_text("alias o='echo local'\n")
        self.main_with("install", "--yes", "--force-nano", answers=[""])
        self.assertEqual(self.shell_aliases(["reload", "o"]), {"reload": "echo mine", "o": "echo local"})

    def test_without_a_terminal_nothing_is_imported_and_the_way_is_shown_once(self):
        (self.home / ".zshrc").write_text("alias ll='ls -la'\n")
        result = self.execute("install", "--yes")
        command = f"{self.repo / 'install.sh'} update --import-aliases"
        self.assertIn(f"1 alias from your shell configuration before SSC is not in use. To import it, run: {command}",
                      result.stdout)
        self.assertFalse((self.home / installer.IMPORTED).exists())
        self.assertNotIn("import", self.execute("update").stdout.lower())
        self.assertNotIn("import", self.execute("install", "--yes").stdout.lower())
        # The original stays the source, also after SSC replaced ~/.zshrc.
        self.assertIn("Imported 1 alias", self.execute("update", "--import-aliases").stdout)
        before = (self.home / installer.IMPORTED).read_bytes()
        self.execute("update", "--import-aliases")
        self.execute("update")
        self.assertEqual((self.home / installer.IMPORTED).read_bytes(), before)  # Never twice.
        # A v1.0.0 installation had no record: one hint at the next update, then quiet.
        state = json.loads((self.home / "data/ssc/state.json").read_text())
        del state[".zshrc"]["aliases"]
        (self.home / installer.IMPORTED).unlink()
        (self.home / "data/ssc/state.json").write_text(json.dumps(state))
        self.assertIn("To import it, run:", self.execute("update").stdout)
        self.assertNotIn("import", self.execute("update").stdout.lower())

    def test_restore_removes_only_an_unchanged_import(self):
        original = "alias ll='ls -la'\n"
        for edited in (False, True):
            with self.subTest(edited=edited):
                shutil.rmtree(self.home)
                self.home.mkdir()
                (self.home / ".zshrc").write_text(original)
                self.execute("install", "--yes", "--import-aliases")
                imported = self.home / installer.IMPORTED
                if edited:
                    with imported.open("a") as file:
                        file.write("alias mine=1\n")
                result = self.execute("restore", "--yes")
                self.assertEqual((self.home / ".zshrc").read_text(), original)
                self.assertEqual(imported.exists(), edited)
                self.assertEqual(f"Kept {imported}: you changed it." in result.stdout, edited)
                backup = sorted((self.home / "SSC Backups").glob("*_pre-restore"))[-1]
                self.assertTrue((backup / "home" / installer.IMPORTED).exists())

    def test_an_interrupted_import_is_rolled_back(self):
        (self.home / ".zshrc").write_text("alias ll='ls -la'\n")
        real_write = installer.write

        def failing_write(path, value):
            if path.name == "state.json":
                raise OSError("simulated failure")
            real_write(path, value)

        with mock.patch.object(installer, "write", side_effect=failing_write):
            with self.assertRaisesRegex(OSError, "simulated failure"):
                self.main_with("install", "--yes", "--force-nano", answers=[""])
        self.assertEqual((self.home / ".zshrc").read_text(), "alias ll='ls -la'\n")
        self.assertFalse((self.home / installer.IMPORTED).exists())

    def test_symlinks_and_existing_files_are_never_written_through(self):
        (self.home / ".zshrc").write_text("alias ll='ls -la'\n")
        target = self.root / "elsewhere"
        target.write_text("theirs\n")
        (self.home / installer.IMPORTED).symlink_to(target)
        result = self.execute("install", "--yes", "--import-aliases")
        self.assertIn("already exists. SSC leaves it as it is, but does not load it", result.stdout)
        self.assertEqual(target.read_text(), "theirs\n")
        self.assertTrue((self.home / installer.IMPORTED).is_symlink())
        self.execute("restore", "--yes")
        self.assertTrue((self.home / installer.IMPORTED).is_symlink())

    def test_the_import_file_cannot_carry_code_through_paths_or_names(self):
        self.env["XDG_DATA_HOME"] = str(self.home / "data\ntouch pwned-by-path\n#")
        (self.home / ".zshrc").write_text("alias ll='ls -la'\nalias 'x;touch pwned-by-name'=1\n")
        self.execute("install", "--yes", "--import-aliases")
        text = (self.home / installer.IMPORTED).read_text()
        self.assertTrue(all(line.startswith("#") or line.startswith("\\builtin alias -- ") or not line
                            for line in text.splitlines()), text)
        subprocess.run(["zsh", "-f", "-c", f"source {shlex.quote(str(self.home / installer.IMPORTED))}"],
                       cwd=self.home, check=True)
        self.assertEqual(sorted(p.name for p in self.home.glob("pwned*")), [])

    def test_the_import_file_names_the_line_that_may_change_any_alias(self):
        (self.home / ".zshrc").write_text('alias gp="git push"\neval "$(zoxide init zsh)"\nalias cd=z\n')
        self.execute("install", "--yes", "--import-aliases")
        text = (self.home / installer.IMPORTED).read_text()
        self.assertIn("#   line 1: gp (line 2 (eval) may change any alias, so SSC cannot check it)", text)
        self.assertIn("\\builtin alias -- cd='z'", text)

    def test_the_later_import_command_names_a_command_that_is_ssc(self):
        (self.home / ".zshrc").write_text("alias ll='ls -la'\n")
        installer_copy = self.home / "data/ssc/installer"
        programs = self.root / "bin"
        programs.mkdir()
        for name in ("ssc", "ssc-update"):
            (programs / name).write_text("#!/bin/sh\n")
            (programs / name).chmod(0o755)
        self.env["PATH"] = f"{programs}:{self.env['PATH']}"
        with mock.patch.object(installer, "kept_installer", return_value=True), \
                mock.patch.object(installer, "ROOT", installer_copy):
            with mock.patch.dict(os.environ, self.env):
                command = installer.import_command(self.home / "data/ssc", self.home)
        self.assertEqual(command, "sexy-shell-config update --import-aliases")
        (programs / "sexy-shell-config").write_text("#!/bin/sh\n")
        (programs / "sexy-shell-config").chmod(0o755)
        with mock.patch.object(installer, "kept_installer", return_value=True), \
                mock.patch.object(installer, "ROOT", installer_copy):
            with mock.patch.dict(os.environ, self.env):
                command = installer.import_command(self.home / "data/ssc", self.home)
        self.assertEqual(command, f"{installer_copy / 'install.sh'} update --import-aliases")
        # A function in ~/.zshrc.local takes the name, too.
        (programs / "ssc-update").unlink()
        (self.home / ".zshrc.local").write_text("ssc-update() { echo mine }\n")
        with mock.patch.object(installer, "kept_installer", return_value=True), \
                mock.patch.object(installer, "ROOT", installer_copy):
            with mock.patch.dict(os.environ, self.env):
                command = installer.import_command(self.home / "data/ssc", self.home)
        self.assertEqual(command, f"{installer_copy / 'install.sh'} update --import-aliases")

    def test_one_question_with_yours_as_the_default(self):
        (self.home / ".zshrc").write_text("alias reload='echo mine'\nalias ll='ls -la'\n")
        output, prompts = self.main_with("install", "--yes", "--force-nano", answers=["s"])
        self.assertEqual(len(prompts), 1)
        self.assertIn("[Y/s/n]", prompts[0])
        self.assertIn("1 name SSC or its plugins also use: reload.", output)
        self.assertNotIn("echo mine", output)
        self.assertIn("# \\builtin alias -- reload='echo mine'", (self.home / installer.IMPORTED).read_text())
        self.assertEqual(self.shell_aliases(["reload", "ll"]), {"reload": "_ssc_command reload", "ll": "ls -la"})

    def test_unusual_home_paths(self):
        self.home = self.root / "home with 'quote' and $dollar"
        self.home.mkdir()
        self.env.update(HOME=str(self.home), XDG_DATA_HOME=str(self.home / "data"))
        (self.home / ".zshrc").write_text("alias ll='ls -la'\n")
        self.execute("install", "--yes", "--import-aliases")
        self.assertEqual(self.shell_aliases(["ll"]), {"ll": "ls -la"})


if __name__ == "__main__":
    unittest.main()
