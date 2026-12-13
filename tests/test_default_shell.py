"""ssc default-shell (config/default-shell.sh, issue #88) with fake
`defaults` and `chsh`: it changes Apple Terminal's shell setting only when
asked, keeps the setting from before its first change, and on restore leaves
a setting that was changed after it alone."""

import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "config/default-shell.sh"
ZSH = shutil.which("zsh", path=f"/usr/bin{os.pathsep}/bin")


@unittest.skipUnless(ZSH, "needs Zsh")
class DefaultShellTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.home = self.root / "home"
        self.bin = self.root / "bin"
        self.home.mkdir()
        self.bin.mkdir()
        self.setting = self.root / "terminal-shell"  # Apple Terminal's Shell key; missing: not set.
        self.tool("defaults", f"""
setting='{self.setting}'
echo "$*" >> '{self.root}/defaults.log'
case $1 in
  read) [ -f "$setting" ] || exit 1; cat "$setting" ;;
  write) printf '%s' "$5" > "$setting" ;;
  delete) [ -f "$setting" ] || exit 1; rm "$setting" ;;
esac
""")
        self.tool("chsh", f"echo \"$*\" >> '{self.root}/chsh.log'; printf '%s' \"$2\" > '{self.root}/login'")
        self.pwsh = self.tool("pwsh", "exit 0")
        self.shells = self.root / "shells"
        self.shells.write_text(f"/bin/sh\n/bin/zsh\n/usr/bin/zsh\n")
        self.login = "/bin/zsh"

    def tool(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body.lstrip() + "\n")
        path.chmod(0o755)
        return str(path)

    def run_script(self, *args, terminal="Apple_Terminal", code=0, wsl=False):
        login = (self.root / "login").read_text() if (self.root / "login").exists() else self.login
        env = dict(os.environ, HOME=str(self.home), PATH=f"{self.bin}:/usr/bin:/bin",
                   SSC_DEFAULTS=str(self.bin / "defaults"), SSC_CHSH=str(self.bin / "chsh"),
                   SSC_TEST_LOGIN_SHELL=login, SSC_SHELLS=str(self.shells), TERM_PROGRAM=terminal)
        env.pop("XDG_DATA_HOME", None)
        env.pop("WSL_DISTRO_NAME", None)
        if wsl:
            env["WSL_DISTRO_NAME"] = "TestDistro"
        result = subprocess.run(["sh", str(SCRIPT), *args], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, code, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def value(self):
        return self.setting.read_text() if self.setting.exists() else None

    def record(self):
        path = self.home / ".local/share/ssc/default-shell"
        return path.read_text() if path.exists() else ""

    def test_the_sandbox_refuses_real_settings(self):
        env = dict(os.environ, HOME=str(self.home))
        for name in ("SSC_DEFAULTS", "SSC_CHSH"):
            env.pop(name, None)
        result = subprocess.run(["sh", str(SCRIPT), "pwsh"], env=env, capture_output=True, text=True)
        self.assertEqual(result.returncode, 3)
        self.assertIn("never change real terminal", result.stderr)

    def test_show_names_the_terminal_and_the_login_shell(self):
        output = self.run_script()
        self.assertIn("Apple Terminal: new tabs open your login shell, Zsh (/bin/zsh).", output)
        self.assertIn("Your account's login shell: Zsh (/bin/zsh).", output)
        self.assertFalse((self.root / "defaults.log").read_text().startswith("write"))

    def test_pwsh_then_restore_brings_back_the_unset_setting(self):
        self.assertIn("now open PowerShell 7", self.run_script("pwsh"))
        self.assertEqual(self.value(), self.pwsh)
        self.assertIn(", set by SSC", self.run_script())
        self.assertIn("already opens PowerShell 7", self.run_script("pwsh"))
        self.assertIn("open your login shell again", self.run_script("restore"))
        self.assertIsNone(self.value())
        self.assertEqual(self.record(), "")
        self.assertIn("has not changed", self.run_script("restore"))

    def test_repeated_changes_keep_the_first_original(self):
        self.setting.write_text("/opt/local/bin/fish")
        self.run_script("pwsh")
        self.run_script("zsh")
        self.assertEqual(self.value(), "/bin/zsh")
        self.assertIn("terminal-original=set:/opt/local/bin/fish", self.record())
        self.run_script("restore")
        self.assertEqual(self.value(), "/opt/local/bin/fish")

    def test_restore_original_is_restore_for_apple_terminal(self):
        # Apple Terminal keeps only the setting from before SSC (#94).
        self.setting.write_text("/opt/local/bin/fish")
        self.run_script("pwsh")
        self.run_script("zsh")
        self.run_script("restore", "--original")
        self.assertEqual(self.value(), "/opt/local/bin/fish")

    def test_zsh_as_the_login_shell_takes_the_setting_back_out(self):
        self.run_script("pwsh")
        self.run_script("zsh")
        self.assertIsNone(self.value())
        self.assertEqual(self.record(), "")

    def test_restore_keeps_a_later_change_of_your_own(self):
        self.run_script("pwsh")
        self.setting.write_text("/usr/local/bin/bash")
        self.assertIn("changed after SSC set it", self.run_script("restore"))
        self.assertEqual(self.value(), "/usr/local/bin/bash")
        self.assertEqual(self.record(), "")

    def test_other_terminals_are_not_changed(self):
        output = self.run_script("pwsh", terminal="iTerm.app", code=1)
        self.assertIn("SSC does not change iTerm2's settings", output)
        self.assertIn(f"{self.pwsh} -l", output)
        output = self.run_script("pwsh", terminal="WezTerm", code=1)
        self.assertIn("only in Apple Terminal", output)
        self.assertIsNone(self.value())
        self.assertFalse((self.root / "defaults.log").exists() and
                         "write" in (self.root / "defaults.log").read_text())

    def test_login_changes_only_with_the_option_and_a_listed_shell(self):
        output = self.run_script("pwsh", "--login", code=1)
        self.assertIn("not listed in /etc/shells", output)
        self.assertFalse((self.root / "chsh.log").exists())
        self.login = "/bin/sh"
        self.assertIn("is now Zsh", self.run_script("zsh", "--login"))
        self.assertEqual((self.root / "chsh.log").read_text(), f"-s {ZSH}\n")
        self.assertIsNone(self.value())  # The terminal setting stays as it was.
        self.assertIn("restore --login", self.run_script("restore"))
        self.assertIn("is /bin/sh again", self.run_script("restore", "--login"))
        self.assertEqual((self.root / "chsh.log").read_text().splitlines()[-1], "-s /bin/sh")

    def test_a_missing_shell_and_bad_arguments(self):
        os.remove(self.pwsh)
        self.assertIn("pwsh) is not installed", self.run_script("pwsh", code=1))
        # A distribution name means something only in WSL (#94).
        for args in (("fish",), ("pwsh", "zsh"), ("--login",), ("Debian", "Ubuntu"), ("-x",),
                     ("--original",), ("pwsh", "--original"), ("restore", "--original", "--login")):
            with self.subTest(args=args):
                self.assertIn("Usage: ssc default-shell", self.run_script(*args, code=2))

    def test_installed_next_to_the_other_ssc_files(self):
        import sys
        sys.path.insert(0, str(ROOT))
        import install
        self.assertEqual(install.FILES[".ssc-default-shell.sh"], "default-shell.sh")
        self.assertTrue(SCRIPT.read_bytes().isascii())
        if shutil.which("shellcheck"):
            subprocess.run(["shellcheck", "-s", "sh", str(SCRIPT)], check=True)

    def test_wsl_default_uses_verified_native_lifecycle_without_linux_pwsh(self):
        log = self.root / "windows-command"
        self.tool("powershell.exe", f'printf \'%s\\n\' "$@" > \'{log}\'')
        Path(self.pwsh).unlink()
        # ssc default-shell Debian-Test is ssc default-shell zsh Debian-Test (#94).
        for args, choice in [((), "show"), (("pwsh",), "pwsh"), (("zsh", "Debian-Test"), "zsh"), (("Debian-Test",), "zsh"),
                             (("restore",), "restore"), (("restore", "--original"), "original")]:
            with self.subTest(args=args):
                self.run_script(*args, wsl=True)
                script = log.read_text()
                self.assertIn(f"$choice = '{choice}'", script)
                self.assertIn("$distribution = 'Debian-Test'" if "Debian-Test" in args else "$distribution = ''", script)
                self.assertIn("-NoProfile", script)
                self.assertIn("$actual -cne $copy.sha256", script)
                self.assertIn("$record.$key.version -ceq $version", script)
                self.assertNotIn("Download", script)
                self.assertNotIn("ExecutionPolicy", script)
        self.assertIsNone(self.value())
        self.assertFalse((self.root / "chsh.log").exists())

    def test_wsl_without_interop_has_native_guidance_and_no_apple_or_linux_pwsh_error(self):
        output = self.run_script("pwsh", wsl=True, code=1)
        self.assertIn("Windows interop is unavailable", output)
        self.assertNotIn("Apple Terminal", output)
        self.assertNotIn("pwsh) is not installed", output)
        self.assertIsNone(self.value())

    def test_wsl_bridge_propagates_failure_and_rejects_argument_injection(self):
        log = self.root / "windows-command"
        self.tool("powershell.exe", f"touch '{log}'; exit 7")
        output = self.run_script("zsh", "Debian", wsl=True, code=7)
        self.assertIn("native SSC PowerShell", output)
        log.unlink()
        self.run_script("zsh", "Debian'; throw 'bad", wsl=True, code=2)
        self.assertFalse(log.exists())

    def test_restore_profile_runs_the_scoped_windows_restore_for_this_distribution(self):
        # #107: after a restore inside WSL, the distribution's own Terminal
        # profile goes through get.ps1 -Restore -Distribution, nothing broader.
        log = self.root / "windows-command"
        self.tool("powershell.exe", f'printf \'%s\\n\' "$@" > \'{log}\'')
        self.run_script("restore-profile", wsl=True)
        script = log.read_text()
        self.assertIn("$choice = 'restore-profile'", script)
        self.assertIn("$distribution = 'TestDistro'", script)
        self.assertIn("@{ Restore = $true; Distribution = $distribution }", script)
        self.assertIn("$actual -cne $copy.sha256", script)
        log.unlink()
        # Only in WSL, never with another name or --login.
        self.run_script("restore-profile", code=2)
        self.run_script("restore-profile", "Other", wsl=True, code=2)
        self.run_script("restore-profile", "--login", wsl=True, code=2)
        self.assertFalse(log.exists())
        self.tool("powershell.exe", "exit 1")
        self.assertIn("may still be there", self.run_script("restore-profile", wsl=True, code=1))

    def test_wsl_login_option_remains_an_explicit_unix_operation(self):
        self.run_script("zsh", "--login", wsl=True)
        self.assertFalse((self.root / "windows-command").exists())


if __name__ == "__main__":
    unittest.main()
