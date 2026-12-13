"""Shell behavior of an installed configuration: extras, alias priority,
optional tools, browse, tips, ls, updates and backups.

The tests install into a temporary home with --skip-deps and run the real zsh.
Programs such as open, xdg-open or docker are small fakes on PATH.
"""
import fcntl
import json
import os
from pathlib import Path
import platform
import pty
import select
import shutil
import struct
import subprocess
import sys
import tempfile
import termios
import time
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
# Restore asks touch_id.sh about Touch ID for sudo: never the host's /etc/pam.d.
os.environ["SSC_PAM_DIR"] = "/nonexistent/ssc-test-pam.d"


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
                    and not key.startswith(("HOMEBREW_", "SSH_"))}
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

    def on_terminal(self, args, env, columns=None, rows=40):
        """Run with a pseudo-terminal as stdout and stderr and return what it printed.
        The terminal is read while the command runs: output larger than its
        buffer (small on macOS) would otherwise block the command forever.
        With columns, the terminal is that wide (and ROWS high)."""
        master, slave = pty.openpty()
        if columns:
            fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, columns, 0, 0))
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
                          "_ssc_alias reload='echo from extras' # Conflicting reload\n"
                          "_ssc_alias docs='cd ~/Documents' # Same as the main docs\n"
                          "_ssc_alias e=ec # Chain to a main alias\n"
                          "_ssc_alias xs='echo extras only' # Only in extras\n")
        result = self.install("--extras")
        self.assertIn("extras alias 'reload' differs from the main configuration and is skipped", result.stdout)
        self.assertNotIn("'docs'", result.stdout)  # Identical definitions are no conflict.
        self.assertEqual(self.zsh("print -r -- $aliases[reload]").stdout.strip(), "_ssc_command reload")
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
                     "SSC commands", "ssc help", "~/.zshrc.local", "Startup screen", "Restart Zsh",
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
        for command in ("ssc-restore", "ssc restore"):
            result = self.zsh(command)
            self.assertEqual(result.returncode, 1)
            self.assertIn("Run ./install.sh restore in your SSC folder", result.stderr)

    # The ssc namespace and conflict-safe shortcuts (#11)

    SHORTCUTS = {"sexy-shell-config": "function", "ssc": "function", "tips": "function", "aliases": "function",
                 "ssc-update": "function", "ssc-restore": "function", "status": "alias", "ec": "alias",
                 "zshconfig": "alias", "reload": "alias", "gp": "alias", "docs": "alias", "o": "alias",
                 "browse": "alias", "myip": "alias", "ecx": "alias"}

    def kinds(self, names):
        script = "for n in " + " ".join(names) + '; do print -r -- "$n $(whence -w $n)"; done'
        return dict(line.split(" ", 1) for line in self.zsh(script).stdout.splitlines())

    def kind(self, name):
        return self.kinds([name])[name].split(": ", 1)[1]

    def program(self, name, output=None):
        """A program in PATH that only says it ran."""
        self.tool(name, f'echo "program {output or name} $*"')

    def installer_copy(self):
        """A stand-in for the installer copy get.sh keeps: it prints its arguments one per line."""
        installer = self.home / "data/ssc/installer"
        installer.mkdir(parents=True)
        (installer / "install.py").write_text(
            "import sys\nprint('install.py', *(repr(a) for a in sys.argv[1:]))\n"
            "sys.exit(int(__import__('os').environ.get('SSC_TEST_EXIT', '0')))\n")
        (installer / "install.sh").write_text('printf "install.sh"; printf " [%s]" "$@"; echo\n')

    def zsh_with_input(self, script, text):
        return subprocess.run([*self.ZSH, "-ic", script], env=dict(self.env, SSC_TEST_LOG=str(self.log)),
                              input=text, capture_output=True, text=True, timeout=60)

    def test_clean_install_defines_the_namespace_and_every_shortcut_quietly(self):
        self.install()
        kinds = self.kinds(self.SHORTCUTS)
        for name, kind in self.SHORTCUTS.items():
            self.assertEqual(kinds[name], f"{name}: {kind}", name)
        # No question, warning or extra output when a shell starts.
        started = self.zsh("true")
        self.assertEqual((started.stdout, started.stderr), ("", ""))
        for entry in ("ssc", "sexy-shell-config"):
            result = self.zsh(f"COLUMNS=200 {entry} help")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Usage: ssc COMMAND", result.stdout)  # The short form is the one to use.
            for command in ("ssc tips [on|off]", "ssc status [on|off]", "ssc aliases", "ssc edit", "ssc reload",
                            "ssc update [--extras|--no-extras]", "ssc restore", "ssc help",
                            "ssc default-shell [pwsh|zsh|restore]"):
                self.assertIn(command, result.stdout)
            # ssc shell only where PowerShell 7 is there to switch to (#88).
            pwsh = shutil.which("pwsh", path=self.env["PATH"])
            self.assertEqual("ssc shell pwsh|zsh" in result.stdout, bool(pwsh))
            self.assertIn("Shortcut: ec, zshconfig.", result.stdout)
            self.assertNotIn("belongs to something else", result.stdout)
        # Without a command, ssc shows the same help.
        self.assertEqual(self.zsh("COLUMNS=200 ssc").stdout, self.zsh("COLUMNS=200 ssc help").stdout)
        # ssc shell and ssc default-shell (#88): usage, the shell it is in, the
        # installed script (never the real Apple Terminal setting in tests).
        result = self.zsh("ssc shell fish")
        self.assertEqual((result.returncode, result.stderr.strip()), (2, "Usage: ssc shell pwsh or ssc shell zsh"))
        self.assertEqual(self.zsh("ssc shell zsh").stdout.strip(), "This tab is already in Zsh.")
        self.assertTrue((self.home / ".ssc-default-shell.sh").is_file())
        # Help for one command (#94): ssc help TOPIC, ssc TOPIC help and
        # --help give the same text, a shortcut that of its command, and
        # nothing runs: no reload, no editor, no update.
        result = self.zsh("COLUMNS=200 ssc default-shell help")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("ssc default-shell  The shell new terminal tabs start in", result.stdout)
        self.assertIn("ssc default-shell restore", result.stdout)
        for topic, forms in (("tips", "ssc tips on|off"), ("status", "ssc status on|off"),
                             ("logo", "ssc logo background on|off"), ("aliases", "ssc aliases"),
                             ("edit", "ssc edit"), ("reload", "ssc reload"), ("shell", "ssc shell pwsh"),
                             ("update", "ssc update notify [on|off]"), ("restore", "ssc restore --offline"),
                             ("help", "ssc help COMMAND")):
            outputs = set()
            for command in (f"ssc help {topic}", f"ssc {topic} help", f"ssc {topic} --help"):
                result = self.zsh(f"COLUMNS=200 {command}")
                self.assertEqual(result.returncode, 0, command + result.stderr)
                self.assertIn(forms, result.stdout, command)
                outputs.add(result.stdout)
            self.assertEqual(len(outputs), 1, topic)
        for shortcut, topic in (("ec help", "ssc edit"), ("reload --help", "ssc reload"),
                                ("ssc-update help", "ssc update"), ("ssc-restore help", "ssc restore"),
                                ("tips help", "ssc tips")):
            result = self.zsh(f"COLUMNS=200 {shortcut}")
            self.assertEqual(result.returncode, 0, shortcut + result.stderr)
            self.assertIn(f"  {topic}  ", result.stdout, shortcut)
        # ssc shell speed (#72, #109): this Zsh's load time; on/off only a marker.
        result = self.zsh("ssc shell speed")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertRegex(result.stdout, r"^SSC's Zsh configuration loaded in [0-9]+ ms\.$")
        marker = self.home / "data/ssc/shell-speed-zsh"
        self.assertIn("ssc shell speed off", self.zsh("ssc shell speed on").stdout)
        self.assertTrue(marker.exists())
        self.assertEqual(self.zsh("true").stdout, "")  # Not a terminal: no line.
        self.zsh("ssc shell speed off")
        self.assertFalse(marker.exists())
        self.assertEqual(self.zsh("ssc shell speed fast").returncode, 2)
        result = self.zsh("ssc help nosuch")
        self.assertEqual(result.returncode, 2)
        self.assertIn("No help for nosuch.", result.stderr)
        # reload help did not start Zsh again: the line after it runs.
        self.assertIn("still-here", self.zsh("reload help; print -r -- still-here").stdout)
        result = self.zsh("ssc default-shell pwsh")
        self.assertEqual(result.returncode, 3)
        self.assertIn("never change real terminal", result.stderr)
        # ssc default shell is ssc default-shell (#94), also for its help.
        result = self.zsh("ssc default shell pwsh")
        self.assertEqual(result.returncode, 3)
        self.assertIn("never change real terminal", result.stderr)
        self.assertIn("ssc default-shell restore", self.zsh("COLUMNS=200 ssc default shell help").stdout)
        result = self.zsh("ssc default pwsh")
        self.assertEqual(result.returncode, 2)
        self.assertIn("Usage: ssc default shell", result.stderr)
        # An update keeps every shortcut.
        self.install("update")
        self.assertEqual(self.kinds(self.SHORTCUTS), kinds)

    @unittest.skipIf(shutil.which("pwsh", path="/usr/bin:/bin"), "a Linux pwsh keeps its name")
    def test_wsl_switches_to_windows_powershell_and_back_without_stacking(self):
        # #94: in WSL, ssc shell pwsh, ssc pwsh, ssc ps and the bare pwsh open
        # pwsh.exe through interop, never a missing Linux pwsh, and tell it
        # which Zsh to return to. A Zsh that Windows PowerShell started goes
        # back to it (exit) instead of starting another PowerShell.
        self.tool("pwsh.exe", 'printf "pwsh.exe %s|%s|%s\\n" "$*" "$SSC_SHELL_PARENT" "$WSLENV"')
        self.install()
        wsl = {"WSL_DISTRO_NAME": "Debian", "WSLENV": "WT_SESSION:SSC_SHELL_PARENT/u"}
        for command in ("ssc shell pwsh", "ssc pwsh", "ssc ps", "pwsh"):
            result = self.zsh(command, env=wsl)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("pwsh.exe -NoLogo|wsl:Debian|WT_SESSION:SSC_SHELL_PARENT/w", result.stdout, command)
        # Not in WSL: no pwsh shortcut, and Linux's own message.
        self.assertEqual(self.kind("pwsh"), "none")
        result = self.zsh("ssc shell pwsh")
        self.assertIn("PowerShell 7 (pwsh) is not installed.", result.stderr)
        self.assertNotIn("pwsh.exe", result.stdout)
        # Started by Windows PowerShell: back to it, also after a reload-like
        # exec (same PID); a Zsh started from this one does not leave.
        result = self.zsh("ssc pwsh; echo still-here", env=dict(wsl, SSC_SHELL_PARENT="win:4242"))
        self.assertEqual((result.returncode, result.stdout.strip()), (0, ""))
        result = self.zsh("zsh --no-globalrcs -ic 'ssc pwsh' | head -c 300; echo; echo still-here",
                          env=dict(wsl, SSC_SHELL_PARENT="win:4242"))
        self.assertIn("pwsh.exe -NoLogo|wsl:Debian", result.stdout)
        self.assertIn("still-here", result.stdout)
        # The tab's title (#109): Zsh (NAME) again after PowerShell, and once
        # before the first prompt of a Zsh that Windows' PowerShell started;
        # only on a terminal, never into a pipe or file.
        self.assertNotIn("\x1b]0;", self.zsh("ssc pwsh", env=wsl).stdout)
        output = self.on_terminal([*self.ZSH, "-ic", "ssc pwsh"], dict(self.env, **wsl))
        self.assertIn(b"pwsh.exe -NoLogo", output)
        self.assertTrue(output.endswith(b"\x1b]0;Zsh (Debian)\x07"), output)
        hooks = "print -r -- ${precmd_functions[(r)_ssc_title_once]:-none}"
        self.assertEqual(self.zsh(hooks, env=wsl).stdout.strip(), "none")
        self.assertEqual(self.zsh(hooks, env=dict(wsl, SSC_SHELL_PARENT="win:4242")).stdout.strip(), "_ssc_title_once")
        output = self.on_terminal([*self.ZSH, "-ic", "_ssc_title_once; print -r -- ${precmd_functions[(r)_ssc_title_once]:-gone}"],
                                  dict(self.env, **wsl, SSC_SHELL_PARENT="win:4242"))
        self.assertIn(b"\x1b]0;Zsh (Debian)\x07gone", output)
        # Without interop: the reason, not "not installed".
        (self.bin / "pwsh.exe").unlink()
        result = self.zsh("ssc pwsh", env=wsl)
        self.assertEqual(result.returncode, 1)
        self.assertIn("pwsh.exe) is not reachable from Debian", result.stderr)

    def test_wsl_chooses_windows_or_local_powershell_on_request(self):
        # #94: in WSL, ssc pwsh opens Windows' PowerShell 7 unless asked or
        # set otherwise for this distribution; local is never a silent fallback.
        self.tool("pwsh.exe", 'printf "pwsh.exe %s|%s\\n" "$*" "$SSC_SHELL_PARENT"')
        self.tool("pwsh", 'printf "local pwsh %s|%s\\n" "$*" "$SSC_SHELL_PARENT"')
        self.install()
        wsl = {"WSL_DISTRO_NAME": "Debian"}
        self.assertIn("pwsh.exe -NoLogo|wsl:Debian", self.zsh("ssc pwsh", env=wsl).stdout)
        self.assertIn("local pwsh -NoLogo|", self.zsh("ssc pwsh local", env=wsl).stdout)
        self.assertIn("local pwsh -NoLogo|", self.zsh("ssc shell pwsh local", env=wsl).stdout)
        self.assertIn("pwsh.exe -NoLogo", self.zsh("ssc pwsh win", env=wsl).stdout)
        # A preference only saves; it starts nothing.
        result = self.zsh("ssc pwsh --default local", env=wsl)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("local pwsh", result.stdout)
        self.assertEqual((self.home / "data/ssc/pwsh-target").read_text().strip(), "local")
        self.assertIn("installed in Debian", self.zsh("ssc pwsh --default", env=wsl).stdout)
        self.assertIn("local pwsh -NoLogo|", self.zsh("ssc pwsh", env=wsl).stdout)
        self.assertIn("pwsh.exe -NoLogo", self.zsh("ssc pwsh win", env=wsl).stdout)
        self.assertIn("on Windows", self.zsh("ssc pwsh --reset-default", env=wsl).stdout)
        self.assertFalse((self.home / "data/ssc/pwsh-target").exists())
        self.assertIn("pwsh.exe -NoLogo", self.zsh("ssc pwsh", env=wsl).stdout)
        # The short forms, where free; the same handler.
        self.assertIn("function", self.zsh("whence -w pwshl pwshdl pwshrd", env=wsl).stdout)
        self.assertIn("local pwsh -NoLogo|", self.zsh("pwshl", env=wsl).stdout)
        self.zsh("pwshdl", env=wsl)
        self.assertTrue((self.home / "data/ssc/pwsh-target").exists())
        self.zsh("pwshrd", env=wsl)
        self.assertFalse((self.home / "data/ssc/pwsh-target").exists())
        for bad in ("ssc pwsh mac", "ssc pwsh --default mac", "ssc pwsh local extra"):
            self.assertEqual(self.zsh(bad, env=wsl).returncode, 2, bad)
        # Outside WSL: no short forms, and win/local are refused.
        self.assertEqual(self.kind("pwshl"), "none")
        result = self.zsh("ssc pwsh local")
        self.assertEqual(result.returncode, 2)
        self.assertIn("are for WSL", result.stderr)
        # Local, when there is none: the reason, never Windows' instead.
        (self.bin / "pwsh").unlink()
        result = self.zsh("ssc pwsh local", env=wsl)
        self.assertEqual(result.returncode, 1)
        self.assertNotIn("pwsh.exe", result.stdout)
        self.assertIn("not installed in Debian", result.stderr)
        self.assertEqual(self.zsh("ssc pwsh --default local", env=wsl).returncode, 1)
        self.assertFalse((self.home / "data/ssc/pwsh-target").exists())

    # WSL is Linux; macOS's ps names a script's interpreter, not the script.
    @unittest.skipUnless(sys.platform.startswith("linux"), "a parent named pwsh needs Linux's process names")
    def test_wsl_goes_back_to_the_powershell_it_came_from_unless_another_is_typed(self):
        # #94: a Zsh that a PowerShell started goes back to it on ssc pwsh,
        # whatever the saved choice; only a target typed now opens another.
        self.tool("pwsh.exe", 'printf "pwsh.exe %s\\n" "$*"')
        self.tool("pwsh", 'printf "local pwsh %s\\n" "$*"')
        self.install()
        wsl = {"WSL_DISTRO_NAME": "Debian"}
        # A parent process named pwsh that started this Zsh, as SSC does.
        parent = self.home / "parent" / "pwsh"
        parent.parent.mkdir()
        parent.write_text('#!/bin/sh\nSSC_SHELL_PARENT=$$ zsh --no-globalrcs -ic "$1"\necho "back:$?"\n')
        parent.chmod(0o755)

        def from_local(command):
            return subprocess.run([parent, command], env=dict(self.env, **wsl), stdin=subprocess.DEVNULL,
                                  capture_output=True, text=True, timeout=60)
        result = from_local("ssc pwsh; echo still-here")
        self.assertEqual(result.stdout.strip(), "back:0", result.stderr)
        self.assertIn("pwsh.exe -NoLogo", from_local("ssc pwsh win").stdout)
        # Started by Windows' PowerShell, with local saved: back to Windows'.
        self.zsh("ssc pwsh --default local", env=wsl)
        windows = dict(wsl, SSC_SHELL_PARENT="win:4242")
        result = self.zsh("ssc pwsh; echo still-here", env=windows)
        self.assertEqual((result.returncode, result.stdout.strip()), (0, ""))
        self.assertIn("local pwsh -NoLogo", self.zsh("ssc pwsh local", env=windows).stdout)

    def test_wsl_opens_another_distribution_by_its_name(self):
        # #94: ssc NAME in WSL opens SSC's Zsh in that distribution, after
        # checking SSC there; any other unknown name stays an error.
        self.tool("wsl.exe", """
printf "wsl.exe %s\\n" "$*" >> "$SSC_TEST_LOG"
case "$1" in
  --list) printf 'D\\000e\\000b\\000i\\000a\\000n\\000\\r\\000\\n\\000U\\000b\\000u\\000n\\000t\\000u\\000\\r\\000\\n\\000' ;;
  --distribution) [ "$2" = Ubuntu ] && [ "$3" = --exec ] && [ "$4" = /bin/sh ] && exit 1; exit 0 ;;
esac""")
        self.install()
        wsl = {"WSL_DISTRO_NAME": "Debian"}
        result = self.zsh("ssc debian", env=wsl)
        self.assertEqual(result.stdout.strip(), "This tab is already in Debian.")
        result = self.zsh("ssc ubuntu", env=wsl)
        self.assertEqual(result.returncode, 1)
        self.assertIn("SSC's Zsh is not set up in Ubuntu", result.stderr)
        result = self.zsh("ssc fedora", env=wsl)
        self.assertEqual(result.returncode, 2)
        self.assertIn("no WSL distribution has that name", result.stderr)
        self.assertNotIn("wsl.exe --distribution Ubuntu --cd", "\n".join(self.calls()))
        # Outside WSL, an unknown command never asks WSL.
        self.log.unlink()
        self.assertEqual(self.zsh("ssc debian").returncode, 2)
        self.assertEqual(self.calls(), [])

    def test_taken_names_keep_their_owner_and_the_namespace_still_works(self):
        self.program("ec")            # A program in PATH.
        self.program("gp")
        (self.home / ".zshrc.local").write_text(
            "alias tips='echo my tips'\n"                 # A user alias.
            "reload() { echo my reload }\n"               # A user function.
            "ssc_skip_shortcuts=(docs)\n")                # A shortcut turned off.
        self.install("--no-force-nano")  # So that ssc edit uses VISUAL below.
        self.assertEqual(self.zsh("tips").stdout.strip(), "my tips")
        self.assertEqual(self.zsh("reload").stdout.strip(), "my reload")
        self.assertEqual(self.zsh("ec").stdout.strip(), "program ec")
        self.assertEqual(self.zsh("gp").stdout.strip(), "program gp")
        self.assertEqual(self.kind("docs"), "none")
        # The namespace runs SSC's commands all the same.
        self.assertIn("Sexy Shell Config", self.zsh("COLUMNS=100 ssc tips").stdout)
        result = self.zsh("ssc edit", env={"VISUAL": "printf %s", "EDITOR": "printf %s"})
        self.assertTrue(result.stdout.startswith(str(self.home / ".zshrc.local")), result.stdout)
        # Messages name what works here: reload is taken, so ssc reload.
        self.assertIn("Type ssc reload to use your changes.", result.stdout)
        help_text = self.zsh("COLUMNS=200 ssc help").stdout
        self.assertIn("Shortcut: zshconfig. ec: the name belongs to something else here.", help_text)
        self.assertIn("tips: the name belongs to something else here.", help_text)
        tips = self.zsh("COLUMNS=200 ssc tips").stdout
        self.assertIn("Open it with: zshconfig", tips)
        self.assertIn("ssc tips off", tips)
        self.assertNotIn(" ec ", tips)  # Not in the alias table: ec runs the program.
        footer = self.zsh("COLUMNS=100 _ssc_startup_tip").stdout
        self.assertIn("More: ssc tips · Disable: ssc tips off", footer)
        # The startup tip never suggests a name that is taken here.
        self.assertEqual(self.zsh("_ssc_tip_available cmd:docs || echo no").stdout.strip(), "no")
        self.assertEqual(self.zsh("_ssc_tip_available cmd:gp || echo no").stdout.strip(), "no")
        self.assertEqual(self.zsh("_ssc_tip_available cmd:o && echo yes").stdout.strip(), "yes")
        # The startup tip comes before the shortcuts are set up, even before most are
        # recorded: then a name counts as SSC's while it is free so far.
        early = 'unalias o; _ssc_owned=() _ssc_wanted=() _ssc_registered=0; '
        self.assertEqual(self.zsh(early + "_ssc_tip_available cmd:o && echo yes").stdout.strip(), "yes")
        self.assertEqual(self.zsh(early + "_ssc_tip_available cmd:gp || echo no").stdout.strip(), "no")
        # Builtins and reserved words are never used for a shortcut, and no warning at startup.
        self.assertEqual(self.zsh("for n in echo cd if time; do _ssc_free $n && print $n; done").stdout, "")
        self.assertEqual(self.zsh("true").stderr, "")

    def test_plugins_keep_their_aliases_and_functions(self):
        # A stand-in for Oh My Zsh: it loads before SSC's shortcuts are set up.
        omz = self.home / "data/ssc/oh-my-zsh"
        omz.mkdir(parents=True)
        (omz / "oh-my-zsh.sh").write_text("alias o='echo plugin o'\nd() { echo plugin d }\nalias gp='git push'\n")
        self.program("docker")
        self.install("--extras")
        self.assertEqual(self.zsh("o").stdout.strip(), "plugin o")
        self.assertEqual(self.zsh("d").stdout.strip(), "plugin d")  # Not the extras alias for docker.
        self.assertEqual(self.zsh("dps").stdout.strip(), "program docker ps")
        table = self.zsh("COLUMNS=120 aliases").stdout
        self.assertNotIn("Open a file, folder or URL", table)  # o is the plugin's here.
        self.assertNotIn("Run Docker", table)
        self.assertIn("Push commits to your Git remote", table)  # The same gp as SSC's.

    def test_unalias_in_zshrc_local_still_turns_shortcuts_off(self):
        # Earlier versions defined the shortcuts before ~/.zshrc.local, where unalias removed them.
        omz = self.home / "data/ssc/oh-my-zsh"
        omz.mkdir(parents=True)
        (omz / "oh-my-zsh.sh").write_text("alias gp='git push'\nalias gst='git status'\n")
        self.install()
        (self.home / ".zshrc.local").write_text(
            "unalias gp docs\nunalias -- o\nunalias gst\nalias ll2=x\nunalias ll2\nssc_skip_shortcuts+=(myip)\n"
            "alias mine=yes\n")
        result = self.zsh("whence -w unalias")
        self.assertEqual((result.stdout.strip(), result.stderr), ("unalias: builtin", ""))
        self.assertEqual(self.kinds(["gp", "docs", "o", "gst", "ll2", "myip", "browse", "mine"]),
                         {"gp": "gp: none", "docs": "docs: none", "o": "o: none", "gst": "gst: none",
                          "ll2": "ll2: none", "myip": "myip: none", "browse": "browse: alias",
                          "mine": "mine: alias"})
        # Only for the time ~/.zshrc.local loads: a stale unalias elsewhere fails as usual.
        self.assertIn("no such hash table element: nothing", self.zsh("unalias nothing").stderr)
        # An unalias function of the user's own is kept.
        (self.home / ".zshrc.local").write_text("unalias() { echo my unalias }\n")
        self.assertEqual(self.zsh("unalias gp").stdout.strip(), "my unalias")

    def fake_plugin(self, text):
        """A stand-in for Oh My Zsh: it loads before ~/.zshrc.local and SSC's shortcuts."""
        omz = self.home / "data/ssc/oh-my-zsh"
        omz.mkdir(parents=True, exist_ok=True)
        (omz / "oh-my-zsh.sh").write_text(text)

    def test_startup_tip_skips_names_that_zshrc_local_or_its_plugins_take(self):
        # The tip comes before plugins and ~/.zshrc.local load (for the instant prompt).
        (self.home / "plugin.zsh").write_text("alias myip='echo plugin myip'\n")
        (self.home / ".zshrc.local").write_text(
            "alias reload='echo mine'\nbrowse() { echo mine }\nunalias docs\nalias e=ec\n"
            f"source {self.home / 'plugin.zsh'}\n")
        self.install()
        # As it is when the tip is chosen: none of the later definitions exist yet.
        early = ("_ssc_release; unalias reload myip e; unfunction browse; _ssc_registered=0; "
                 "unset _ssc_local_lines _ssc_last_taken; ")
        check = 'for n in reload browse docs ec myip o; do _ssc_tip_available cmd:$n && print -r -- $n; done'
        # The first shell already reads ~/.zshrc.local without running it; only names a plugin
        # loaded from there takes are known from the shell before (here, the install's).
        self.assertEqual(self.zsh(early + check).stdout.split(), ["o"])
        self.assertIn("myip", (self.home / "data/ssc/shortcuts-taken").read_text().split())
        # Without those lines, the names are SSC's again, and the tip may suggest them.
        (self.home / ".zshrc.local").write_text("")
        self.zsh("true")  # A shell that saves the names taken now.
        self.assertEqual(self.zsh(early.replace(" myip e;", ";").replace("unalias reload", "true")
                                  .replace("unfunction browse", "true") + check).stdout.split(),
                         ["reload", "browse", "docs", "ec", "myip", "o"])

    def test_startup_tips_can_suggest_pwd_for_the_full_path(self):
        # #110: the prompt shortens the path; pwd, Zsh's own command, shows it whole.
        self.install()
        result = self.zsh('for e in $_ssc_tip_list; do [[ $e == *" pwd "* ]] && _ssc_tip_available ${e%%|*} && print -r -- ${e#*|}; done')
        self.assertEqual(result.stdout.strip(), "Type pwd to see your full current path, even when the prompt shortens it.")

    def test_the_taken_names_file_is_never_written_through_a_link_or_read_from_a_fifo(self):
        self.install()
        (self.home / ".zshrc.local").write_text("alias reload='echo mine'\n")
        taken = self.home / "data/ssc/shortcuts-taken"
        taken.unlink(missing_ok=True)
        victim = self.root / "victim"
        victim.write_text("keep\n")
        taken.symlink_to(victim)
        self.assertEqual(self.zsh("true").returncode, 0)
        self.assertEqual(victim.read_text(), "keep\n")
        taken.unlink()
        os.mkfifo(taken)  # Reading it would wait for a writer forever.
        result = self.zsh("_ssc_taken_before reload; print done")
        self.assertEqual(result.stdout.split()[-1:], ["done"])
        taken.unlink()
        # A plain file is replaced as a whole, with the names taken now.
        self.zsh("true")
        self.assertTrue(taken.is_file() and not taken.is_symlink())
        self.assertIn("reload", taken.read_text().split())
        self.assertEqual([p.name for p in taken.parent.glob("shortcuts-taken.*")], [])

    def test_extras_suffix_aliases_keep_existing_ones(self):
        self.fake_plugin("alias -s md=glow\n")
        self.install("--extras")
        self.assertEqual(self.zsh("print -r -- $saliases[md] $saliases[json]").stdout.split(),
                         ["glow", "_ssc_edit"])
        # unalias -s in ~/.zshrc.local, from earlier versions, turns one off without an error.
        (self.home / ".zshrc.local").write_text("unalias -s json\n")
        result = self.zsh("print -r -- ${saliases[json]-none} $saliases[html]")
        self.assertEqual((result.stdout.split(), result.stderr), (["none", "_ssc_edit"], ""))

    def test_unalias_shim_leaves_an_existing_unalias_function_alone(self):
        self.fake_plugin("unalias() { print -r -- \"plugin unalias $*\" }\n")
        self.install()
        (self.home / ".zshrc.local").write_text("unalias gp\n")
        result = self.zsh("whence -w unalias; unalias x")
        self.assertEqual(result.stdout.split("\n")[:3], ["plugin unalias gp", "unalias: function",
                                                         "plugin unalias x"])

    def test_sourcing_zshrc_again_starts_from_a_clean_registry(self):
        self.install()
        local = self.home / ".zshrc.local"
        local.write_text("ssc_skip_shortcuts+=(gp)\nunalias docs\n")
        script = ('print -r -- "1 $(whence -w gp docs)"; '
                  f"print -r -- 'o() {{ echo my o }}' >| {local}; source ~/.zshrc; "
                  'print -r -- "2 $(whence -w gp docs o)"; print -r -- "skip $ssc_skip_shortcuts"; eval o')  # eval: parsed after the source
        result = self.zsh(script)
        self.assertEqual(result.stderr, "")
        self.assertEqual(result.stdout.splitlines(),
                         ["1 gp: none", "docs: none", "2 gp: alias", "docs: alias", "o: function",
                          "skip ", "my o"])

    def test_names_defined_between_plugins_and_zshrc_local_win_over_shortcuts(self):
        # Issue #10 will source imported aliases at this point: after plugins, before
        # ~/.zshrc.local. A plugin file stands in for it here.
        self.fake_plugin("alias tips='echo imported tips'\nalias gp='echo imported gp'\n")
        self.install()
        (self.home / ".zshrc.local").write_text("alias gp='echo local gp'\n")
        for script in ("", "source ~/.zshrc; "):
            with self.subTest(script=script):
                self.assertEqual(self.zsh(script + "tips; gp; ssc tips off").stdout.splitlines(),
                                 ["imported tips", "local gp",
                                  "Startup tips are off. Turn them back on with: ssc tips on"])

    def test_imported_aliases_win_over_plugins_and_shortcuts_and_lose_to_zshrc_local(self):
        self.fake_plugin("alias gst='git status'\nalias gd='git diff'\n")
        (self.home / ".zshrc").write_text("alias gst='git status -sb'\nalias reload='echo mine'\n"
                                          "alias gd='git diff --stat'\n")
        (self.home / ".zshrc.local").write_text("alias gd='echo local'\n")
        self.install("--import-aliases")
        for script in ("", "source ~/.zshrc; "):
            with self.subTest(script=script):
                result = self.zsh(script + 'print -r -- "$aliases[gst]|$aliases[reload]|$aliases[gd]"')
                self.assertEqual(result.stdout.strip(), "git status -sb|echo mine|echo local")
        # The startup tip, which comes before the file loads, does not suggest reload.
        early = "_ssc_release; unalias reload; _ssc_registered=0; unset _ssc_local_lines _ssc_last_taken; "
        (self.home / "data/ssc/shortcuts-taken").unlink()
        self.assertEqual(self.zsh(early + "_ssc_tip_available cmd:reload || echo no").stdout.strip(), "no")

    def test_a_function_in_zshrc_local_wins_over_an_alias_of_the_same_name(self):
        # An alias defined before ~/.zshrc.local would turn its ll() { ... } into a parse error.
        (self.home / ".zshrc").write_text("alias ll='ls -la'\n")
        (self.home / ".zshrc.local").write_text("ll() { echo my ll }\nls () { echo my ls }\n")
        self.program("eza")
        self.install("--import-aliases")
        for script in ("", "source ~/.zshrc; "):
            with self.subTest(script=script):
                result = self.zsh(script + "eval ll; eval ls")
                self.assertEqual((result.stdout.split("\n")[:2], result.stderr), (["my ll", "my ls"], ""))

    def test_an_import_file_that_is_a_link_or_writable_by_others_is_not_loaded(self):
        self.install()
        imported = self.home / ".ssc-imported-aliases.zsh"
        elsewhere = self.home / "elsewhere.zsh"
        elsewhere.write_text("alias linked=yes\n")
        imported.symlink_to(elsewhere)
        self.assertEqual(self.zsh("print -r -- ${aliases[linked]-none}").stdout.strip(), "none")
        imported.unlink()
        imported.write_text("alias shared=yes\n")
        imported.chmod(0o666)
        self.assertEqual(self.zsh("print -r -- ${aliases[shared]-none}").stdout.strip(), "none")
        imported.chmod(0o600)
        self.assertEqual(self.zsh("print -r -- ${aliases[shared]-none}").stdout.strip(), "yes")

    def test_occupied_ssc_and_long_form_names(self):
        self.program("ssc", "stata-ssc")
        self.install()
        self.assertEqual(self.zsh("ssc help").stdout.strip(), "program stata-ssc help")
        result = self.zsh("COLUMNS=100 sexy-shell-config help")
        self.assertIn("Usage: sexy-shell-config COMMAND", result.stdout)
        self.assertIn("sexy-shell-config edit", result.stdout)
        self.assertEqual(self.zsh("tips off").stdout.strip(),
                         "Startup tips are off. Turn them back on with: tips on")
        # Both names taken: _ssc_command, which SSC always defines, still works.
        self.program("sexy-shell-config")
        (self.home / ".zshrc.local").write_text("alias tips='echo my tips'\n")
        result = self.zsh("COLUMNS=100 _ssc_command help")
        self.assertIn("Usage: _ssc_command COMMAND", result.stdout)
        self.assertIn("Both ssc and sexy-shell-config belong to other commands here, so use _ssc_command.",
                      result.stdout)
        self.assertIn("More: _ssc_command tips · Disable: _ssc_command tips off",
                      self.zsh("_ssc_command tips on >/dev/null; COLUMNS=100 _ssc_startup_tip").stdout)
        self.assertIn("Restore your original shell", self.zsh("_ssc_tips_welcome ssc-restore").stdout)
        self.assertIn("ssc-restore", self.zsh("_ssc_tips_welcome ssc-restore").stdout)  # ssc-restore is free.

    def test_a_program_installed_later_gets_its_name_back(self):
        self.install()
        script = ('print -r -- "before: $(whence -w tips)"; '
                  f'print -rl -- \'#!/bin/sh\' \'echo program tips\' > {self.bin}/tips; chmod +x {self.bin}/tips; '
                  'rehash; print -r -- "same shell: $(whence -w tips)"; '
                  'alias gp="echo typed by hand"; '
                  'source ~/.zshrc; print -r -- "after source: $(whence -w tips)"; tips; '
                  'print -r -- "gp: $aliases[gp]"; ssc tips off')
        lines = self.zsh(script).stdout.splitlines()
        self.assertEqual(lines[0], "before: tips: function")
        self.assertEqual(lines[1], "same shell: tips: function")  # Until Zsh loads its settings again.
        self.assertEqual(lines[2], "after source: tips: command")
        self.assertEqual(lines[3], "program tips")
        self.assertEqual(lines[4], "gp: echo typed by hand")  # A definition SSC did not make stays.
        self.assertIn("Turn them back on with: ssc tips on", lines[5])
        self.assertEqual(self.kind("tips"), "command")  # And in every new shell.

    def test_a_wrong_update_option_shows_the_ssc_update_usage(self):
        self.install()
        installer = self.home / "data/ssc/installer"
        installer.mkdir(parents=True)
        for module in self.repo.glob("*.py"):
            shutil.copy(module, installer / module.name)
        result = self.zsh("ssc update --bogus")
        self.assertEqual(result.returncode, 2)
        self.assertIn("SSC update: unrecognized arguments: --bogus", result.stderr)
        self.assertIn("Usage: ssc update [--extras|--no-extras]", result.stderr)
        self.assertNotIn("install.py", result.stderr)
        self.assertNotIn("Type reload", result.stdout)

    def test_commands_forward_arguments_and_exit_codes_exactly(self):
        self.installer_copy()
        self.install()
        for command in ("ssc update", "ssc-update", "sexy-shell-config update"):
            with self.subTest(command=command):
                result = self.zsh(f"{command} 'two words' '' --extras")
                self.assertEqual(result.stdout.splitlines()[0],
                                 "install.py 'update' '--yes' 'two words' '' '--extras'")
                self.assertIn("Type reload to load the change.", result.stdout)
                failed = self.zsh(f"{command} --extras", env={"SSC_TEST_EXIT": "3"})
                self.assertEqual(failed.returncode, 3)
                self.assertNotIn("Type reload", failed.stdout)
        for command in ("ssc restore", "ssc-restore"):
            with self.subTest(command=command):
                result = self.zsh_with_input(f"{command} 'a b' --x", "y\n")
                # macOS adds --macos-terminal after --yes.
                self.assertRegex(result.stdout, r"install\.sh \[restore\] \[--yes\] (\[--macos-terminal\] )?\[a b\] \[--x\]\n")
                declined = self.zsh_with_input(command, "\n")
                self.assertEqual(declined.returncode, 1)
                self.assertIn("Canceled.", declined.stdout)
                self.assertNotIn("install.sh [", declined.stdout)
        self.tool("fastfetch", 'printf "%s\\n" "fastfetch $*" >> "$SSC_TEST_LOG"')
        for command in ("ssc status", "status"):
            self.zsh(f"{command} --format 'json x'")
            self.assertTrue(self.calls()[-1].endswith("--format json x"), self.calls())
        for command in ("ssc reload", "reload"):
            result = self.zsh(f"{command} -c 'print -r -- reloaded \"$1\"' arg0 'one two'")
            self.assertEqual(result.stdout.strip(), "reloaded one two")
        for command in ("ssc tips sometimes", "tips sometimes"):
            result = self.zsh(command)
            self.assertEqual(result.returncode, 2)
            self.assertIn("Usage: tips, tips on, or tips off", result.stderr)

    def test_unsupported_commands_are_rejected_and_run_nothing(self):
        self.installer_copy()
        self.install()
        for command in ("ssc install", "ssc install oh-my-zsh", "sexy-shell-config install", "_ssc_command install"):
            with self.subTest(command=command):
                result = self.zsh(command)
                self.assertEqual(result.returncode, 2)
                self.assertIn("ssc install is not an SSC command", result.stderr)
                self.assertIn("to update it, run: ssc-update", result.stderr)
                self.assertNotIn("install.py", result.stdout)
        for command in ("ssc frobnicate", "ssc Tips", "ssc --frobnicate", "ssc ''"):
            with self.subTest(command=command):
                result = self.zsh(command)
                self.assertEqual(result.returncode, 2)
                self.assertIn("Unknown SSC command", result.stderr)
                self.assertIn("run: ssc help", result.stderr)

    def test_installer_and_backups_name_commands_that_work(self):
        self.program("ssc-restore")
        self.program("status")
        self.program("fastfetch")  # The overview rows need it.
        self.install()
        welcome = self.zsh("COLUMNS=100 _ssc_tips_welcome ssc-restore").stdout
        self.assertIn("ssc restore", welcome)
        self.assertIn("ssc status off", welcome)
        self.assertIn("tips off", welcome)
        # The optional parts that exist, in one line, while Extras are off (#108).
        self.assertIn("Optional: Extras are more shortcuts, not programs (ssc-update --extras turns them on, ecx lists them)", welcome)
        self.assertIn("--with-tools", welcome)
        self.assertNotIn("Optional: Extras", self.zsh("_ssc_extras=yes; COLUMNS=100 _ssc_tips_welcome ssc-restore").stdout)
        # The installer from a checkout names its own install.sh, whatever the shortcuts.
        self.assertIn("/install.sh restore", self.install().stdout)
        readme = next((self.home / "SSC Backups").glob("*_pre-install")).joinpath("README.txt").read_text()
        self.assertIn("install.sh restore", readme)

    # logo color on / logo color off (#9)

    def logo(self, script, os_release=None, platform="Linux", env=None):
        """Run SCRIPT after pointing SSC at an os-release file with this content."""
        path = self.root / "os-release"
        path.unlink(missing_ok=True)
        if os_release is not None:
            path.write_text(os_release)
        return self.zsh(f"_ssc_platform={platform} _ssc_os_release={path}; {script}", env)

    def test_the_logo_color_comes_from_the_distribution_with_a_monochrome_fallback(self):
        self.install()
        colors = "_ssc_logo_colors; print -r -- $REPLY"
        for content, expected in (
                ('NAME="Ubuntu"\nID=ubuntu\nID_LIKE=debian\n', "232 166"),
                ('PRETTY_NAME="Debian GNU/Linux 13 (trixie)"\nID="debian"\n', "231 161"),
                ("ID=linuxmint\nID_LIKE=ubuntu\n", "232 7"),  # Its own icon: not Ubuntu's color.
                ("ID=fedora\n", "232 7"), ("ID=mono\n", "232 7"), ("ID=\n", "232 7"),
                ("NAME=nothing\n", "232 7"), (None, "232 7")):
            with self.subTest(content=content):
                self.assertEqual(self.logo(colors, content).stdout.strip(), expected)
        # macOS keeps its look; NO_COLOR keeps the icon monochrome.
        self.assertEqual(self.logo(colors, "ID=ubuntu\n", platform="Darwin").stdout.strip(), "232 7")
        self.assertEqual(self.logo(colors, "ID=ubuntu\n", env={"NO_COLOR": "1"}).stdout.strip(), "232 7")
        # The monochrome pair is the one ~/.p10k.zsh sets.
        p10k = (self.home / ".p10k.zsh").read_text()
        self.assertIn("POWERLEVEL9K_OS_ICON_FOREGROUND=232\n", p10k)
        self.assertIn("POWERLEVEL9K_OS_ICON_BACKGROUND=7\n", p10k)

    def test_a_new_system_needs_only_an_entry(self):
        self.install()
        script = "_ssc_logo_pairs[fedora]='231 25'; _ssc_logo_colors; print -r -- $REPLY"
        self.assertEqual(self.logo(script, "ID=fedora\n").stdout.strip(), "231 25")
        script = "_ssc_logo_pairs[darwin]='231 25'; _ssc_logo_colors; print -r -- $REPLY"
        self.assertEqual(self.logo(script, platform="Darwin").stdout.strip(), "231 25")

    def test_logo_color_off_and_on_are_remembered_and_leave_your_own_colors(self):
        self.install()
        show = "; _ssc_logo_apply; print -r -- $POWERLEVEL9K_OS_ICON_FOREGROUND $POWERLEVEL9K_OS_ICON_BACKGROUND"
        mono = "POWERLEVEL9K_OS_ICON_FOREGROUND=232 POWERLEVEL9K_OS_ICON_BACKGROUND=7"
        self.assertEqual(self.logo(mono + show, "ID=ubuntu\n").stdout.split(), ["232", "166"])
        result = self.logo(mono + "; logo color off" + show, "ID=ubuntu\n")
        self.assertIn("monochrome now", result.stdout)
        self.assertEqual(result.stdout.split()[-2:], ["232", "7"])
        self.assertTrue((self.home / "data/ssc/logo-color-off").is_file())
        # Remembered by the next shells, and said by `logo color`.
        self.assertEqual(self.logo(mono + show, "ID=ubuntu\n").stdout.split(), ["232", "7"])
        self.assertIn("To color it, run: logo color on", self.zsh("logo color").stdout)
        result = self.logo("POWERLEVEL9K_OS_ICON_FOREGROUND=232 POWERLEVEL9K_OS_ICON_BACKGROUND=166; "
                           "ssc logo color on" + show, "ID=ubuntu\n")
        self.assertIn("distribution's color", result.stdout)
        self.assertEqual(result.stdout.split()[-2:], ["232", "166"])
        self.assertFalse((self.home / "data/ssc/logo-color-off").exists())
        # Colors of your own in ~/.p10k.zsh stay, whatever the setting.
        result = self.logo("POWERLEVEL9K_OS_ICON_FOREGROUND=15 POWERLEVEL9K_OS_ICON_BACKGROUND=4; "
                           "logo color off" + show, "ID=ubuntu\n")
        self.assertIn("keeps them", result.stdout)
        self.assertEqual(result.stdout.split()[-2:], ["15", "4"])
        self.assertEqual(self.zsh("logo colour").returncode, 2)
        # Bare logo (#109): both settings and how to change them, no usage error.
        bare = self.zsh("logo")
        self.assertEqual(bare.returncode, 0, bare.stderr)
        self.assertIn("logo color", bare.stdout)
        self.assertIn("Logo background:", bare.stdout)

    def test_logo_color_says_monochrome_while_no_color_is_set(self):
        self.install()
        no_color = {"NO_COLOR": "1"}
        result = self.logo("logo color", "ID=ubuntu\n", env=no_color)
        self.assertIn("monochrome because NO_COLOR is set", result.stdout)
        self.assertNotIn("logo has its Linux distribution's color where SSC knows it. To turn", result.stdout)
        result = self.logo("logo color on", "ID=ubuntu\n", env=no_color)
        self.assertIn("stays monochrome while NO_COLOR is set", result.stdout)
        self.assertFalse((self.home / "data/ssc/logo-color-off").exists())
        # Without NO_COLOR, as before.
        self.assertIn("To turn that off, run: logo color off", self.logo("logo color", "ID=ubuntu\n").stdout)

    def test_logo_background_preference_keeps_monochrome_custom_colors_and_persists(self):
        self.install()
        mono = "POWERLEVEL9K_OS_ICON_FOREGROUND=232 POWERLEVEL9K_OS_ICON_BACKGROUND=7; "
        show = "; print -r -- $POWERLEVEL9K_OS_ICON_FOREGROUND $POWERLEVEL9K_OS_ICON_BACKGROUND"
        result = self.logo(mono + "ssc logo background off" + show, "ID=ubuntu\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.split()[-2:], ["166", "232"])
        self.assertTrue((self.home / "data/ssc/logo-background-off").is_file())
        self.assertIn("background: off", self.zsh("ssc logo background").stdout)
        self.assertEqual(self.logo(mono + "_ssc_logo_apply" + show, "ID=debian\n").stdout.split()[-2:], ["161", "231"])
        self.assertEqual(self.logo(mono + "_ssc_logo_apply" + show, "ID=unknown\n").stdout.split()[-2:], ["232", "7"])
        for color in ("", "1"):
            result = self.logo(mono + "ssc logo color on" + show, "ID=ubuntu\n", env={"NO_COLOR": color})
            self.assertEqual(result.stdout.split()[-2:], ["232", "7"])
        self.assertEqual(self.logo(mono + "ssc logo color off" + show, "ID=ubuntu\n").stdout.split()[-2:], ["232", "7"])
        self.assertEqual(self.logo(mono + "ssc logo color on" + show, "ID=ubuntu\n").stdout.split()[-2:], ["166", "232"])
        custom = "POWERLEVEL9K_OS_ICON_FOREGROUND=15 POWERLEVEL9K_OS_ICON_BACKGROUND=4; "
        result = self.logo(custom + "ssc logo background on" + show, "ID=ubuntu\n")
        self.assertIn("keeps them", result.stdout)
        self.assertEqual(result.stdout.split()[-2:], ["15", "4"])
        self.assertFalse((self.home / "data/ssc/logo-background-off").exists())
        self.assertEqual(self.logo(mono + "_ssc_logo_apply" + show, "ID=ubuntu\n").stdout.split()[-2:], ["232", "166"])
        self.assertEqual(self.zsh("ssc logo background bogus").returncode, 2)
        self.assertEqual(self.zsh("ssc logo background off extra").returncode, 2)

    def test_colored_logo_glyphs_have_readable_contrast_on_their_neutral_backgrounds(self):
        # Standard xterm palette RGB values; verify actual contrast rather
        # than assuming foreground/background can simply be swapped.
        def luminance(rgb):
            linear = [v / 12.92 if v <= .04045 else ((v + .055) / 1.055) ** 2.4
                      for v in (channel / 255 for channel in rgb)]
            return sum(c * w for c, w in zip(linear, (.2126, .7152, .0722)))
        for foreground, background in (((215, 95, 0), (8, 8, 8)), ((215, 0, 95), (255, 255, 255))):
            values = sorted((luminance(foreground), luminance(background)))
            self.assertGreaterEqual((values[1] + .05) / (values[0] + .05), 4.5)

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

    def test_the_overview_fits_the_window_each_time_it_shows(self):
        # #109: the full layout (macOS's large logo) only in a spacious
        # window, 120 columns and 30 rows; below that the compact lines with
        # the small logo beside them when they fit, above them when only the
        # lines fit, and no logo as the last resort. The size is read for the
        # greeting and for each status.
        self.install()
        self.tool("fastfetch", 'printf "%s\\n" "fastfetch $*" >> "$SSC_TEST_LOG"')
        folder = self.home / ".config/fastfetch"
        mac = platform.system() == "Darwin"
        full = "fastfetch --logo macos" if mac else f"fastfetch --config {folder}/linux.jsonc"
        bare = f"fastfetch --config {folder}/compact.jsonc --logo none"
        env = dict(self.env, SSC_TEST_LOG=str(self.log))
        # Sizes whose layout is the same on every system: the greeting, then status.
        for columns, rows, expected in ((213, 50, full), (120, 30, full), (30, 40, bare)):
            with self.subTest(columns=columns, rows=rows):
                self.on_terminal([*self.ZSH, "-ic", "status"], env, columns=columns, rows=rows)
                self.assertEqual(self.calls()[-2:], [f"{expected} --pipe false", expected])
        # The tiers, with a known system: Ubuntu, Debian and macOS, and a long CPU name
        # (13th Gen Intel(R) Core(TM) i7-13700H: a CPU line of about 58 columns).
        release, cpuinfo = self.home / "os-release", self.home / "cpuinfo"
        cpuinfo.write_text("processor\t: 0\nmodel name\t: 13th Gen Intel(R) Core(TM) i7-13700H\n")
        linux_full = f"fastfetch --config {folder}/linux.jsonc"
        compact = f"fastfetch --config {folder}/compact.jsonc"
        mac_compact = f"{compact} --logo macos_small"
        cases = (
            # system, columns, rows, expected
            ("ubuntu", 213, 50, linux_full),            # maximized, 100% scaling
            ("ubuntu", 142, 38, linux_full),            # maximized, 150% scaling
            ("ubuntu", 160, 29, compact),               # wide but short: not spacious
            ("ubuntu", 119, 50, compact),               # three quarters, 125%
            ("ubuntu", 106, 38, compact),               # three quarters, 150%
            ("ubuntu", 83, 38, compact),                # 22 + 3 + 58 columns: beside
            ("ubuntu", 82, 38, f"{compact} --logo-position top"),
            ("ubuntu", 71, 38, f"{compact} --logo-position top"),  # half, 150%
            ("ubuntu", 71, 24, bare),                   # no rows for the logo above
            ("ubuntu", 57, 50, bare),                   # narrower than the lines
            ("debian", 71, 20, compact),                # Debian's logo is 9 columns
            ("darwin", 142, 38, "fastfetch --logo macos"),
            ("darwin", 106, 38, mac_compact),
            ("darwin", 60, 38, f"{mac_compact} --logo-position top"),
        )
        for system, columns, rows, expected in cases:
            with self.subTest(system=system, columns=columns, rows=rows):
                release.write_text(f"ID={system}\n")
                platform_name = "Darwin" if system == "darwin" else "Linux"
                script = (f"_ssc_platform={platform_name} _ssc_os_release={release} _ssc_cpuinfo={cpuinfo}; "
                          f"COLUMNS={columns} LINES={rows} status")
                self.on_terminal([*self.ZSH, "-ic", script], env, columns=columns, rows=rows)
                self.assertEqual(self.calls()[-1], expected)
        # No CPU name (ARM): 46 columns of lines, so Ubuntu's logo fits beside from 71.
        cpuinfo.write_text("processor\t: 0\nBogoMIPS\t: 48.00\n")
        release.write_text("ID=ubuntu\n")
        self.on_terminal([*self.ZSH, "-ic", f"_ssc_platform=Linux _ssc_os_release={release} _ssc_cpuinfo={cpuinfo}; "
                          "COLUMNS=71 LINES=38 status"], env, columns=71, rows=38)
        self.assertEqual(self.calls()[-1], compact)
        # One shell, the window changed between two calls.
        self.on_terminal([*self.ZSH, "-ic", "COLUMNS=160 LINES=40 status; COLUMNS=30 status"], env, columns=90)
        self.assertEqual(self.calls()[-2:], [full, bare])
        # Into a pipe there is no window to fit: the full layout, as before.
        self.zsh("COLUMNS=60 status --format json")
        self.assertEqual(self.calls()[-1], f"{full} --format json")
        # Without SSC's layout files, the same lines through options.
        (folder / "compact.jsonc").unlink()
        (folder / "linux.jsonc").unlink()
        self.on_terminal([*self.ZSH, "-ic", "status"], env, columns=100, rows=40)
        self.assertTrue(self.calls()[-1].startswith("fastfetch --config none --logo-type small --structure "
                        "title:separator:os:kernel:uptime:shell:cpu:memory:battery"), self.calls()[-1])
        if not mac:
            self.on_terminal([*self.ZSH, "-ic", "status"], env, columns=120, rows=40)
            self.assertEqual(self.calls()[-1], "fastfetch --config none --logo-type small --structure "
                             "title:separator:os:kernel:uptime:shell:cpu:gpu:memory:disk")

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

    # Update notices (#12): GitHub is a fake curl that logs its arguments.

    RELEASES = "https://github.com/Hype-Cloud/sexy-shell-config/releases"

    def fake_github(self, answer=None, exit=0, delay=0):
        """curl answers with HTTP code and redirect, like GitHub's latest-release address."""
        answer = answer if answer is not None else f"302 {self.RELEASES}/tag/v1.1.0"
        (self.root / "github-answer").write_text(answer)
        self.tool("curl", f'printf "%s\\n" "curl $*" >> "$SSC_TEST_LOG"\nsleep {delay}\n'
                          f'cat "{self.root / "github-answer"}"\nexit {exit}')

    def released(self, version="v1.0.0"):
        """An installation from a release: get.sh records its version."""
        self.install()
        (self.home / "data/ssc/version").write_text(version + "\n")

    @property
    def updates(self):
        return self.home / "data/ssc/updates"

    def curl_calls(self):
        return [call for call in self.calls() if call.startswith("curl ")]

    def start_terminal(self, env=None):
        """An interactive shell on a terminal, as when a terminal window opens.
        Waits for its background check to finish."""
        output = self.on_terminal([*self.ZSH, "-i", "-c", "exit"],
                                  dict(self.env, SSC_TEST_LOG=str(self.log), COLUMNS="100", **(env or {})))
        deadline = time.monotonic() + 15
        while (self.updates / "lock").exists() and time.monotonic() < deadline:
            time.sleep(0.05)
        time.sleep(0.1)
        return output.decode(errors="replace")

    def age(self, path, hours):
        moment = time.time() - hours * 3600
        os.utime(path, (moment, moment))

    def test_an_optional_tool_that_failed_its_check_stays_off_until_it_changes(self):
        # #75: a zoxide or eza that is installed but broken would break cd or
        # ls in every shell. The check names it, and the shell leaves it off
        # while the program is the one that failed.
        import importlib.util
        spec = importlib.util.spec_from_file_location("dependencies", self.repo / "dependencies.py")
        dependencies = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(dependencies)
        self.install()
        self.tool("zoxide", 'case $1 in --version) echo "zoxide 0.9.4";; *) echo "zoxide: broken" >&2; exit 1;; esac')
        self.tool("eza", 'case $1 in --version) echo "eza v0.18.0";; *) exit 1;; esac')
        data = self.home / "data/ssc"
        before = self.zsh("alias cd; alias ls")
        self.assertIn("cd=z", before.stdout)  # Without the list: the broken tools are set up.
        self.assertIn("zoxide: broken", before.stderr)
        checked = dependencies.check(False, data, root=self.repo, path=self.env["PATH"])
        self.assertEqual((checked["zoxide"]["status"], checked["eza"]["status"]), ("failed", "failed"))
        dependencies.save_off(data, checked, mac=False, environ={"PATH": self.env["PATH"]})
        self.assertEqual([line.split("\t")[0] for line in (data / "integrations-off").read_text().splitlines()],
                         ["zoxide", "eza"])
        script = "alias cd; alias ls; print -r -- off=${(j:,:)_ssc_off}; _ssc_tip_available zoxide && print tip"
        result = self.zsh(script)
        self.assertEqual(result.stdout.split(), ["off=zoxide,eza"])  # No cd=z, no ls alias, no tip.
        self.assertNotIn("broken", result.stderr)
        # Updated (a new program file): tried again.
        self.tool("zoxide", 'case $1 in init) echo "z() { :; }";; esac')
        moment = time.time() + 5
        os.utime(self.bin / "zoxide", (moment, moment))
        result = self.zsh(script)
        self.assertEqual(result.stdout.split(), ["cd=z", "off=eza", "tip"])
        # A check that finds them all working removes the list.
        dependencies.save_off(data, {name: {"status": "ok"} for name in dependencies.OPTIONAL}, mac=False,
                              environ={"PATH": self.env["PATH"]})
        self.assertFalse((data / "integrations-off").exists())

    def test_versions_are_validated_and_compared_by_number(self):
        self.install()
        newer = [("v1.10.0", "v1.9.0"), ("v2.0.0", "v1.99.99"), ("v1.0.1", "v1.0.0"), ("v10.0.0", "v9.0.0")]
        not_newer = [("v1.0.0", "v1.0.0"), ("v1.9.0", "v1.10.0"), ("v0.9.9", "v1.0.0")]
        script = "; ".join(f"_ssc_newer {a} {b} && print yes || print no" for a, b in newer + not_newer)
        self.assertEqual(self.zsh(script).stdout.split(), ["yes"] * len(newer) + ["no"] * len(not_newer))
        valid = ["v0.0.0", "v1.2.3", "v123456789.0.1"]
        pre_releases = ["v1.2.0-beta.1", "v1.2.0-rc.12", "v0.0.1-rc.9999"]
        invalid = ["v1.0", "1.0.0", "v01.0.0", "v1.0.0 ", "v1.0.0\033[31m", "v1.0.0;id",
                   "v1234567890.0.0", "V1.0.0", "", "v1.0.0\nv2.0.0", "v1.0.0-rc", "v1.0.0-rc.0",
                   "v1.0.0-rc.01", "v1.0.0-alpha.1", "v1.0.0-RC.1", "v1.0.0-rc.1 ", "v1.0.0-rc.10000",
                   "v1.0.0-beta.1-rc.1", "v1.0.0-rc.1\nv2.0.0"]
        for text in valid + pre_releases + invalid:
            with self.subTest(text=text):
                # The latest release GitHub names must be stable; what is
                # installed may also be a pre-release for testing (#72).
                result = self.zsh('_ssc_version "$V" && print stable; _ssc_installable "$V" && print installable',
                                  env={"V": text})
                self.assertEqual(result.stdout.split(),
                                 (["stable"] if text in valid else []) +
                                 (["installable"] if text in valid + pre_releases else []))

    def test_pre_releases_sort_before_their_release(self):
        self.install()
        order = ["v1.1.0", "v1.2.0-beta.1", "v1.2.0-beta.2", "v1.2.0-beta.10", "v1.2.0-rc.1", "v1.2.0-rc.2",
                 "v1.2.0", "v1.2.1-beta.1", "v1.2.1", "v2.0.0-rc.1", "v2.0.0"]
        pairs = [(a, b) for a in order for b in order]
        script = "; ".join(f"_ssc_newer {a} {b} && print yes || print no" for a, b in pairs)
        expected = ["yes" if order.index(a) > order.index(b) else "no" for a, b in pairs]
        self.assertEqual(self.zsh(script).stdout.split(), expected)

    def test_an_installed_pre_release_gets_a_notice_only_for_a_newer_release(self):
        self.released("v1.2.0-beta.1")
        self.updates.mkdir()
        latest = self.updates / "latest"
        notice = lambda: self.zsh("COLUMNS=100 _ssc_update_notice").stdout
        for version, shown in (("v1.1.0", False), ("v1.2.0-rc.1", False), ("v1.2.0", True), ("v1.3.0", True)):
            with self.subTest(version=version):
                latest.write_text(version + "\n")
                self.assertEqual(f"SSC {version} is available" in notice(), shown)
        self.fake_github()  # GitHub's latest release: v1.1.0, older than the pre-release.
        result = self.zsh("ssc update check")
        self.assertEqual((result.returncode, result.stdout.strip()),
                         (0, "SSC v1.2.0-beta.1 is newer than the latest release, v1.1.0. There is nothing to update."))
        self.fake_github(f"302 {self.RELEASES}/tag/v1.2.0")
        result = self.zsh("ssc update check")
        self.assertEqual(result.stdout.strip(),
                         "SSC v1.2.0 is available; you have v1.2.0-beta.1. To update, run: ssc update")
        # GitHub's latest release is never a pre-release: one named there is refused.
        self.fake_github(f"302 {self.RELEASES}/tag/v1.3.0-rc.1")
        result = self.zsh("ssc update check")
        self.assertEqual(result.returncode, 1)
        self.assertIn("did not name a valid", result.stderr)

    def test_the_notice_shows_only_a_newer_release_until_dismissed(self):
        self.released("v1.0.0")
        self.updates.mkdir()
        latest = self.updates / "latest"
        notice = lambda: self.zsh("COLUMNS=100 _ssc_update_notice").stdout
        self.assertEqual(notice(), "")  # Nothing checked yet.
        for version, shown in (("v1.1.0", True), ("v1.0.0", False), ("v0.9.0", False),
                               ("v1.1.0-rc.1", False), ("v9.9.9\033]0;x\a", False)):
            with self.subTest(version=version):
                latest.write_text(version + "\n")
                self.assertEqual("SSC v1.1.0 is available" in notice(), shown)
        latest.write_text("v1.1.0\n")
        self.assertEqual(notice().splitlines(), [
            "↑ SSC v1.1.0 is available",
            "   Update: ssc update · Skip this version: ssc update dismiss · Turn off: ssc update notify off"])
        result = self.zsh("ssc update dismiss")
        self.assertIn("SSC v1.1.0 is no longer shown", result.stdout)
        self.assertEqual(notice(), "")
        # A later release is shown again.
        latest.write_text("v1.2.0\n")
        self.assertIn("SSC v1.2.0 is available", notice())
        # Nothing to dismiss once this installation is the latest.
        (self.home / "data/ssc/version").write_text("v1.2.0\n")
        self.assertEqual(notice(), "")
        self.assertIn("no SSC update to dismiss", self.zsh("ssc update dismiss").stdout)
        # An installation from a folder has no version: no notice.
        (self.home / "data/ssc/version").unlink()
        self.assertEqual(notice(), "")

    def test_the_notice_fits_narrow_terminals_and_respects_no_color(self):
        self.released("v1.0.0")
        self.fake_github()  # The terminals below check in the background.
        self.updates.mkdir()
        (self.updates / "latest").write_text("v1.1.0\n")
        for columns in (30, 40, 60, 80, 120):
            with self.subTest(columns=columns):
                lines = self.zsh(f"COLUMNS={columns} _ssc_update_notice").stdout.splitlines()
                self.assertTrue(lines[0].endswith("SSC v1.1.0 is available"), lines)
                self.assertTrue(all(len(line) <= columns for line in lines), lines)
                self.assertIn("ssc update notify off", "\n".join(lines))
        terminal = dict(self.env, TERM="xterm-256color")
        colored = self.on_terminal([*self.ZSH, "-ic", "COLUMNS=100 _ssc_update_notice"], terminal).decode()
        self.assertIn("\033[38;5;30mssc update\033[0m", colored)
        plain = self.on_terminal([*self.ZSH, "-ic", "COLUMNS=100 _ssc_update_notice"],
                                 dict(terminal, NO_COLOR="1")).decode()
        self.assertIn("SSC v1.1.0 is available", plain)
        self.assertNotIn("\033[", plain)
        # Where ssc belongs to another program, the notice names the long form.
        self.program("ssc")
        result = self.zsh("COLUMNS=100 _ssc_update_notice")
        self.assertIn("sexy-shell-config update dismiss", result.stdout, result.stderr)

    def test_a_terminal_checks_at_most_once_a_day_in_the_background(self):
        self.released("v1.0.0")
        self.fake_github()
        self.start_terminal()
        calls = self.curl_calls()
        self.assertEqual(len(calls), 1, calls)
        # Only GitHub's latest-release address, without the user's curl settings
        # and without anything about this computer.
        self.assertEqual(calls[0].split()[-1], f"{self.RELEASES}/latest")
        self.assertTrue(calls[0].startswith("curl -q "), calls[0])
        self.assertNotRegex(calls[0], r"-H|--header|-A |--user-agent|-d |--data|v1\.0\.0|Linux|Darwin")
        self.assertEqual((self.updates / "latest").read_text(), "v1.1.0\n")
        self.assertEqual((self.updates / "checked").read_text(), "0\n")
        self.assertEqual(self.updates.stat().st_mode & 0o777, 0o700)
        for name in ("latest", "checked"):
            self.assertEqual((self.updates / name).stat().st_mode & 0o777, 0o600)
        self.assertEqual(sorted(p.name for p in self.updates.iterdir()), ["checked", "latest"])
        # The next terminal shows the notice from the saved answer and asks nothing.
        output = self.start_terminal()
        self.assertIn("SSC v1.1.0 is available", output)
        self.assertEqual(len(self.curl_calls()), 1)
        # A day later, it asks again.
        self.age(self.updates / "checked", 25)
        self.start_terminal()
        self.assertEqual(len(self.curl_calls()), 2)

    def test_turning_notices_off_stops_the_requests_across_updates(self):
        self.released("v1.0.0")
        self.fake_github()
        self.assertIn("SSC no longer asks GitHub", self.zsh("ssc update notify off").stdout)
        self.assertEqual((self.updates / "notify-off").stat().st_mode & 0o777, 0o600)
        self.install("update")
        (self.updates / "latest").write_text("v1.1.0\n")
        output = self.start_terminal()
        self.assertEqual(self.curl_calls(), [])
        self.assertNotIn("is available", output)
        self.assertIn("Update notices are off", self.zsh("ssc update notify").stdout)
        self.assertIn("ssc update notify on", self.zsh("COLUMNS=100 tips").stdout)
        # A check by hand still works.
        self.assertIn("SSC v1.1.0 is available; you have v1.0.0", self.zsh("ssc update check").stdout)
        self.assertEqual(len(self.curl_calls()), 1)
        # Tips and the overview are separate settings.
        self.assertFalse((self.home / "data/ssc/tips-off").exists())
        self.zsh("ssc update notify on")
        self.assertFalse((self.updates / "notify-off").exists())
        self.assertIn("ssc update notify off", self.zsh("COLUMNS=100 tips").stdout)
        self.assertEqual(self.zsh("ssc update notify sometimes").returncode, 2)

    def test_no_requests_or_notices_without_an_interactive_terminal(self):
        self.released("v1.0.0")
        self.fake_github()
        self.updates.mkdir()
        (self.updates / "latest").write_text("v1.1.0\n")
        script = self.root / "script.zsh"
        script.write_text("print done\n")
        for args in ([*self.ZSH, "-c", "source ~/.zshrc; print done"],
                     [*self.ZSH, str(script)]):
            with self.subTest(args=args):
                output = self.on_terminal(args, dict(self.env, SSC_TEST_LOG=str(self.log))).decode()
                self.assertNotIn("is available", output)
                result = subprocess.run(args, env=dict(self.env, SSC_TEST_LOG=str(self.log)),
                                        capture_output=True, text=True, stdin=subprocess.DEVNULL)
                self.assertEqual(result.stdout.strip(), "done")
        time.sleep(0.3)
        self.assertEqual(self.curl_calls(), [])
        # An installation from a folder has no version to compare: no requests either.
        (self.home / "data/ssc/version").unlink()
        self.start_terminal()
        self.assertEqual(self.curl_calls(), [])

    def test_failed_or_odd_answers_are_quiet_and_back_off(self):
        self.released("v1.0.0")
        cases = [("", 6), ("429 ", 0), ("200 ", 0), ("302 https://example.com/tag/v9.9.9", 0),
                 (f"302 {self.RELEASES}/tag/v9.9.9-rc.1", 0), (f"302 {self.RELEASES}/tag/v9.9.9%1b[2J", 0),
                 (f"302 {self.RELEASES}/tag/$(touch pwned)", 0)]
        for answer, exit_code in cases:
            with self.subTest(answer=answer):
                shutil.rmtree(self.updates, ignore_errors=True)
                self.fake_github(answer, exit_code)
                before = len(self.curl_calls())
                output = self.start_terminal()
                self.assertEqual(len(self.curl_calls()), before + 1)
                self.assertNotIn("is available", output)
                self.assertNotRegex(output, r"(?i)github|curl|error|could not")
                self.assertFalse((self.updates / "latest").exists())
                self.assertEqual((self.updates / "checked").read_text(), "1\n")
        self.assertEqual(list(self.home.glob("pwned*")) + list(self.root.glob("pwned*")), [])
        # After a failure: the next check waits 48 hours, then 96, and at most a week.
        self.fake_github("", 6)
        checked = self.updates / "checked"
        for failures, wait in ((1, 48), (2, 96), (3, 168), (7, 168)):
            with self.subTest(failures=failures):
                checked.write_text(f"{failures}\n")
                self.age(checked, wait - 1)
                before = len(self.curl_calls())
                self.start_terminal()
                self.assertEqual(len(self.curl_calls()), before)
                self.age(checked, wait + 1)
                self.start_terminal()
                self.assertEqual(len(self.curl_calls()), before + 1)
        # A success resets the count, and the saved release stays until then.
        self.fake_github()
        self.age(checked, 200)
        self.start_terminal()
        self.assertEqual(checked.read_text(), "0\n")

    def test_concurrent_terminals_make_one_request(self):
        self.released("v1.0.0")
        self.fake_github(delay=1)
        env = dict(self.env, SSC_TEST_LOG=str(self.log))
        processes = [subprocess.Popen([*self.ZSH, "-ic", "_ssc_update_check_auto"], env=env,
                                      stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                      stderr=subprocess.DEVNULL) for _ in range(6)]
        for process in processes:
            process.wait(timeout=30)
        self.assertEqual(len(self.curl_calls()), 1)
        self.assertFalse((self.updates / "lock").exists())
        self.assertEqual((self.updates / "latest").read_text(), "v1.1.0\n")
        # A lock left by a check that ended early does not block checks for long.
        (self.updates / "lock").mkdir()
        self.age(self.updates / "checked", 25)
        self.zsh("_ssc_update_check_auto")
        self.assertEqual(len(self.curl_calls()), 1)
        self.age(self.updates / "lock", 1)
        self.zsh("_ssc_update_check_auto")
        self.assertEqual(len(self.curl_calls()), 2)

    def test_checking_by_hand_reports_what_it_found(self):
        self.released("v1.1.0")
        self.fake_github()
        result = self.zsh("ssc update check")
        self.assertEqual((result.returncode, result.stdout.strip()), (0, "SSC v1.1.0 is up to date."))
        (self.home / "data/ssc/version").write_text("v1.0.0\n")
        result = self.zsh("ssc update check")
        self.assertEqual(result.stdout.strip(), "SSC v1.1.0 is available; you have v1.0.0. To update, run: ssc update")
        for answer, exit_code, message in (("", 6, "Could not reach GitHub"), ("429 ", 0, "limiting requests"),
                                           ("404 ", 0, "no SSC release"), ("200 ", 0, "did not name a valid")):
            with self.subTest(message=message):
                self.fake_github(answer, exit_code)
                result = self.zsh("ssc update check")
                self.assertEqual(result.returncode, 1)
                self.assertIn(message, result.stderr)
        # Extra words are rejected.
        self.assertEqual(self.zsh("ssc update check now").returncode, 2)
        self.assertEqual(self.zsh("ssc update dismiss now").returncode, 2)

    def test_ssh_sessions_get_no_notice_and_no_check_of_their_own(self):
        self.released("v1.0.0")
        self.fake_github()
        self.updates.mkdir(mode=0o700)
        (self.updates / "latest").write_text("v1.1.0\n")  # Known already; a check is due too.
        for variable in ("SSH_CONNECTION", "SSH_CLIENT", "SSH_TTY"):
            with self.subTest(variable=variable):
                output = self.start_terminal({variable: "192.0.2.1 50000 192.0.2.2 22"})
                self.assertNotIn("is available", output)
                self.assertEqual(self.curl_calls(), [])
        # By hand it still works, and a local terminal shows the notice.
        self.assertIn("SSC v1.1.0 is available", self.zsh("ssc update check", {"SSH_TTY": "/dev/pts/0"}).stdout)
        self.assertIn("SSC v1.1.0 is available", self.start_terminal())

    def test_turning_notices_on_says_when_it_did_not_work(self):
        self.released("v1.0.0")
        self.updates.mkdir(mode=0o700, exist_ok=True)
        (self.updates / "notify-off").mkdir()  # Something rm -f cannot remove.
        (self.updates / "notify-off" / "x").write_text("")
        result = self.zsh("ssc update notify on")
        self.assertEqual(result.returncode, 1)
        self.assertIn("could not turn update notices on", result.stderr)
        self.assertNotIn("Update notices are on", result.stdout)

    def test_update_files_are_never_written_through_links_or_into_folders(self):
        self.released("v1.0.0")
        self.fake_github()
        self.updates.mkdir(mode=0o700)
        victim = self.root / "victim"
        victim.write_text("keep\n")
        # A link where notify-off goes: the link is replaced, its target kept.
        (self.updates / "notify-off").symlink_to(victim)
        self.zsh("ssc update notify off")
        self.assertEqual(victim.read_text(), "keep\n")
        self.assertTrue((self.updates / "notify-off").is_file() and not (self.updates / "notify-off").is_symlink())
        self.zsh("ssc update notify on")
        # A link at a temporary name the old code predicted ($$): never written through.
        result = self.zsh(f'ln -s {victim} "$_ssc_updates/latest.$$"; ssc update check')
        self.assertEqual(victim.read_text(), "keep\n", result.stderr)
        self.assertEqual((self.updates / "latest").read_text(), "v1.1.0\n")
        # A folder where the record of the last check goes: no check at every
        # start, and nothing is put inside it.
        (self.updates / "checked").unlink()
        (self.updates / "checked").mkdir()
        self.start_terminal()
        self.start_terminal()
        self.assertEqual(len(self.curl_calls()), 1)  # Only the check by hand above.
        self.assertEqual(list((self.updates / "checked").iterdir()), [])
        self.assertEqual([p.name for p in self.updates.iterdir() if p.name.startswith(".")], [])

    def test_an_updates_folder_that_is_a_link_or_open_to_others_is_not_used(self):
        self.released("v1.0.0")
        self.fake_github()
        elsewhere = self.root / "elsewhere"
        elsewhere.mkdir()
        (elsewhere / "latest").write_text("v9.9.9\n")
        self.updates.symlink_to(elsewhere)
        output = self.start_terminal()
        self.assertNotIn("is available", output)
        self.assertEqual(self.curl_calls(), [])
        result = self.zsh("ssc update check")
        self.assertIn("SSC v1.1.0 is available", result.stdout)
        self.assertIn("could not save", result.stderr)
        for command in ("ssc update notify off", "ssc update dismiss"):
            self.zsh(command)
        self.assertEqual(sorted(p.name for p in elsewhere.iterdir()), ["latest"])
        self.assertEqual((elsewhere / "latest").read_text(), "v9.9.9\n")
        self.updates.unlink()
        self.updates.mkdir()
        (self.updates / "latest").write_text("v1.1.0\n")
        self.updates.chmod(0o777)
        self.assertEqual(self.zsh("COLUMNS=100 _ssc_update_notice").stdout, "")
        self.zsh("_ssc_update_check_auto")
        self.assertEqual(len(self.curl_calls()), 1)  # Only the check by hand.
        self.updates.chmod(0o700)
        self.assertIn("is available", self.zsh("COLUMNS=100 _ssc_update_notice").stdout)

    def test_dismiss_skips_the_release_the_notice_showed(self):
        self.released("v1.0.0")
        self.updates.mkdir(mode=0o700)
        (self.updates / "latest").write_text("v1.1.0\n")
        # The notice shows v1.1.0; a background check then saves v1.2.0.
        result = self.zsh("_ssc_update_notice >/dev/null; print v1.2.0 > $_ssc_updates/latest; ssc update dismiss")
        self.assertIn("SSC v1.1.0 is no longer shown", result.stdout)
        self.assertEqual((self.updates / "dismissed").read_text(), "v1.1.0\n")
        self.assertIn("SSC v1.2.0 is available", self.zsh("COLUMNS=100 _ssc_update_notice").stdout)

    def test_a_check_by_hand_and_a_background_check_in_one_shell_do_not_collide(self):
        self.released("v1.0.0")
        self.fake_github()
        self.updates.mkdir(mode=0o700)
        (self.updates / "checked").write_text("0\n")
        self.age(self.updates / "checked", 25)
        # Background jobs of one shell share its $$.
        result = self.zsh("repeat 8 { _ssc_update_check_auto &; ssc update check >/dev/null & }; wait")
        self.assertEqual(result.stderr, "")
        self.assertEqual((self.updates / "latest").read_text(), "v1.1.0\n")
        self.assertEqual((self.updates / "checked").read_text(), "0\n")
        self.assertEqual(sorted(p.name for p in self.updates.iterdir()), ["checked", "latest"])

    def test_turning_notices_off_stops_checks_that_have_not_asked_yet(self):
        self.released("v1.0.0")
        self.fake_github(delay=2)
        env = dict(self.env, SSC_TEST_LOG=str(self.log))
        running = subprocess.Popen([*self.ZSH, "-ic", "_ssc_update_check_auto"], env=env,
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        deadline = time.monotonic() + 10
        while not self.curl_calls() and time.monotonic() < deadline:
            time.sleep(0.05)
        self.zsh("ssc update notify off")  # While a request is under way: it finishes.
        running.wait(timeout=30)
        self.assertEqual(len(self.curl_calls()), 1)
        # A check started before the change (as a terminal opened) asks nothing.
        self.age(self.updates / "checked", 25)
        self.zsh("_ssc_update_check_auto")
        self.start_terminal()
        self.assertEqual(len(self.curl_calls()), 1)

    def test_a_damaged_record_causes_no_warnings_or_repeated_requests(self):
        self.released("v1.0.0")
        self.fake_github()
        self.updates.mkdir(mode=0o700)
        checked = self.updates / "checked"
        for content in (b"99999999999999999999999999\n", b"abc\n", b"-5\n", b"\x1b[2J\n", b"\xff\xfe\x00\n",
                        b"", b"1e9\n", b"3 4\n", b"2" * 100000):
            with self.subTest(content=content[:30]):
                checked.write_bytes(content)
                (self.updates / "latest").write_bytes(content)
                (self.updates / "dismissed").write_bytes(content)
                before = len(self.curl_calls())
                for _ in range(2):
                    output = self.start_terminal()
                    self.assertNotRegex(output, r"(?i)truncated|error|bad math|is available|_ssc")
                self.assertEqual(len(self.curl_calls()), before)  # Checked just now.
                result = self.zsh("_ssc_update_due; _ssc_update_notice")
                self.assertEqual((result.stdout, result.stderr), ("", ""))
                # When due, one check repairs the record.
                self.age(checked, 200)
                self.start_terminal()
                self.start_terminal()
                self.assertEqual(len(self.curl_calls()), before + 1)
                self.assertEqual(checked.read_text(), "0\n")


if __name__ == "__main__":
    unittest.main()
