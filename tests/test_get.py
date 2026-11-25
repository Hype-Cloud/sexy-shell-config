"""Tests for the curl bootstrap (get.sh) against a locally built release."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
VERSION = "v9.9.9"
IGNORED = {".git", "__pycache__", "dist"}


def render(template, version, checksum):
    return template.replace("@SSC_VERSION@", version).replace("@SSC_SHA256@", checksum)


class GetScriptTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir()
        self.release = self.root / "release"
        self.release.mkdir()
        self.checksum = self.build_release(VERSION)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.tool("curl", f'''
            out=-
            while [ $# -gt 1 ]; do [ "$1" = --output ] && out=$2; shift; done
            echo "$1" >> "{self.root}/urls"
            file="{self.release}/${{1##*/}}"
            [ -f "$file" ] || exit 22
            if [ "$out" = - ]; then cat "$file"; else cp "$file" "$out"; fi
        ''')
        # get.sh follows uname, so pin the flow these tests answer for. On a
        # macOS host, install.py itself still runs on macOS.
        self.tool("uname", '[ "$1" = -s ] && echo Linux || /usr/bin/uname "$@"\n')
        self.env = {"HOME": str(self.home), "PATH": f"{self.bin}:/usr/bin:/bin", "TERM": "dumb",
                    "LANG": "C.UTF-8"}

    def build_release(self, version, change=None):
        """Build ssc-VERSION.tar.gz and get.sh for it, like the release workflow."""
        source = self.root / f"source-{version}"
        shutil.copytree(ROOT, source, ignore=shutil.ignore_patterns(*IGNORED))
        if change:
            change(source)
        archive = self.release / f"ssc-{version}.tar.gz"
        with tarfile.open(archive, "w:gz") as tar:
            tar.add(source, arcname=f"ssc-{version}")
        checksum = hashlib.sha256(archive.read_bytes()).hexdigest()
        (self.release / "get.sh").write_text(render((ROOT / "get.sh").read_text(), version, checksum))
        return checksum

    def tool(self, name, body):
        path = self.bin / name
        path.write_text("#!/bin/sh\n" + body)
        path.chmod(0o755)

    def fake_mac(self):
        self.tool("uname", '[ "$1" = -s ] && echo Darwin || /usr/bin/uname "$@"\n')
        self.tool("python3", f'''
            [ "$1" = -c ] && exit 0
            shift 4  # -B -E -s install.py
            echo "$*" >> "{self.root}/python-calls"
        ''')

    def run_get(self, answers, *args, checksum=None, env=None, version=VERSION):
        script = self.root / "get.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), version, checksum or self.checksum))
        return subprocess.run(["bash", script, *args], input=answers, text=True, capture_output=True,
                              env=dict(self.env, **(env or {})), start_new_session=True, timeout=120)

    def calls(self):
        path = self.root / "python-calls"
        return path.read_text().splitlines() if path.exists() else []

    def test_install_update_and_restore_end_to_end(self):
        (self.home / ".zshrc").write_text("# original\n")
        result = self.run_get("1\n\n", "--skip-deps")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        installer = self.home / ".local/share/hype-dotfiles/installer"
        self.assertTrue((installer / "install.py").is_file())
        self.assertEqual((self.home / ".zshrc").read_bytes(), (ROOT / "config/zshrc").read_bytes())
        self.assertIn(f"{installer / 'install.py'} restore", result.stdout)
        self.assertIn("run exec zsh -l to load SSC", result.stdout)
        self.assertIn("your new alias reload restarts the shell", result.stdout)
        self.assertEqual(list((self.home / ".local/share/hype-dotfiles").glob("download.*")), [])
        self.assertEqual((self.root / "urls").read_text().strip(),
                         f"https://github.com/Hype-Cloud/sexy-shell-config/releases/download/"
                         f"{VERSION}/ssc-{VERSION}.tar.gz")
        result = self.run_get("1\nn\n", "--skip-deps")  # A second run updates in place.
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        result = self.run_get("2\ny\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual((self.home / ".zshrc").read_text(), "# original\n")

    def test_piped_into_bash_reads_answers_from_the_terminal_and_exits(self):
        import pty, select, signal, time
        script = self.root / "get.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), VERSION, self.checksum))
        pid, fd = pty.fork()
        if pid == 0:
            os.execve("/bin/bash", ["bash", "-c", f"cat '{script}' | bash -s -- --skip-deps"], self.env)
        output = bytearray()

        def pump(seconds):
            end = time.time() + seconds
            while time.time() < end:
                if select.select([fd], [], [], 0.1)[0]:
                    try:
                        chunk = os.read(fd, 65536)
                    except OSError:
                        return False
                    if not chunk:
                        return False
                    output.extend(chunk)
            return True

        pump(2)
        os.write(fd, b"1\r")
        pump(2)
        os.write(fd, b"\r")
        still_running = pump(30)
        if still_running:
            os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        os.close(fd)
        self.assertFalse(still_running, "get.sh kept waiting for input after the installation")
        self.assertIn("Done.", output.decode(errors="replace"))
        self.assertTrue((self.home / ".zshrc").exists())

    def test_banner_shows_the_version_without_escape_codes_off_a_terminal(self):
        result = self.run_get("x\n")
        self.assertIn(f"Sexy Shell Config  {VERSION}", result.stdout)
        self.assertIn("███████╗", result.stdout)  # LANG is UTF-8 in these tests.
        self.assertNotIn("\033", result.stdout)
        result = self.run_get("x\n", env={"LANG": "C"})
        self.assertNotIn("███", result.stdout)
        self.assertIn(r"/ __| __\ \/ /", result.stdout)  # The ASCII fallback logo.

    def test_banner_is_centered_on_the_terminal_width(self):
        for columns, art_pad in ((120, 21), (80, 1), (78, 0)):
            with self.subTest(columns=columns):
                result = self.run_get("x\n", env={"COLUMNS": str(columns)})
                lines = result.stdout.splitlines()
                logo = [line for line in lines if "█" in line or "╚═" in line]
                self.assertEqual(len(logo), 12)
                self.assertEqual(len(logo[0]) - len(logo[0].lstrip(" ")), art_pad)
                version = next(line for line in lines if f"Sexy Shell Config  {VERSION}" in line)
                self.assertLessEqual(abs(len(version.lstrip()) // 2 + len(version) - len(version.lstrip())
                                         - columns // 2), 1)

    def test_banner_uses_the_real_terminal_width(self):
        # macOS tput reports 80 columns when its stdout is a pipe, as in $(tput cols).
        import fcntl, pty, select, signal, struct, termios, time
        self.tool("tput", "echo 80\n")
        script = self.root / "get.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), VERSION, self.checksum))
        env = {key: value for key, value in self.env.items() if key != "COLUMNS"}
        pid, fd = pty.fork()
        if pid == 0:
            os.execve("/bin/bash", ["bash", str(script)], env)
        fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", 40, 150, 0, 0))
        output = bytearray()
        answered = exited = False
        deadline = time.time() + 20
        while time.time() < deadline and not exited:
            if select.select([fd], [], [], 0.1)[0]:
                try:
                    chunk = os.read(fd, 65536)
                except OSError:
                    chunk = b""
                output.extend(chunk)
            if not answered and b"Your choice" in output:
                os.write(fd, b"x\n")
                answered = True
            exited = os.waitpid(pid, os.WNOHANG)[0] == pid
        if not exited:
            os.kill(pid, signal.SIGKILL)
            os.waitpid(pid, 0)
        os.close(fd)
        text = output.decode(errors="replace")
        self.assertTrue(exited, f"get.sh did not exit. Output:\n{text}")
        logo = [line for line in text.splitlines() if "█" in line]
        self.assertTrue(logo, text)
        self.assertEqual(len(logo[0]) - len(logo[0].lstrip(" ")), (150 - 77) // 2, text)

    def test_update_mode_updates_with_remembered_choices_and_reports_the_backup(self):
        data = self.home / ".local/share/hype-dotfiles"
        self.assertEqual(self.run_get("1\nn\n", "--skip-deps", "--extras").returncode, 0)
        self.assertEqual((data / "version").read_text().strip(), VERSION)
        result = self.run_get("", "--update", "--skip-deps")
        self.assertIn(f"Sexy Shell Config {VERSION} is up to date", result.stdout)
        archives = [url for url in (self.root / "urls").read_text().splitlines() if url.endswith(".tar.gz")]
        self.assertEqual(len(archives), 1)  # Up to date: nothing was downloaded again.

        def change(source):
            with (source / "config/zshrc").open("a") as rc:
                rc.write("# A change in the new release\n")
        checksum = self.build_release("v9.9.10", change)
        script = self.root / "get-new.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), "v9.9.10", checksum))
        result = subprocess.run(["bash", script, "--update", "--skip-deps"], input="", text=True,
                                capture_output=True, env=self.env, start_new_session=True, timeout=120)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(f"Updated Sexy Shell Config from {VERSION} to v9.9.10.", result.stdout)
        backup = next((self.home / "SSC Backups").glob("*_pre-update"))
        self.assertIn(f"Backup of your current configuration: {backup}", result.stdout)
        self.assertIn(f"saved in:\n  {backup}", result.stdout)
        self.assertIn("installer/install.sh restore", result.stdout)
        self.assertLess(result.stdout.index("Backup of your current"), result.stdout.index("Applying configuration"))
        self.assertEqual((data / "version").read_text().strip(), "v9.9.10")
        rc = (self.home / ".zshrc").read_text()
        self.assertIn("# A change in the new release", rc)
        self.assertIn("_ssc_extras=yes", rc)  # Remembered from the first installation.
        self.assertIn("_dotfiles_force_nano=no", rc)
        saved = (backup / "home/.zshrc").read_text()
        self.assertIn("_ssc_extras=yes", saved)
        self.assertNotIn("# A change in the new release", saved)

    def test_failed_update_keeps_the_working_installation(self):
        data = self.home / ".local/share/hype-dotfiles"
        self.run_get("1\n\n", "--skip-deps")
        before = (self.home / ".zshrc").read_bytes()
        installer = (data / "installer/config/zshrc").read_bytes()
        with (self.home / ".zshrc").open("ab") as rc:  # A local edit makes the update refuse.
            rc.write(b"# my edit\n")
        checksum = self.build_release("v9.9.10", lambda source: (source / "config/zshrc").write_text("# new\n"))
        script = self.root / "get-new.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), "v9.9.10", checksum))
        result = subprocess.run(["bash", script, "--update", "--skip-deps"], input="", text=True,
                                capture_output=True, env=self.env, start_new_session=True, timeout=120)
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual((self.home / ".zshrc").read_bytes(), before + b"# my edit\n")
        self.assertEqual((data / "installer/config/zshrc").read_bytes(), installer)
        self.assertEqual((data / "version").read_text().strip(), VERSION)
        self.assertFalse((data / "installer.previous").exists())

    def test_update_mode_needs_an_installation(self):
        result = self.run_get("", "--update")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SSC is not installed yet", result.stderr)

    def test_ssc_update_downloads_the_latest_get_sh_and_changes_extras_locally(self):
        if not shutil.which("zsh"):
            self.skipTest("zsh is required")
        self.run_get("1\n\n", "--skip-deps")
        env = dict(self.env, PATH=f"{self.bin}:{os.environ['PATH']}")
        result = subprocess.run(["zsh", "-ic", "ssc-update"], env=env, capture_output=True, text=True,
                                stdin=subprocess.DEVNULL, timeout=120)
        self.assertIn(f"{VERSION} is up to date", result.stdout, result.stderr)
        self.assertIn("releases/latest/download/get.sh", (self.root / "urls").read_text())
        result = subprocess.run(["zsh", "-ic", "ssc-update --extras --skip-deps"], env=env,
                                capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=120)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("_ssc_extras=yes", (self.home / ".zshrc").read_text())
        self.assertTrue(list((self.home / "SSC Backups").glob("*_pre-update")))

    def test_checksum_mismatch_stops_before_anything_runs(self):
        result = self.run_get("1\n\n", "--skip-deps", checksum="0" * 64)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not match its SHA-256", result.stderr)
        self.assertFalse((self.home / ".local/share/hype-dotfiles/installer").exists())
        self.assertFalse((self.home / ".zshrc").exists())

    def test_unreleased_template_refuses_to_run(self):
        script = self.root / "template.sh"
        shutil.copy(ROOT / "get.sh", script)
        result = subprocess.run(["bash", script], input="1\n\n", text=True, capture_output=True,
                                env=self.env, start_new_session=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Use the get.sh attached to a release", result.stderr)
        self.assertFalse((self.root / "urls").exists())

    def test_cancel_paths_download_nothing(self):
        for answers in ("", "x\n", "X\n", "7\n", "1\nx\n", "2\n\n", "2\nn\n"):
            with self.subTest(answers=answers):
                result = self.run_get(answers)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertFalse((self.root / "urls").exists())

    def test_macos_offers_iterm2_only_when_it_is_missing(self):
        self.fake_mac()
        base = "install --yes {} --install-homebrew {}"
        cases = [
            ("missing, accepted", {"TERM_PROGRAM": "Apple_Terminal"}, "1\n\ny\n",
             base.format("--force-nano", "--macos-terminal --with-iterm2 --iterm2-profile"), True),
            ("missing, default no", {"TERM_PROGRAM": "Apple_Terminal"}, "1\n\n\n",
             base.format("--force-nano", "--macos-terminal"), True),
            ("running in iTerm2", {"TERM_PROGRAM": "iTerm.app"}, "1\nn\n",
             base.format("--no-force-nano", "--fonts --iterm2-profile"), False),
            ("iTerm2 inside tmux", {"TERM_PROGRAM": "tmux", "LC_TERMINAL": "iTerm2"}, "1\n\n",
             base.format("--force-nano", "--fonts --iterm2-profile"), False),
        ]
        for name, env, answers, expected, asked in cases:
            with self.subTest(name):
                (self.root / "python-calls").unlink(missing_ok=True)
                result = self.run_get(answers, env=env)
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(self.calls(), [expected])
                self.assertEqual("Install iTerm2 through Homebrew?" in result.stdout, asked)

        (self.home / "Applications/iTerm.app").mkdir(parents=True)
        (self.root / "python-calls").unlink()
        result = self.run_get("1\n\n", env={"TERM_PROGRAM": "Apple_Terminal"})
        self.assertEqual(self.calls(), [base.format("--force-nano", "--macos-terminal --iterm2-profile")])
        self.assertNotIn("Install iTerm2 through Homebrew?", result.stdout)
        self.assertIn("iTerm2 is installed", result.stdout)

        (self.root / "python-calls").unlink()
        self.run_get("2\ny\n")
        self.assertEqual(self.calls(), ["restore --yes --macos-terminal"])

    def test_install_py_accepts_the_options_get_sh_passes(self):
        result = subprocess.run(
            ["python3", ROOT / "install.py", "install", "--dry-run", "--fonts"],
            capture_output=True, text=True, env=dict(os.environ, HOME=str(self.home)))
        if os.uname().sysname == "Darwin":
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Would install MesloLGS NF", result.stdout)
        else:
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("require macOS", result.stderr)


if __name__ == "__main__":
    unittest.main()
