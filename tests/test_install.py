import contextlib
import importlib.util
import io
import json
import os
import platform
from pathlib import Path
import pty
import re
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("ssc_installer", ROOT / "install.py")
installer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(installer)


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

    def execute(self, *args, success=True):
        result = subprocess.run([self.repo / "install.sh", "--skip-deps", *args],
                                env=self.env, capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result

    def test_dry_run_writes_nothing(self):
        result = self.execute("--dry-run")
        self.assertEqual(list(self.home.iterdir()), [])
        self.assertNotIn("SSC aliases", result.stdout)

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
                      "Next step\nRun this command to load it:\n  exec zsh -l\nOr open a new terminal window.\n",
                      result.stdout)
        self.assertNotIn("Make yourself at home", result.stdout)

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
            return installer.OMZ_VERSION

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

    def test_fastfetch_deb_is_installed_only_when_its_checksum_matches(self):
        def fake_run(content):
            def run(args, **kwargs):
                if args[0] == "curl":
                    Path(args[args.index("--output") + 1]).write_bytes(content)
                return subprocess.CompletedProcess(args, 0)
            return run

        url, _ = installer.FASTFETCH_DEB
        self.assertTrue(url.startswith("https://github.com/fastfetch-cli/fastfetch/releases/download/"))
        good = b"the expected package"
        with mock.patch.object(installer, "FASTFETCH_DEB", (url, installer.digest(good))), \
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
        with mock.patch.object(installer.platform, "machine", return_value="aarch64"), \
                mock.patch.object(installer.subprocess, "run") as run:
            installer.install_fastfetch_deb([])
            run.assert_not_called()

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
        zshrc = (ROOT / "config/zshrc").read_text()
        self.assertIn('fastfetch --config "$HOME/.config/fastfetch/linux.jsonc"', zshrc)
        self.execute("install")
        self.assertEqual((self.home / ".config/fastfetch/linux.jsonc").read_text(), text)

    def test_invalid_target_stops_before_any_configuration_write(self):
        target = self.home / ".config/fastfetch/compact.jsonc"
        target.mkdir(parents=True)
        self.execute("--yes", success=False)
        self.assertFalse((self.home / ".zshrc").exists())
        self.assertTrue(target.is_dir())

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


if __name__ == "__main__":
    unittest.main()
