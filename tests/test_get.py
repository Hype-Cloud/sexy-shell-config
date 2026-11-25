"""Tests for the curl bootstrap (get.sh) against a locally built release."""
import hashlib
import os
import pty
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import time
import unittest

ROOT = Path(__file__).resolve().parents[1]
VERSION = "v9.9.9"
IGNORED = {".git", "__pycache__", "dist"}


def render(template, version, checksum, brew=None):
    script = template.replace("@SSC_VERSION@", version).replace("@SSC_SHA256@", checksum)
    if brew:  # Tests cannot create /opt/homebrew, so point the script elsewhere.
        root = Path(brew).parents[2]
        script = script.replace("SSC_BREW=/opt/homebrew/bin/brew", f"SSC_BREW={brew}")
        # The Command Line Tools and their request file are system paths too.
        script = script.replace("SSC_CLT=/Library/Developer/CommandLineTools", f"SSC_CLT={root}/clt")
        script = script.replace("SSC_CLT_REQUEST=/tmp/", f"SSC_CLT_REQUEST={root}/")
        script = script.replace("SSC_CLT_SEARCH_LIMIT=600", "SSC_CLT_SEARCH_LIMIT=2")
    return script


class GetScriptBase(unittest.TestCase):
    """A local release, fake system commands and helpers for running get.sh."""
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
        self.brew = self.root / "homebrew/bin/brew"
        # Apple's Command Line Tools are installed unless a test removes them.
        self.clt_git = self.root / "clt/usr/bin/git"
        self.clt_git.parent.mkdir(parents=True)
        self.clt_git.touch()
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
        self.tool("uname", 'case "$1" in -s) echo Linux ;; -m) echo x86_64 ;; *) /usr/bin/uname "$@" ;; esac\n')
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

    def fake_mac(self, translated="0"):
        self.tool("uname", 'case "$1" in -s) echo Darwin ;; -m) echo arm64 ;; *) /usr/bin/uname "$@" ;; esac\n')
        # Without the Command Line Tools, so the fake python3 on PATH is used,
        # also on a real Mac with a working /usr/bin/python3.
        self.tool("xcode-select", "exit 2\n")
        self.tool("sysctl", f'''
            case "$2" in
              hw.optional.arm64) echo 1 ;;
              sysctl.proc_translated) echo {translated} ;;
              *) exit 1 ;;
            esac
        ''')
        self.brew.parent.mkdir(parents=True, exist_ok=True)
        self.brew.write_text(f'#!/bin/sh\necho "brew $*" >> "{self.root}/brew-calls"\n')
        self.brew.chmod(0o755)
        self.tool("python3", f'''
            [ "$1" = -c ] && exit 0
            shift 4  # -B -E -s install.py
            echo "$*" >> "{self.root}/python-calls"
        ''')

    def run_get(self, answers, *args, checksum=None, env=None, version=VERSION):
        script = self.root / "get.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), version, checksum or self.checksum, self.brew))
        return subprocess.run(["bash", script, *args], input=answers, text=True, capture_output=True,
                              env=dict(self.env, **(env or {})), start_new_session=True, timeout=120)

    def calls(self):
        path = self.root / "python-calls"
        return path.read_text().splitlines() if path.exists() else []


class GetScriptTests(GetScriptBase):
    def test_install_update_and_restore_end_to_end(self):
        (self.home / ".zshrc").write_text("# original\n")
        result = self.run_get("1\n\n", "--skip-deps")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        installer = self.home / ".local/share/ssc/installer"
        self.assertTrue((installer / "install.py").is_file())
        self.assertEqual((self.home / ".zshrc").read_bytes(), (ROOT / "config/zshrc").read_bytes())
        self.assertIn("To restore your shell from before SSC, type: ssc-restore", result.stdout)
        backup_readme = next((self.home / "SSC Backups").glob("*_pre-install")).joinpath("README.txt").read_text()
        self.assertIn("type ssc-restore in a terminal", backup_readme)
        self.assertIn(f"If the shell does not start, run:\n  {installer / 'install.sh'} restore", backup_readme)
        self.assertIn("run exec zsh -l to load SSC", result.stdout)
        self.assertIn("your new alias reload restarts the shell", result.stdout)
        self.assertEqual(list((self.home / ".local/share/ssc").glob("download.*")), [])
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
        data = self.home / ".local/share/ssc"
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
        self.assertIn("first SSC installation, type ssc-restore", result.stdout)
        self.assertLess(result.stdout.index("Backup of your current"), result.stdout.index("Applying configuration"))
        self.assertEqual((data / "version").read_text().strip(), "v9.9.10")
        rc = (self.home / ".zshrc").read_text()
        self.assertIn("# A change in the new release", rc)
        self.assertIn("_ssc_extras=yes", rc)  # Remembered from the first installation.
        self.assertIn("_ssc_force_nano=no", rc)
        saved = (backup / "home/.zshrc").read_text()
        self.assertIn("_ssc_extras=yes", saved)
        self.assertNotIn("# A change in the new release", saved)

    def test_failed_update_keeps_the_working_installation(self):
        data = self.home / ".local/share/ssc"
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
        # A set HOMEBREW_PREFIX keeps a real Homebrew's curl from replacing the fake one on a Mac.
        env = dict(self.env, PATH=f"{self.bin}:{os.environ['PATH']}", HOMEBREW_PREFIX=str(self.root / "no-brew"))
        result = subprocess.run(["zsh", "-ic", "ssc-update"], env=env, capture_output=True, text=True,
                                stdin=subprocess.DEVNULL, timeout=120)
        self.assertIn(f"{VERSION} is up to date", result.stdout, result.stderr)
        self.assertIn("releases/latest/download/get.sh", (self.root / "urls").read_text())
        result = subprocess.run(["zsh", "-ic", "ssc-update --extras --skip-deps"], env=env,
                                capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=120)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("_ssc_extras=yes", (self.home / ".zshrc").read_text())
        self.assertTrue(list((self.home / "SSC Backups").glob("*_pre-update")))

    def test_ssc_restore_asks_and_then_uses_the_installers_restore(self):
        if not shutil.which("zsh"):
            self.skipTest("zsh is required")
        data = self.home / ".local/share/ssc"
        (self.home / ".zshrc").write_text("# original\n")
        self.assertEqual(self.run_get("1\n\n", "--skip-deps").returncode, 0)
        env = dict(self.env, PATH=f"{self.bin}:{os.environ['PATH']}", HOMEBREW_PREFIX=str(self.root / "no-brew"))

        def restore(answer):
            return subprocess.run(["zsh", "-ic", "ssc-restore"], input=answer, text=True, env=env,
                                  capture_output=True, timeout=120)

        result = restore("n\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Canceled.", result.stdout)
        self.assertNotEqual((self.home / ".zshrc").read_text(), "# original\n")
        result = restore("y\n")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual((self.home / ".zshrc").read_text(), "# original\n")
        self.assertFalse((data / "state.json").exists())
        self.assertFalse((data / "version").exists())
        self.assertTrue(list((self.home / "SSC Backups").glob("*_pre-restore")))

    def test_answers_from_a_redirected_file_are_read_in_order(self):
        # Reopening /dev/stdin would restart a file at the top for every question.
        answers = self.root / "answers"
        answers.write_text("1\n\n")
        script = self.root / "get.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), VERSION, self.checksum, self.brew))
        with answers.open() as stdin:
            result = subprocess.run(["bash", script, "--skip-deps"], stdin=stdin, text=True, capture_output=True,
                                    env=self.env, start_new_session=True, timeout=120)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("_ssc_force_nano=yes", (self.home / ".zshrc").read_text())

    def test_checksum_mismatch_stops_before_anything_runs(self):
        result = self.run_get("1\n\n", "--skip-deps", checksum="0" * 64)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("does not match its SHA-256", result.stderr)
        self.assertFalse((self.home / ".local/share/ssc/installer").exists())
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


class BootstrapTests(GetScriptBase):
    """Clean-system bootstrap: architecture, Rosetta, Homebrew and Python.

    These are simulations with fake system commands. They cannot replace a
    run on a freshly set up Mac.
    """

    def source(self, body, answers="", env=None, path=None):
        script = self.root / "functions.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), VERSION, self.checksum, self.brew))
        environment = dict(self.env, **(env or {}))
        if path is not None:
            environment["PATH"] = path
        return subprocess.run(["/bin/bash", "-c", f'source "{script}"; {body}'], input=answers, text=True,
                              capture_output=True, env=environment, start_new_session=True, timeout=60)

    def log_tool(self, name, extra=""):
        self.tool(name, f'echo "{name} $*" >> "{self.root}/log"\n{extra}')

    def log(self):
        path = self.root / "log"
        return path.read_text().splitlines() if path.exists() else []

    # Architecture

    def test_intel_macs_are_refused_before_anything_is_installed(self):
        self.tool("sysctl", "exit 1\n")
        result = self.source("ensure_native_mac")
        self.assertEqual(result.returncode, 1)
        self.assertIn("needs a Mac with Apple silicon", result.stderr)

    def test_native_apple_silicon_continues(self):
        self.fake_mac()
        self.log_tool("arch")
        self.assertEqual(self.source("ensure_native_mac; echo continued").stdout.strip(), "continued")
        self.assertEqual(self.log(), [])

    def test_rosetta_terminal_restarts_the_installer_natively(self):
        self.fake_mac(translated="1")
        self.log_tool("arch", 'echo "relaunch=$SSC_ARM64_RELAUNCH" >> "$0.env"\n')
        # bash -c "$(curl ...)": the script text is run again as ARM64.
        result = self.source("ensure_native_mac --update")
        self.assertEqual(result.returncode, 0, result.stderr)
        call = self.log()[0]
        self.assertTrue(call.startswith("arch -arm64 /bin/bash -c "), call)
        self.assertTrue(call.endswith(" --update"), call)
        self.assertEqual((self.bin / "arch.env").read_text().strip(), "relaunch=1")
        # bash get.sh: the file is run again as ARM64.
        (self.root / "log").unlink()
        self.run_get("x\n")
        self.assertIn(f"arch -arm64 /bin/bash {self.root / 'get.sh'}", self.log()[0])

    def test_rosetta_restart_happens_only_once(self):
        self.fake_mac(translated="1")
        result = self.source("ensure_native_mac", env={"SSC_ARM64_RELAUNCH": "1"})
        self.assertEqual(result.returncode, 1)
        self.assertIn("could not start without Rosetta", result.stderr)

    def test_unsupported_linux_architectures_are_refused(self):
        self.tool("uname", 'case "$1" in -s) echo Linux ;; -m) echo aarch64 ;; *) /usr/bin/uname "$@" ;; esac\n')
        result = self.run_get("1\n\n")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SSC supports Macs with Apple silicon and x86-64", result.stderr)
        self.assertFalse((self.root / "urls").exists())

    # Homebrew

    def write_homebrew_installer(self, body):
        (self.release / "install.sh").write_text(body)

    def fake_sudo(self, works=True):
        self.tool("sudo", f'echo "sudo $*" >> "{self.root}/log"\nexit {0 if works else 1}\n')

    def test_missing_homebrew_asks_once_then_installs_without_further_prompts(self):
        self.fake_sudo()
        # The installer sees a zsh setup that already loads Homebrew, so its
        # "Next steps" do not ask the user to edit ~/.zprofile or PATH.
        self.write_homebrew_installer(
            f'echo "homebrew-installer" >> "{self.root}/log"\n'
            f'mkdir -p "{self.brew.parent}"; printf "#!/bin/sh\\n" > "{self.brew}"; chmod +x "{self.brew}"\n'
            f'echo "noninteractive=$NONINTERACTIVE"; echo "shell=$SHELL"; echo "path=${{PATH%%:*}}"\n'
            f'echo "zdotdir=$ZDOTDIR"; echo "zprofile=$(cat "$ZDOTDIR/.zprofile")"\n')
        result = self.source("ensure_homebrew", "\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("SSC needs administrator permission to install Homebrew. This is a one-time setup.",
                      result.stdout)
        self.assertIn("Your password will not be stored.", result.stdout)
        log = self.log()
        self.assertTrue(log[0].startswith("sudo -v -p "), log)  # The password, asked the standard way.
        self.assertLess(log.index("homebrew-installer"), log.index("sudo -k"))  # Forgotten afterwards.
        self.assertIn("noninteractive=1", result.stdout)
        self.assertIn("shell=/bin/zsh", result.stdout)
        self.assertIn(f"path={self.brew.parent}", result.stdout)
        self.assertIn(f'zprofile=eval "$({self.brew} shellenv)"', result.stdout)
        zdotdir = result.stdout.split("zdotdir=")[1].split()[0]
        self.assertFalse(Path(zdotdir).exists())  # Removed afterwards.
        self.assertIn("nothing else to set up", result.stdout)
        self.assertEqual((self.root / "urls").read_text().strip(),
                         "https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh")
        # Homebrew present: no question, no sudo, no download.
        (self.root / "urls").unlink()
        (self.root / "log").unlink()
        result = self.source("ensure_homebrew")
        self.assertEqual((result.returncode, result.stdout), (0, ""))
        self.assertFalse((self.root / "urls").exists())
        self.assertEqual(self.log(), [])

    def test_declining_homebrew_or_lacking_admin_rights_changes_nothing(self):
        self.fake_sudo()
        self.write_homebrew_installer(f'echo "homebrew-installer" >> "{self.root}/log"\n')
        result = self.source("ensure_homebrew", "n\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("SSC needs Homebrew on a Mac", result.stderr)
        self.assertEqual(self.log(), [])
        self.fake_sudo(works=False)  # Wrong password or not an administrator.
        result = self.source("ensure_homebrew", "y\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("needs an administrator account", result.stderr)
        self.assertNotIn("homebrew-installer", self.log())

    def test_homebrew_installer_failures_are_explained(self):
        self.fake_sudo()
        self.write_homebrew_installer("exit 1\n")
        result = self.source("ensure_homebrew", "\n")
        self.assertIn("Homebrew could not be installed", result.stderr)
        self.assertIn("sudo -k", self.log())  # Forgotten also after a failure.
        # An installer that ends without the native Homebrew, for example an
        # Intel Homebrew in /usr/local, is not accepted.
        self.write_homebrew_installer("exit 0\n")
        result = self.source("ensure_homebrew", "\n")
        self.assertIn("SSC needs the native Apple silicon Homebrew", result.stderr)

    # Command Line Tools

    def fake_command_line_tools(self, offered=True):
        """A Mac without the Command Line Tools whose update service offers them."""
        self.clt_git.unlink()
        listing = ("Software Update found the following new or updated software:\n"
                   "* Label: Command Line Tools for Xcode-26.1\n"
                   "\tTitle: Command Line Tools for Xcode, Version: 26.1, Size: 900000KiB\n") if offered else ""
        self.tool("softwareupdate", f'''
            echo "softwareupdate $* request=$(test -e "{self.root}/.com.apple.dt.CommandLineTools.installondemand.in-progress" && echo yes)" >> "{self.root}/log"
            case "$1" in
              -l) printf '{listing}' ;;
              -i) printf 'Downloading: 50.00%%\\r'; mkdir -p "{self.clt_git.parent}"; touch "{self.clt_git}" ;;
            esac
        ''')
        self.tool("xcode-select", f'echo "xcode-select $*" >> "{self.root}/log"\n')
        # sudo -n runs the command, like a remembered authorization.
        self.tool("sudo", f'echo "sudo $*" >> "{self.root}/log"\n[ "$1" = -n ] || exit 0\nshift\nexec "$@"\n')
        self.write_homebrew_installer(
            f'echo "homebrew-installer clt=$(test -e "{self.clt_git}" && echo yes)" >> "{self.root}/log"\n'
            f'mkdir -p "{self.brew.parent}"; printf "#!/bin/sh\\n" > "{self.brew}"; chmod +x "{self.brew}"\n')

    def test_command_line_tools_are_installed_with_progress_before_homebrew(self):
        self.fake_command_line_tools()
        result = self.source("ensure_homebrew", "\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        # Without the password prompt and the keepalive, which runs on its own schedule.
        log = [line for line in self.log() if line not in ("sudo -k", "sudo -n -v") and not line.startswith("sudo -v")]
        self.assertEqual(log, [
            "softwareupdate -l request=yes",
            "sudo -n softwareupdate -i Command Line Tools for Xcode-26.1",
            "softwareupdate -i Command Line Tools for Xcode-26.1 request=yes",
            f"sudo -n xcode-select --switch {self.root / 'clt'}",
            "xcode-select --switch " + str(self.root / "clt"),
            "homebrew-installer clt=yes",  # Homebrew finds them and does not search again.
        ])
        self.assertFalse((self.root / ".com.apple.dt.CommandLineTools.installondemand.in-progress").exists())
        self.assertIn("Step 1 of 2: Apple's Command Line Tools", result.stdout)
        self.assertIn("This usually takes 5-20 minutes", result.stdout)
        self.assertIn("keep this window open", result.stdout)
        self.assertIn("Command Line Tools installed in 0:0", result.stdout)
        self.assertIn("Step 2 of 2: Homebrew", result.stdout)
        # Without a terminal there is no animation.
        self.assertNotIn("\r", result.stdout)

    def test_homebrew_gets_its_own_chance_when_apple_offers_no_tools(self):
        self.fake_command_line_tools(offered=False)
        result = self.source("ensure_homebrew", "\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Homebrew tries another way next", result.stdout)
        log = self.log()
        self.assertNotIn("softwareupdate -i", "\n".join(log))
        self.assertIn("homebrew-installer clt=", log)

    def test_a_search_apple_never_answers_is_stopped(self):
        self.fake_command_line_tools()
        self.tool("softwareupdate", f'echo "softwareupdate $*" >> "{self.root}/log"; exec sleep 30\n')
        started = time.monotonic()
        result = self.source("ensure_command_line_tools")
        self.assertLess(time.monotonic() - started, 15)  # The limit is 2 seconds in tests.
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Homebrew tries another way next", result.stdout)

    def test_manual_download_page_opens_and_the_installer_waits_for_the_tools(self):
        self.fake_command_line_tools(offered=False)
        self.tool("sw_vers", 'echo 26.1\n')
        # The person installs the package from the page; here, "open" does it.
        self.tool("open", f'echo "open $*" >> "{self.root}/log"; mkdir -p "{self.clt_git.parent}"; '
                          f'(sleep 1; touch "{self.clt_git}") &\n')
        result = self.source("wait_for_manual_command_line_tools")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("open https://developer.apple.com/download/all/?q=Command%20Line%20Tools%20for%20Xcode%2026",
                      self.log())
        self.assertIn('Download the newest "Command Line Tools for Xcode 26.x"', result.stdout)
        self.assertIn("SSC waits here and continues by itself", result.stdout)
        self.assertTrue(self.clt_git.exists())

    def test_installed_command_line_tools_are_not_searched_for(self):
        self.fake_sudo()
        self.log_tool("softwareupdate")
        self.write_homebrew_installer(f'mkdir -p "{self.brew.parent}"; printf "#!/bin/sh\\n" > "{self.brew}"; '
                                      f'chmod +x "{self.brew}"\n')
        result = self.source("ensure_homebrew", "\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("Step 1 of 2", result.stdout)
        self.assertFalse(any(line.startswith("softwareupdate") for line in self.log()))

    def test_progress_shows_a_bar_and_the_exit_status_in_a_terminal(self):
        script = self.root / "progress.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), VERSION, self.checksum, self.brew))
        body = (f'source "{script}"; log=$(mktemp); '
                '( printf "Downloading: 45.50%%\\r" >"$log"; sleep 2; exit 3 ) & '
                'progress Working $! "$log" || echo "status=$?"; '
                '( sleep 2 ) & progress Searching $! && echo "status=0"')
        pid, fd = pty.fork()
        if pid == 0:
            os.execve("/bin/bash", ["/bin/bash", "-c", body], dict(self.env, TERM="xterm", COLUMNS="60"))
        output = b""
        while True:
            try:
                chunk = os.read(fd, 4096)
            except OSError:
                break
            if not chunk:
                break
            output += chunk
        os.waitpid(pid, 0)
        text = output.decode()
        self.assertIn("[#########...........] 45% 0:0", text)
        self.assertIn("Working", text)
        self.assertIn("status=3", text)
        self.assertRegex(text, r"\[\.*####\.*\] 0:0\d Searching")
        self.assertIn("status=0", text)
        for frame in text.split("\r"):
            self.assertLessEqual(len(frame.replace("\x1b[K", "").rstrip("\n")), 80)

    def test_clean_mac_installs_homebrew_before_it_needs_python(self):
        self.fake_mac()
        self.fake_sudo()
        self.brew.unlink()
        self.write_homebrew_installer(f'echo "homebrew-installer" >> "{self.root}/log"; '
                                      f'printf "#!/bin/sh\\n" > "{self.brew}"; chmod +x "{self.brew}"\n')
        self.tool("python3", f'[ "$1" = -c ] && {{ echo "python-check" >> "{self.root}/log"; exit 0; }}\n'
                             f'echo "python-run $*" >> "{self.root}/log"\n')
        result = self.run_get("1\n\n\n\n")  # Install, Force Nano, no iTerm2, yes to Homebrew.
        self.assertEqual(result.returncode, 0, result.stderr)
        log = [line for line in self.log() if not line.startswith("sudo")]
        self.assertEqual(log[0], "homebrew-installer")
        self.assertEqual(log[1], "python-check")
        self.assertTrue(log[-1].startswith("python-run "), log)

    # Python

    def fake_python(self, path, works=True):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f'#!/bin/sh\n[ "$1" = -c ] && exit {0 if works else 1}\n')
        path.chmod(0o755)

    def test_python_prefers_the_native_homebrew_build(self):
        self.fake_python(self.brew.parent / "python3")
        self.fake_python(self.bin / "python3")
        self.tool("xcode-select", "exit 0\n")
        result = self.source("system=Darwin; find_python")
        self.assertEqual(result.stdout.strip(), str(self.brew.parent / "python3"))
        self.fake_python(self.brew.parent / "python3", works=False)  # Too old: skipped.
        self.tool("xcode-select", "exit 2\n")
        result = self.source("system=Darwin; find_python", path=str(self.bin))
        self.assertEqual(result.stdout.strip(), str(self.bin / "python3"))

    def test_system_python_stub_is_not_run_without_command_line_tools(self):
        self.tool("xcode-select", "exit 2\n")
        result = self.source("system=Darwin; find_python || echo none", path=str(self.bin))
        self.assertEqual(result.stdout.strip(), "none")
        if Path("/usr/bin/python3").exists():  # With the tools, /usr/bin/python3 is a real Python.
            self.tool("xcode-select", "exit 0\n")
            result = self.source("system=Darwin; find_python", path=str(self.bin))
            self.assertEqual(result.stdout.strip(), "/usr/bin/python3")

    def test_missing_python_on_macos_is_installed_with_homebrew_automatically(self):
        self.tool("xcode-select", "exit 2\n")
        self.brew.parent.mkdir(parents=True)
        self.brew.write_text(f'#!/bin/sh\necho "brew $* no_ask=$HOMEBREW_NO_ASK" >> "{self.root}/log"\n'
                             f'printf "#!/bin/sh\\nexit 0\\n" > "{self.brew.parent}/python3"\n'
                             f'/bin/chmod +x "{self.brew.parent}/python3"\n')
        self.brew.chmod(0o755)
        result = self.source("system=Darwin; ensure_python; echo \"python=$python\"", "", path=str(self.bin))
        self.assertEqual(result.returncode, 0, result.stderr)
        # Without Homebrew's own confirmation prompt.
        self.assertEqual(self.log(), ["brew install python3 no_ask=1"])
        self.assertIn(f"python={self.brew.parent / 'python3'}", result.stdout)

    def test_missing_python_on_ubuntu_is_installed_with_apt_after_consent(self):
        self.log_tool("sudo", 'exec "$@"\n')
        self.log_tool("id", 'echo 1000\n')
        self.log_tool("apt-get", f'[ "$1" = install ] && printf "#!/bin/sh\\nexit 0\\n" > "{self.bin}/python3" '
                                 f'&& /bin/chmod +x "{self.bin}/python3"; exit 0\n')
        result = self.source("system=Linux; ensure_python", "no\n", path=str(self.bin))
        self.assertIn("sudo apt install python3", result.stderr)
        result = self.source("system=Linux; ensure_python; echo \"python=$python\"", "y\n", path=str(self.bin))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("sudo apt-get install -y python3", self.log())
        self.assertIn(f"python={self.bin / 'python3'}", result.stdout)
