"""Shell behavior of an installed configuration: extras, alias priority,
optional tools, browse, tips, ls, updates and backups.

The tests install into a temporary home with --skip-deps and run the real zsh.
Programs such as open, xdg-open or docker are small fakes on PATH.
"""
import json
import os
from pathlib import Path
import pty
import select
import shutil
import subprocess
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which("zsh"), "zsh is required")
class ShellTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir()
        self.repo = self.root / "repo"
        shutil.copytree(ROOT, self.repo, ignore=shutil.ignore_patterns(".git", "dist", "__pycache__"))
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.log = self.root / "calls"
        # Isolated from the host: no Homebrew of its own (on a test Mac,
        # ~/.ssc-brew.zsh would load /opt/homebrew and its plugins), and only the
        # system's programs besides the fakes.
        self.env = {key: value for key, value in os.environ.items()
                    if key not in ("ZDOTDIR", "WSL_DISTRO_NAME", "COLUMNS", "NO_COLOR")
                    and not key.startswith("HOMEBREW_")}
        self.env.update(HOME=str(self.home), XDG_DATA_HOME=str(self.home / "data"), TERM="dumb",
                        PATH=f"{self.bin}:/usr/bin:/bin", HOMEBREW_PREFIX=str(self.root / "no-homebrew"))

    def tool(self, name, body='printf "%s %s\\n" "$0" "$*" >> "$SSC_TEST_LOG"'):
        path = self.bin / name
        path.write_text(f"#!/bin/sh\n{body}\n")
        path.chmod(0o755)

    def install(self, *args, success=True):
        result = subprocess.run([self.repo / "install.sh", "--skip-deps", "--yes", *args], env=self.env,
                                capture_output=True, text=True)
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr)
        return result

    # The host's /etc/zshrc (on macOS it runs locale and more) is not SSC's to test.
    ZSH = ["zsh", "--no-globalrcs"]

    def zsh(self, script, env=None):
        result = subprocess.run([*self.ZSH, "-ic", script], env=dict(self.env, SSC_TEST_LOG=str(self.log), **(env or {})),
                                stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)
        return result

    def on_terminal(self, args, env):
        """Run with a pseudo-terminal as stdout and stderr and return what it printed.
        The terminal is read while the command runs: output larger than its
        buffer (small on macOS) would otherwise block the command forever."""
        master, slave = pty.openpty()
        output = bytearray()
        try:
            process = subprocess.Popen(args, stdout=slave, stderr=slave, stdin=subprocess.DEVNULL, env=env)
            os.close(slave)
            slave = None
            deadline = time.monotonic() + 60
            while True:
                if time.monotonic() > deadline:
                    process.kill()
                    process.wait()
                    self.fail(f"{args} did not finish:\n{output.decode(errors='replace')}")
                if select.select([master], [], [], 0.2)[0]:
                    try:
                        chunk = os.read(master, 65536)
                    except OSError:  # Linux: every writer has closed the terminal.
                        break
                    if not chunk:
                        break
                    output.extend(chunk)
                elif process.poll() is not None:
                    break
            process.wait()
        finally:
            if slave is not None:
                os.close(slave)
            os.close(master)
        return bytes(output)

    def calls(self):
        return self.log.read_text().splitlines() if self.log.exists() else []

    def aliases(self):
        return self.zsh("print -rl -- ${(k)aliases}").stdout.split()

    def state(self):
        return json.loads((self.home / "data/ssc/state.json").read_text())

    # Extras

    def test_new_install_has_no_extras_and_the_setting_is_remembered(self):
        self.install()
        self.assertNotIn("ohmyzsh", self.aliases())
        self.assertIn("reload", self.aliases())
        self.install("--extras", "--no-force-nano")
        self.assertIn("ohmyzsh", self.aliases())
        result = self.install("update")  # No flags: both choices are kept.
        self.assertIn("Extras are on", result.stdout)
        self.assertIn("ohmyzsh", self.aliases())
        self.assertEqual(self.state()[".zshrc"]["force_nano"], False)
        self.assertEqual(self.state()[".zshrc"]["extras"], True)
        self.install("update", "--no-extras")
        self.assertNotIn("ohmyzsh", self.aliases())
        self.install("update")
        self.assertNotIn("ohmyzsh", self.aliases())
        self.assertEqual(self.state()[".zshrc"]["force_nano"], False)

    def test_aliases_follow_local_then_main_then_extras(self):
        extras = self.repo / "config/extras.zsh"
        extras.write_text(extras.read_text() +
                          "alias reload='echo from extras' # Conflicting reload\n"
                          "alias docs='cd ~/Documents' # Same as the main docs\n"
                          "alias e=ec # Chain to a main alias\n"
                          "alias xs='echo extras only' # Only in extras\n")
        result = self.install("--extras")
        self.assertIn("extras alias 'reload' differs from the main configuration and is skipped", result.stdout)
        self.assertNotIn("'docs'", result.stdout)  # Identical definitions are no conflict.
        self.assertEqual(self.zsh("print -r -- $aliases[reload]").stdout.strip(), "exec zsh -l")
        # An extras alias can use a main alias: e -> ec -> zshconfig -> the editor.
        self.install("update", "--no-force-nano")
        result = self.zsh("e", env={"VISUAL": "printf %s", "EDITOR": "printf %s"})
        self.assertTrue(result.stdout.startswith(str(self.home / ".zshrc.local")), result.stdout + result.stderr)
        tips = self.zsh("_ssc_tips_aliases").stdout
        self.assertIn("Chain to a main alias", tips)
        self.assertIn("Only in extras", tips)
        self.assertNotIn("Conflicting reload", tips)
        # ~/.zshrc.local wins over both, and tips does not show its content.
        (self.home / ".zshrc.local").write_text("alias reload='echo local'\nalias xs='echo local xs'\n"
                                                "alias secret='echo private' # My private alias\n")
        self.assertEqual(self.zsh("reload").stdout.strip(), "local")
        self.assertEqual(self.zsh("xs").stdout.strip(), "local xs")
        tips = self.zsh("_ssc_tips_aliases").stdout
        self.assertNotIn("private", tips)
        self.assertNotIn("Only in extras", tips)  # Replaced locally, so not described.
        self.assertNotIn("Restart Zsh", tips)

    def test_optional_tool_aliases_exist_only_with_the_tool(self):
        self.install("--extras")
        hidden = self.env["PATH"]
        self.env["PATH"] = f"{self.bin}:/usr/bin:/bin"
        missing = set(self.aliases())
        for name in ("d", "dps", "lg", "neo"):
            if not shutil.which({"d": "docker", "dps": "docker", "lg": "lazygit", "neo": "neowofetch"}[name],
                                path=self.env["PATH"]):
                self.assertNotIn(name, missing)
        for tool in ("docker", "lazygit", "neowofetch"):
            self.tool(tool)
        present = set(self.aliases())
        self.assertTrue({"d", "dps", "lg", "neo"} <= present)
        self.env["PATH"] = hidden

    def test_python_runs_python3_only_where_python_is_missing(self):
        self.install()
        hidden = self.env["PATH"]
        only = self.root / "only-python3"
        only.mkdir()
        for tool in ("python3", "zsh", "uname", "cat", "stty"):
            (only / tool).symlink_to(shutil.which(tool))
        self.env["PATH"] = str(only)
        result = self.zsh("alias python; python -c 'import sys; print(sys.version_info[0])'")
        self.assertEqual(result.stdout.split(), ["python=python3", "3"], result.stderr)
        self.assertIn("Run Python 3", self.zsh("_ssc_tips_aliases").stdout)
        # A python of its own (a virtual environment, pyenv, a system one) wins.
        (only / "python").symlink_to(shutil.which("python3"))
        self.assertNotIn("python", self.aliases())
        self.env["PATH"] = hidden

    def test_aliases_shows_the_alias_table_alone(self):
        self.install()
        result = self.zsh("aliases")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Restart Zsh", result.stdout)
        self.assertNotIn("Keyboard shortcuts", result.stdout)

    def test_ecx_shows_the_extras_read_only(self):
        self.tool("nano")
        self.install()
        result = self.zsh("ecx")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(self.calls(), [f"{self.bin / 'nano'} -v -- {self.home / '.ssc-extras.zsh'}"])
        self.assertIn("copy its line", result.stdout)
        self.assertIn("View optional shortcuts (read-only)", self.zsh("_ssc_tips_aliases").stdout)

    def test_tips_explain_apples_command_line_tools_on_macos(self):
        self.install()
        clt = self.root / "clt"
        self.tool("xcode-select", f'[ -x "{clt}/usr/bin/git" ] && echo "{clt}" && exit 0; exit 2')
        missing = self.zsh("_ssc_platform=Darwin; tips").stdout
        self.assertIn("Developer tools", missing)
        self.assertIn("xcode-select --install", missing)
        self.assertEqual(self.zsh("_ssc_platform=Darwin; _ssc_tip_available no-clt && echo tip").stdout.strip(), "tip")
        (clt / "usr/bin").mkdir(parents=True)
        (clt / "usr/bin/git").write_text("#!/bin/sh\n")
        (clt / "usr/bin/git").chmod(0o755)
        self.assertIn("Command Line Tools are installed", self.zsh("_ssc_platform=Darwin; tips").stdout)
        self.assertEqual(self.zsh("_ssc_platform=Darwin; _ssc_tip_available no-clt && echo tip").stdout.strip(), "")
        self.assertNotIn("Developer tools", self.zsh("_ssc_platform=Linux; tips").stdout)

    # browse and o

    def test_browse_opens_the_default_browser_on_each_platform(self):
        self.install()
        page = self.root / "page.html"
        page.write_text("<p>hi</p>")
        self.tool("uname", 'case "$1" in -s) echo "$SSC_TEST_SYSTEM" ;; *) /usr/bin/uname "$@" ;; esac')
        self.tool("open")
        self.tool("xdg-open")
        self.tool("explorer.exe")
        self.tool("wslpath", 'printf "%s\\n" "C:\\\\fake\\\\$(basename "$2")"')
        cases = [
            ({"SSC_TEST_SYSTEM": "Darwin"}, "open https://example.com"),
            ({"SSC_TEST_SYSTEM": "Linux"}, "xdg-open https://example.com"),
            ({"SSC_TEST_SYSTEM": "Linux", "WSL_DISTRO_NAME": "Ubuntu"}, "explorer.exe https://example.com"),
        ]
        for env, expected in cases:
            with self.subTest(env=env):
                self.log.unlink(missing_ok=True)
                result = self.zsh("browse example.com && browse https://example.com/a", env=env)
                self.assertEqual(result.returncode, 0, result.stderr)
                program, _, arguments = self.calls()[0].partition(" ")
                self.assertEqual(f"{Path(program).name} {arguments}", expected)
                self.assertTrue(self.calls()[1].endswith("https://example.com/a"))
        self.log.unlink()
        self.zsh(f"browse {page}", env={"SSC_TEST_SYSTEM": "Linux"})
        self.assertTrue(self.calls()[0].endswith(f"xdg-open file://{page}"))
        self.log.unlink()
        self.zsh(f"o {page}", env={"SSC_TEST_SYSTEM": "Linux", "WSL_DISTRO_NAME": "Ubuntu"})
        self.assertTrue(self.calls()[0].endswith("explorer.exe C:\\fake\\page.html"), self.calls())
        result = self.zsh("browse", env={"SSC_TEST_SYSTEM": "Linux"})
        self.assertEqual(result.returncode, 2)
        self.assertIn("Usage: browse", result.stderr)

    def test_browse_explains_when_nothing_can_open_it(self):
        self.install()
        self.tool("uname", 'case "$1" in -s) echo Linux ;; *) /usr/bin/uname "$@" ;; esac')
        self.env["PATH"] = f"{self.bin}:/usr/bin:/bin"
        if shutil.which("xdg-open", path=self.env["PATH"]):
            self.skipTest("xdg-open is installed on this system")
        result = self.zsh("browse example.com")
        self.assertEqual(result.returncode, 127)
        self.assertIn("Could not find a program that opens files", result.stderr)

    # myip

    def test_myip_is_main_configuration_and_uses_the_network_only_when_run(self):
        self.install()
        self.tool("curl", 'printf "%s %s\\n" "$0" "$*" >> "$SSC_TEST_LOG"; echo 203.0.113.7')
        self.assertIn("myip", self.aliases())
        self.assertIn("Show your local and public IP address", self.zsh("_ssc_tips_aliases").stdout)
        self.zsh("true")
        self.assertEqual([call for call in self.calls() if "ipify" in call], [])  # Not at startup.
        result = self.zsh("myip")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(len([call for call in self.calls() if "api.ipify.org" in call]), 1)
        lines = result.stdout.splitlines()
        self.assertEqual(lines[1:4], ["󰖩 Network", "─" * 30, lines[3]])
        self.assertTrue(lines[3].startswith("Local IPv4     "))
        self.assertEqual(lines[4], "Public IPv4    203.0.113.7")
        self.assertNotIn("myip", (ROOT / "config/extras.zsh").read_text())

    # ls with eza

    def test_ls_falls_back_to_ls_when_a_newer_eza_rejects_the_options(self):
        # eza 0.23 parses options with clap: exit code 2 and "error: ...".
        self.tool("eza", 'case " $* " in *" -ltr "*) echo "error: invalid value \'r\' for \'--time <FIELD>\'" >&2; exit 2 ;; '
                         '*missing*) echo "\"missing\": No such file or directory (os error 2)" >&2; exit 2 ;; esac; echo eza-listing')
        self.install()
        result = self.zsh(f"ls -ltr {self.root}")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("invalid value", result.stderr)
        self.assertNotIn("eza-listing", result.stdout)  # The system ls listed it.
        result = self.zsh("ls missing")
        self.assertEqual(result.returncode, 2)
        self.assertIn("No such file", result.stderr)
        self.assertEqual(self.zsh("ls").stdout.strip(), "eza-listing")

    @unittest.skipUnless(shutil.which("eza"), "eza is required")
    def test_ls_falls_back_to_ls_for_options_eza_does_not_know(self):
        # The real eza, wherever the host has it (Homebrew on a Mac): PATH is isolated.
        (self.bin / "eza").symlink_to(shutil.which("eza"))
        self.install()
        self.assertEqual(self.zsh("alias ls").stdout.strip(), "ls=_ssc_ls")  # The test really runs eza.
        (self.root / "folder").mkdir()
        (self.root / "folder/file.txt").write_text("x")
        for options in ("-la", "-ltr", "-lrt", "-1"):
            with self.subTest(options=options):
                result = self.zsh(f"ls {options} {self.root / 'folder'}")
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertIn("file.txt", result.stdout)
                self.assertNotIn("eza:", result.stderr)
        result = self.zsh(f"ls {self.root / 'missing'}")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("missing", result.stderr)

    # tips

    def test_tips_lists_active_features_and_remembers_on_and_off(self):
        self.install()
        tips = self.zsh("COLUMNS=100 tips").stdout
        for text in ("Sexy Shell Config", "Aliases", "Keyboard shortcuts", "Your configuration",
                     "Update and restore", "~/.zshrc.local", "Startup screen", "Restart Zsh",
                     "status off", "tips off", "Ctrl+L", "Ctrl+W", "Ctrl+U"):
            self.assertIn(text, tips)
        self.assertIn("Extras", tips)
        self.assertNotIn("\033[", tips)
        # New installations show startup tips, without an icon. The empty line
        # above it only appears below a greeting.
        tip = self.zsh("_ssc_startup_tip").stdout
        self.assertTrue(tip.startswith("SSC Tip: "), repr(tip))
        self.assertTrue(self.zsh("_ssc_greeted=1; _ssc_startup_tip").stdout.startswith("\nSSC Tip: "))
        self.assertIn("More: tips · Disable: tips off · Clear screen: Ctrl+L", self.zsh("COLUMNS=100 _ssc_startup_tip").stdout)
        self.assertNotIn("💡", tip)
        self.assertIn("Startup tips are off", self.zsh("tips off").stdout)
        self.assertEqual(self.zsh("_ssc_startup_tip").stdout, "")
        self.install("update")  # Updates keep the choice.
        self.assertEqual(self.zsh("_ssc_startup_tip").stdout, "")
        self.assertRegex(self.zsh("COLUMNS=100 tips").stdout, r"tips on +Show a short tip again")
        self.zsh("tips on")
        self.assertIn("SSC Tip:", self.zsh("_ssc_startup_tip").stdout)
        result = self.zsh("tips sometimes")
        self.assertEqual(result.returncode, 2)

    def test_startup_tip_fits_narrow_terminals(self):
        self.install()
        for columns in (40, 60, 120):
            with self.subTest(columns=columns):
                for _ in range(8):
                    lines = self.zsh(f"COLUMNS={columns} _ssc_startup_tip").stdout.splitlines()
                    self.assertGreaterEqual(len(lines), 2)
                    self.assertTrue(lines[0].startswith("SSC Tip: "))
                    self.assertIn("Ctrl+L", "".join(lines[1:]))
                    self.assertTrue(all(len(line) <= columns for line in lines), lines)

    def test_sourcing_the_configuration_without_an_interactive_shell_prints_nothing(self):
        self.install()
        fastfetch = self.bin / "fastfetch"
        fastfetch.write_text("#!/bin/sh\necho GREETING\n")
        fastfetch.chmod(0o755)
        output = self.on_terminal([*self.ZSH, "-c", "source ~/.zshrc"], self.env)
        self.assertNotIn(b"GREETING", output)
        self.assertNotIn(b"SSC Tip", output)

    # ec and ssc-restore

    def test_ec_opens_a_private_zshrc_local_and_keeps_what_is_there(self):
        self.install("--no-force-nano")
        local = self.home / ".zshrc.local"
        editor = {"VISUAL": "printf %s", "EDITOR": "printf %s"}
        for alias in ("ec", "zshconfig"):
            local.unlink(missing_ok=True)
            result = self.zsh(alias, env=editor)
            self.assertTrue(result.stdout.startswith(str(local)), result.stdout + result.stderr)
            self.assertIn("Type reload to use your changes.", result.stdout)
            self.assertEqual(local.stat().st_mode & 0o777, 0o600)
            self.assertIn("SSC loads this file last and never changes it", local.read_text())
        local.write_text("alias mine='echo mine'\n")
        self.zsh("ec", env=editor)
        self.assertEqual(local.read_text(), "alias mine='echo mine'\n")
        self.assertEqual(self.zsh("mine").stdout.strip(), "mine")
        local.unlink()
        target = self.root / "shared-settings.zsh"
        target.write_text("# kept elsewhere\n")
        local.symlink_to(target)
        self.zsh("ec", env=editor)
        self.assertTrue(local.is_symlink())
        self.assertEqual(target.read_text(), "# kept elsewhere\n")
        # The managed ~/.zshrc stays untouched, so updates keep working.
        self.install("update")

    def test_ssc_restore_explains_a_missing_installer_copy(self):
        self.install()  # From a checkout: there is no installer copy to run.
        result = self.zsh("ssc-restore")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Run ./install.sh restore in your SSC folder", result.stderr)

    # status on / status off

    def test_status_controls_the_startup_overview_and_still_works_by_hand(self):
        self.install()
        self.tool("fastfetch", 'printf "%s\\n" "fastfetch $*" >> "$SSC_TEST_LOG"')
        off = self.home / "data/ssc/status-off"
        self.assertIn("no longer shows when a terminal opens", self.zsh("status off").stdout)
        self.assertTrue(off.exists())
        self.install("update")  # Updates keep the choice, like tips off.
        self.assertTrue(off.exists())
        # By hand, status still shows the overview and passes arguments on.
        self.assertEqual(self.zsh("status --format json").returncode, 0)
        self.assertTrue(self.calls()[-1].endswith("--format json"), self.calls())
        # NO_COLOR reaches Fastfetch too: a last --pipe true turns its colors off.
        self.zsh("NO_COLOR=1 status")
        self.assertTrue(self.calls()[-1].endswith("--pipe true"), self.calls())
        self.zsh("status")
        self.assertNotIn("--pipe true", self.calls()[-1])
        self.assertIn("status on", self.zsh("COLUMNS=100 tips").stdout)
        self.assertIn("shows again", self.zsh("status on").stdout)
        self.assertFalse(off.exists())
        # The tip and the overview are independent settings.
        self.zsh("tips off")
        self.assertFalse(off.exists())
        self.assertTrue((self.home / "data/ssc/tips-off").exists())

    def test_startup_tip_uses_the_semantic_colors_only_on_a_terminal(self):
        self.install()
        output = self.on_terminal([*self.ZSH, "-ic", "COLUMNS=100 _ssc_startup_tip"],
                                  dict(self.env, TERM="xterm-256color"))
        text = output.decode()
        self.assertIn("\033[38;5;30mtips\033[0m", text)     # A command: the alias color.
        self.assertIn("\033[1;38;5;30mCtrl+L\033[0m", text)  # A key: the shortcut color.
        self.assertIn("\033[38;5;243mMore:", text)          # Explanations in the secondary gray.

    # Updates and backups

    def test_update_from_an_older_release_adds_the_new_files(self):
        self.install()
        state_path = self.home / "data/ssc/state.json"
        state = self.state()
        for target in (".ssc-tips.zsh", ".ssc-extras.zsh"):
            del state[target]
            (self.home / target).unlink()
        state[".zshrc"].pop("extras")
        state_path.write_text(json.dumps(state))
        result = self.install("update")
        self.assertIn("_pre-update", result.stdout)
        self.assertTrue((self.home / ".ssc-tips.zsh").exists())
        self.assertIn("tips", self.zsh("print -r -- ${(k)functions[tips]}").stdout)
        self.install("restore")
        self.assertFalse((self.home / ".ssc-tips.zsh").exists())
        self.assertFalse((self.home / ".ssc-extras.zsh").exists())

    def test_every_update_that_changes_files_gets_its_own_backup(self):
        (self.home / ".zshrc").write_text("# original\n")
        self.install()
        self.install("update", "--extras")
        self.install("update", "--no-extras")
        self.install("update")  # Nothing changes, so no backup.
        names = sorted(path.name for path in (self.home / "SSC Backups").iterdir())
        self.assertEqual(len(names), 3, names)
        self.assertTrue(names[0].endswith("_pre-install"))
        self.assertTrue(all(name.split("_")[-1].startswith("pre-update") for name in names[1:]), names)
        latest = self.home / "SSC Backups" / names[-1]
        self.assertIn("_ssc_extras=yes", (latest / "home/.zshrc").read_text())
        self.assertTrue((latest / "ssc-data/state.json").exists())
        self.assertFalse((latest / "home/.zsh_history").exists())
        self.install("restore")
        self.assertEqual((self.home / ".zshrc").read_text(), "# original\n")

    def test_update_stops_before_any_change_when_the_backup_fails(self):
        self.install()
        before = (self.home / ".zshrc").read_bytes()
        shutil.rmtree(self.home / "SSC Backups")
        (self.home / "SSC Backups").write_text("not a folder")
        result = self.install("update", "--extras", success=False)
        self.assertEqual((self.home / ".zshrc").read_bytes(), before)
        self.assertFalse(self.state()[".zshrc"]["extras"])
        self.assertNotIn("Applying configuration", result.stdout)

    def test_a_changed_managed_file_points_to_zshrc_local(self):
        self.install()
        with (self.home / ".zshrc").open("a") as rc:
            rc.write("alias mine=true\n")
        result = self.install("update", success=False)
        self.assertIn("Move your changes to ~/.zshrc.local", result.stderr)


if __name__ == "__main__":
    unittest.main()
