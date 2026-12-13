"""Tests for the curl bootstrap (get.sh) against a locally built release."""
import hashlib
import os
import re
import pty
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
VERSION = "v9.9.9"
IGNORED = {".git", "__pycache__", "dist"}


def render(template, version, checksum, brew=None):
    script = template.replace("@SSC_VERSION@", version).replace("@SSC_SHA256@", checksum)
    if brew:  # Tests cannot create /opt/homebrew, so point the script elsewhere.
        script = script.replace("SSC_BREW=/opt/homebrew/bin/brew", f"SSC_BREW={brew}")
        root = Path(brew).parents[2]
        script = script.replace("SSC_CLT_REQUEST=/tmp/", f"SSC_CLT_REQUEST={root}/")
        script = script.replace("SSC_CLT_SEARCH_LIMIT=120", "SSC_CLT_SEARCH_LIMIT=2")
        script = script.replace("SSC_CLT_STALL_LIMIT=300", "SSC_CLT_STALL_LIMIT=2")
        # The host's own apps (a real iTerm2 on a test Mac) must not decide the flow.
        script = script.replace("SSC_APPLICATIONS=/Applications", f"SSC_APPLICATIONS={root}/Applications")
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
        # touch_id.sh never reads the host's /etc/pam.d in these tests.
        self.env = {"HOME": str(self.home), "PATH": f"{self.bin}:/usr/bin:/bin", "TERM": "dumb",
                    "LANG": "C.UTF-8", "SSC_PAM_DIR": str(self.root / "pam.d"), **sandbox.ENV}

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
        # Spotlight on a test Mac would find the host's iTerm2.
        self.tool("mdfind", "exit 0\n")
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
        """install.py's arguments, without --keep-installer, which every run gets."""
        path = self.root / "python-calls"
        lines = path.read_text().splitlines() if path.exists() else []
        for line in lines:
            self.assertRegex(line, r" --keep-installer=v\S+")
        return [re.sub(r" --keep-installer=v\S+", "", line) for line in lines]


class GetScriptTests(GetScriptBase):
    def test_install_update_and_restore_end_to_end(self):
        (self.home / ".zshrc").write_text("# original\n")
        result = self.run_get("1\n\n", "--skip-deps")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        installer = self.home / ".local/share/ssc/installer"
        self.assertTrue((installer / "install.py").is_file())
        self.assertEqual((self.home / ".zshrc").read_bytes(), (ROOT / "config/zshrc").read_bytes())
        # The end of the installation: what happened, the one command to run, then the first commands.
        self.assertIn("Installation complete\nYour shell configuration is ready.\nBackup: ", result.stdout)
        self.assertIn("ssc-restore  Restore your original shell configuration", result.stdout)
        self.assertNotIn("\nAliases\n", result.stdout)  # The full table stays in tips and aliases.
        backup_readme = next((self.home / "SSC Backups").glob("*_pre-install")).joinpath("README.txt").read_text()
        self.assertIn("type ssc-restore (or ssc restore) in a terminal", backup_readme)
        self.assertIn(f"If the shell does not start, run:\n  {installer / 'install.sh'} restore", backup_readme)
        self.assertIn("Next step\nRun this command to start using SSC:\n  exec zsh -l\n", result.stdout)
        self.assertIn("reload       Restart Zsh", result.stdout)
        self.assertLess(result.stdout.index("Next step"), result.stdout.index("Make yourself at home"))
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

        def pump(seconds, until=None):
            """Read until `until` appears, the terminal closes (False) or time runs out."""
            end = time.monotonic() + seconds
            while time.monotonic() < end:
                if until is not None and until in output:
                    return True
                if select.select([fd], [], [], 0.1)[0]:
                    try:
                        chunk = os.read(fd, 65536)
                    except OSError:
                        return False
                    if not chunk:
                        return False
                    output.extend(chunk)
            return until is None

        def answer(question, text):
            # Answer only once the question is on screen; if get.sh ended
            # instead, say so with its output rather than an EIO from the write.
            self.assertTrue(pump(30, question), f"get.sh did not ask {question!r}:\n"
                                                + output.decode(errors="replace"))
            os.write(fd, text)

        answer(b"Your choice [1/2/X, Enter for 1]", b"1\r")
        answer(b"Use Nano as your default terminal editor?", b"\r")
        still_running = pump(30)
        if still_running:
            os.kill(pid, signal.SIGKILL)
        os.waitpid(pid, 0)
        os.close(fd)
        self.assertFalse(still_running, "get.sh kept waiting for input after the installation")
        self.assertIn("Installation complete", output.decode(errors="replace"))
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

    def test_install_or_update_over_an_existing_installation_offers_powershell_7(self):
        # #70/#71: get.ps1 runs get.sh's menu in each chosen WSL distribution, on
        # its console. Over an existing installation it offers PowerShell 7 like
        # ssc update does; a failure in that separate step leaves SSC as it is.
        import pty, select, time
        self.assertEqual(self.run_get("1\n\n", "--skip-deps").returncode, 0)
        zshrc = (self.home / ".zshrc").read_bytes()
        self.tool("pwsh", "exit 1\n")  # This system's own PowerShell 7, broken.
        script = self.root / "get.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), VERSION, self.checksum, self.brew))
        pid, fd = pty.fork()
        if pid == 0:
            os.execve("/bin/bash", ["bash", str(script), "--skip-deps"], self.env)
        output, answered, status = bytearray(), 0, None
        deadline = time.time() + 120
        while time.time() < deadline and status is None:
            if select.select([fd], [], [], 0.1)[0]:
                try:
                    output.extend(os.read(fd, 65536))
                except OSError:
                    pass
            prompts = output.count(b"Your choice") + output.count(b"[y/N]") + output.count(b"[Y/n]")
            if prompts > answered:
                tail = bytes(output[-300:])
                answer = (b"1\n" if answered == 0 else b"y\n" if b"PowerShell 7 as well? [y/N]" in tail
                          else b"\n" if b"editor? [Y/n]" in tail else b"n\n")
                os.write(fd, answer)
                answered += 1
            done, code = os.waitpid(pid, os.WNOHANG)
            if done == pid:
                status = os.waitstatus_to_exitcode(code)
        os.close(fd)
        text = output.decode(errors="replace")
        self.assertEqual(status, 0, text)
        self.assertIn("Set up PowerShell 7 as well? [y/N]", text)
        self.assertEqual((self.home / ".zshrc").read_bytes(), zshrc)
        started = subprocess.run(["zsh", "--no-globalrcs", "-ic", "print -r -- started"], env=self.env,
                                 capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60)
        self.assertEqual(started.stdout.strip(), "started", started.stderr)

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
        self.assertIn(f"Update complete\nUpdated Sexy Shell Config from {VERSION} to v9.9.10.\nBackup: {backup}\n", result.stdout)
        self.assertIn("Shell configuration applied.", result.stdout)
        self.assertIn("Next step\nRun this command to load the update:\n  exec zsh -l\n", result.stdout)
        # An update reports what changed; it does not repeat the first-run list or the restore hint.
        self.assertNotIn("Make yourself at home", result.stdout)
        self.assertNotIn("ssc-restore", result.stdout)
        self.assertLess(result.stdout.index("Backup of your current"), result.stdout.index("Setting up your shell"))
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

    # Where a stop (SIGKILL: nothing runs after it) leaves the installer copy
    # that install.py keeps under its lock (#48, SSC-A03).
    STOPS = {
        "between the renames": "        os.rename(kept, previous)\n",
        "after the renames": "    move_root(kept)\n",
        "after the version file": '                    write(data / "version", ((version + "\\n").encode(), 0o644))\n',
        # After the configuration transaction (this release changes .zshrc), before the version file.
        "after the configuration": "                write(pending, None)\n",
    }

    def get_script(self, version, stop=None):
        """get.sh for a new release VERSION; its installer is killed at STOP."""
        def change(source):
            if stop == "after the configuration":
                with (source / "config/zshrc").open("a") as zshrc:
                    zshrc.write("\n# changed in this release\n")
            if stop:
                code = (source / "install.py").read_text()
                line = self.STOPS[stop]
                indent = line[:len(line) - len(line.lstrip())]
                self.assertEqual(code.count(line), 1)
                (source / "install.py").write_text(
                    code.replace(line, line + indent + "os.kill(os.getpid(), signal.SIGKILL)\n"))
        checksum = self.build_release(version, change)
        script = self.root / f"get-{version}.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), version, checksum))
        return script

    def update(self, script):
        return subprocess.run(["bash", script, "--update", "--skip-deps"], input="", text=True,
                              capture_output=True, env=self.env, start_new_session=True, timeout=120)

    def kept(self):
        """The kept copy's version, the previous copy's and the version file."""
        data = self.home / ".local/share/ssc"

        def mark(name):
            path = data / name
            if not path.exists():
                return None
            return (path / ".ssc-version").read_text().strip() if (path / ".ssc-version").exists() else "unmarked"
        version = (data / "version").read_text().strip() if (data / "version").exists() else None
        return mark("installer"), mark("installer.previous"), version

    def assert_settled(self, version):
        data = self.home / ".local/share/ssc"
        self.assertEqual(self.kept(), (version, None, version))
        self.assertEqual([path.name for path in data.glob("installer.discard-*")], [])
        self.assertEqual([path.name for path in data.glob("download.*")], [])

    def test_a_stopped_update_leaves_a_working_copy_and_the_next_run_settles_it(self):
        self.assertEqual(self.run_get("1\n\n", "--skip-deps").returncode, 0)
        self.assert_settled(VERSION)
        # Each update is to a newer release than the last, as real updates are
        # (an update never steps back): stopped at v9.9.10+2n, settled at v9.9.11+2n.
        stopped = {"between the renames": (None, VERSION, VERSION),
                   "after the renames": ("v9.9.12", VERSION, VERSION),
                   "after the version file": ("v9.9.14", VERSION, "v9.9.14"),
                   "after the configuration": ("v9.9.16", VERSION, VERSION)}
        current = VERSION
        for number, (stop, expected) in enumerate(stopped.items()):
            with self.subTest(stop):
                expected = tuple(current if value == VERSION else value for value in expected)
                result = self.update(self.get_script(f"v9.9.{10 + 2 * number}", stop))
                self.assertEqual(result.returncode, 137, result.stdout + result.stderr)
                self.assertEqual(self.kept(), expected)
                if stop == "after the configuration":
                    # The configuration is the new copy's: settling keeps that copy and names it.
                    data = self.home / ".local/share/ssc"
                    subprocess.run([sys.executable, "-B", "-c", "import sys, pathlib; sys.path.insert(0, sys.argv[1]); "
                                    "import install; install.settle_installer(pathlib.Path(sys.argv[2]))",
                                    str(data / "installer"), str(data)], check=True, capture_output=True)
                    self.assertEqual(self.kept(), ("v9.9.16", None, "v9.9.16"))
                current = f"v9.9.{11 + 2 * number}"
                result = self.update(self.get_script(current))
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assert_settled(current)

    def test_restore_works_offline_after_an_update_stopped_between_the_renames(self):
        if not shutil.which("zsh"):
            self.skipTest("zsh is required")
        (self.home / ".zshrc").write_text("# original\n")
        self.assertEqual(self.run_get("1\n\n", "--skip-deps").returncode, 0)
        self.assertEqual(self.update(self.get_script("v9.9.10", "between the renames")).returncode, 137)
        self.assertEqual(self.kept(), (None, VERSION, VERSION))
        # No network: curl fails. ssc-restore uses the previous copy.
        self.tool("curl", "exit 7\n")
        env = dict(self.env, PATH=f"{self.bin}:{os.environ['PATH']}", HOMEBREW_PREFIX=str(self.root / "no-brew"))
        result = subprocess.run(["zsh", "-ic", "ssc-restore"], input="y\n", text=True, env=env,
                                capture_output=True, timeout=120)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual((self.home / ".zshrc").read_text(), "# original\n")

    def test_two_updates_at_once_end_with_one_named_copy(self):
        self.assertEqual(self.run_get("1\n\n", "--skip-deps").returncode, 0)
        scripts = [self.get_script(version) for version in ("v9.9.30", "v9.9.31")]
        runs = [subprocess.Popen(["bash", script, "--update", "--skip-deps"], stdin=subprocess.DEVNULL,
                                 stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=self.env,
                                 start_new_session=True) for script in scripts]
        for run in runs:
            output = run.communicate(timeout=120)[0]
            self.assertEqual(run.returncode, 0, output)
        kept = self.kept()[0]
        self.assertIn(kept, ("v9.9.30", "v9.9.31"))
        self.assert_settled(kept)

    def test_update_from_the_layout_of_v1_1_settles_a_stopped_run(self):
        # v1.1.x kept no mark in its copy; a stopped run left both copies.
        data = self.home / ".local/share/ssc"
        self.assertEqual(self.run_get("1\n\n", "--skip-deps").returncode, 0)
        (data / "installer/.ssc-version").unlink()
        shutil.copytree(data / "installer", data / "installer.previous")
        (data / "version").write_text("v1.1.0\n")
        result = self.update(self.get_script("v9.9.40"))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Updated Sexy Shell Config from v1.1.0 to v9.9.40.", result.stdout)
        self.assert_settled("v9.9.40")

    def test_an_update_never_steps_back_from_a_newer_pre_release(self):
        # #72: a tester's pre-release is newer than the latest release, whose
        # get.sh (and an older release's get.sh, through ssc update) must not
        # replace it with an older version.
        if not shutil.which("zsh"):
            self.skipTest("zsh is required")
        data = self.home / ".local/share/ssc"
        self.assertEqual(self.run_get("1\n\n", "--skip-deps").returncode, 0)
        (data / "version").write_text("v9.9.10-beta.1\n")
        before = {path: path.read_bytes() for path in (self.home / ".zshrc", data / "state.json")}
        result = self.run_get("", "--update", "--skip-deps")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"Sexy Shell Config v9.9.10-beta.1 is installed, newer than {VERSION}. Nothing was changed.",
                      result.stdout)
        self.assertNotIn("Updating", result.stdout)
        # ssc update reads the downloaded get.sh's version and does not run it.
        env = dict(self.env, PATH=f"{self.bin}:{os.environ['PATH']}", HOMEBREW_PREFIX=str(self.root / "no-brew"))
        result = subprocess.run(["zsh", "-ic", "ssc-update"], env=env, capture_output=True, text=True,
                                stdin=subprocess.DEVNULL, timeout=120)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn(f"SSC v9.9.10-beta.1 is newer than the latest release, {VERSION}. Nothing was changed.",
                      result.stdout)
        self.assertNotIn("Sexy Shell Config", result.stdout)  # get.sh did not run.
        self.assertEqual({path: path.read_bytes() for path in before}, before)
        self.assertEqual((data / "version").read_text(), "v9.9.10-beta.1\n")
        # The installer's own menu does not install over it either.
        result = self.run_get("1\n", "--skip-deps")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn(f"SSC v9.9.10-beta.1 is installed, newer than this installer ({VERSION}). "
                      f"To go back to {VERSION}, type ssc-restore first", result.stderr)
        self.assertEqual({path: path.read_bytes() for path in before}, before)
        # An earlier pre-release of the same version is older: the release replaces it.
        (data / "version").write_text(f"{VERSION}-rc.2\n")
        result = self.run_get("", "--update", "--skip-deps")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn(f"Updating Sexy Shell Config from {VERSION}-rc.2 to {VERSION}.", result.stdout)
        self.assertEqual((data / "version").read_text().strip(), VERSION)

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

        def restore(answer, command="ssc-restore"):
            return subprocess.run(["zsh", "-ic", command], input=answer, text=True, env=env,
                                  capture_output=True, timeout=120)

        result = restore("n\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("Canceled.", result.stdout)
        # [Y/n] (#107): anything else asks again; from a pipe Enter is not a
        # yes, and the end of input cancels.
        result = restore("maybe\n\nNO\n")
        self.assertEqual(result.returncode, 1)
        self.assertEqual(result.stdout.count("Enter y or n (Enter for yes)."), 2)
        self.assertIn("[Y/n]", result.stdout)
        self.assertIn("Canceled.", restore("").stdout)
        self.assertNotEqual((self.home / ".zshrc").read_text(), "# original\n")
        self.assertNotEqual((self.home / ".zshrc").read_text(), "# original\n")
        # --offline (#107): restore here is local anyway, so it is accepted.
        result = restore("y\n", "ssc restore --offline")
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
        self.assertIn("Download verification failed (SHA-256 mismatch). SSC stopped before running anything from the downloaded archive.", result.stderr)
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

    def test_the_windows_installer_learns_how_get_sh_ended(self):
        # get.ps1 sets SSC_RESULT (audit SSC-A05): a cancel on an installed
        # system must not look like a finished installation.
        result_file = self.root / "result"
        for answers, word in (("", "canceled"), ("x\n", "canceled"), ("1\nx\n", "canceled"), ("2\nn\n", "canceled"),
                              ("1\n\n", "install"), ("1\n\n", "install"), ("x\n", "canceled"), ("2\ny\n", "restore")):
            with self.subTest(answers=answers, word=word):
                result_file.unlink(missing_ok=True)
                result = self.run_get(answers, "--skip-deps", env={"SSC_RESULT": str(result_file)})
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(result_file.read_text(), word + "\n")
        result_file.unlink()
        self.assertEqual(self.run_get("x\n").returncode, 0)  # Without SSC_RESULT nothing is written.
        self.assertFalse(result_file.exists())

    def test_enter_in_the_menu_installs(self):
        result_file = self.root / "result"
        result = self.run_get("\n\n", "--skip-deps", env={"SSC_RESULT": str(result_file)})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Your choice [1/2/X, Enter for 1]", result.stdout)
        self.assertEqual(result_file.read_text(), "install\n")

    def test_recommended_setup_from_windows_asks_no_routine_question(self):
        # get.ps1's Recommended setup (#115): no menu, Nano, PowerShell 7 in
        # Linux left off; each default said in one line.
        self.fake_mac()
        self.tool("pwsh", "exit 0\n")
        env = {"TERM_PROGRAM": "iTerm.app", "SSC_SETUP_MODE": "recommended"}
        result = self.run_get("", env=env)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertNotIn("Your choice", result.stdout)
        self.assertNotIn("[Y/n]", result.stdout)
        self.assertIn("Recommended setup: Nano is your default terminal editor.", result.stdout)
        # Not asked, so not explained (#108).
        self.assertNotIn("grandma", result.stdout)
        self.assertNotIn("No keeps your current editor", result.stdout)
        self.assertIn("Recommended setup: PowerShell 7 in Linux is not set up", result.stdout)
        self.assertEqual(self.calls(), ["install --yes --force-nano --fonts --iterm2-profile --no-powershell"])
        # Any other value is Custom: the menu asks.
        result = self.run_get("x\n", env=dict(env, SSC_SETUP_MODE="custom"))
        self.assertIn("Your choice [1/2/X, Enter for 1]", result.stdout)

    def test_recommended_setup_keeps_the_editor_preference(self):
        # #115: Recommended never overrides an editor of the account's own,
        # nor an earlier answer; without either, Nano.
        self.fake_mac()
        base = {"TERM_PROGRAM": "iTerm.app", "SSC_SETUP_MODE": "recommended"}
        cases = (
            ({"EDITOR": "vim"}, "your editor (vim) stays; Nano is not forced.", " --no-force-nano"),
            ({"VISUAL": "/usr/bin/nano -w"}, "Nano is your default terminal editor.", " --force-nano"),
        )
        for extra, said, option in cases:
            with self.subTest(extra=extra):
                (self.root / "python-calls").unlink(missing_ok=True)
                result = self.run_get("", env=dict(base, **extra))
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn("Recommended setup: " + said, result.stdout)
                self.assertNotIn("[Y/n]", result.stdout)
                self.assertEqual(self.calls(), [f"install --yes{option} --fonts --iterm2-profile"])
        # Git's own editor setting counts too.
        (self.home / ".gitconfig").write_text("[core]\n\teditor = code --wait\n")
        (self.root / "python-calls").unlink()
        result = self.run_get("", env=base)
        self.assertIn("your editor (code --wait) stays", result.stdout)
        (self.home / ".gitconfig").unlink()
        # An earlier installation's answer stays: install.py reads it.
        data = self.home / ".local/share/ssc"
        data.mkdir(parents=True, exist_ok=True)
        (data / "state.json").write_text("{}")
        (self.root / "python-calls").unlink()
        result = self.run_get("", env=dict(base, EDITOR="vim"))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Recommended setup: your earlier editor choice stays.", result.stdout)
        self.assertEqual(self.calls(), ["install --yes --fonts --iterm2-profile"], result.stdout + result.stderr)

    def test_powershell_7_is_offered_once_where_pwsh_is_installed(self):
        self.fake_mac()
        env = {"TERM_PROGRAM": "iTerm.app"}
        base = "install --yes --force-nano --fonts --iterm2-profile"
        result = self.run_get("1\n\n", env=env)
        self.assertNotIn("Set up PowerShell 7", result.stdout)
        self.assertEqual(self.calls(), [base])
        self.tool("pwsh", "exit 0\n")
        for answers, option in (("1\n\ny\n", "--powershell"), ("1\n\n\n", "--no-powershell")):
            with self.subTest(option):
                (self.root / "python-calls").unlink()
                result = self.run_get(answers, env=env)
                self.assertIn("PowerShell 7 is installed. SSC can set it up too", result.stdout)
                self.assertEqual(self.calls(), [f"{base} {option}"])
        # Given on the command line, or answered before (install.py's record): not asked again.
        (self.root / "python-calls").unlink()
        result = self.run_get("1\n\n", "--no-powershell", env=env)
        self.assertNotIn("Set up PowerShell 7", result.stdout)
        self.assertEqual(self.calls(), [f"{base} --no-powershell"])
        (self.home / ".local/share/ssc/powershell.json").write_text('{"enabled": false}')
        (self.root / "python-calls").unlink()
        result = self.run_get("1\n\n", env=env)
        self.assertNotIn("Set up PowerShell 7", result.stdout)
        self.assertEqual(self.calls(), [base])

    def test_macos_offers_iterm2_only_when_it_is_missing(self):
        self.fake_mac()
        base = "install --yes {} {}"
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

    def test_mac_reminders_follow_the_end_of_the_installation(self):
        # The shorter final screen keeps what only get.sh knows: the font and the missing tools.
        self.fake_mac()
        result = self.run_get("1\n\n\n", env={"TERM_PROGRAM": "vscode"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Select MesloLGS NF in your terminal profile to see the icons.", result.stdout)
        self.assertIn("Apple Command Line Tools are not installed.\nThey are recommended for development.\n"
                      "To install them later, run xcode-select --install", result.stdout)
        result = self.run_get("1\n\n\n", env={"TERM_PROGRAM": "Apple_Terminal"})
        self.assertNotIn("Select MesloLGS NF", result.stdout)  # SSC sets the font in Apple Terminal.
        self.assertIn("Apple Command Line Tools are not installed.", result.stdout)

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

    def converse(self, body, steps=()):
        """Like source, but write each answer only once its question is shown.

        progress reads S from the same input as the questions, so an answer
        written in advance can be taken by a progress bar that happens to run
        a moment longer on a slower computer."""
        script = self.root / "functions.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), VERSION, self.checksum, self.brew))
        process = subprocess.Popen(["/bin/bash", "-c", f'source "{script}"; {body}'], stdin=subprocess.PIPE,
                                   stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=self.env,
                                   start_new_session=True)
        output, errors = bytearray(), bytearray()

        def drain(stream, buffer):
            while True:
                chunk = os.read(stream.fileno(), 65536)
                if not chunk:
                    return
                buffer.extend(chunk)

        readers = [threading.Thread(target=drain, args=(process.stdout, output), daemon=True),
                   threading.Thread(target=drain, args=(process.stderr, errors), daemon=True)]
        for reader in readers:
            reader.start()
        try:
            for question, text in steps:
                deadline = time.monotonic() + 30
                while question.encode() not in output:
                    if process.poll() is not None or time.monotonic() > deadline:
                        self.fail(f"get.sh did not ask {question!r}:\n{output.decode(errors='replace')}")
                    time.sleep(0.05)
                process.stdin.write(text.encode())
                process.stdin.flush()
            process.stdin.close()
            process.wait(timeout=60)
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.wait()
        for reader in readers:
            reader.join()
        return subprocess.CompletedProcess(process.args, process.returncode,
                                           output.decode(errors="replace"), errors.decode(errors="replace"))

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
        for machine in ("armv7l", "i686", "riscv64"):
            with self.subTest(machine):
                self.tool("uname", f'case "$1" in -s) echo Linux ;; -m) echo {machine} ;; '
                                   '*) /usr/bin/uname "$@" ;; esac\n')
                result = self.run_get("1\n\n")
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("64-bit Ubuntu or Debian (x86-64 or ARM64)", result.stderr)
                self.assertFalse((self.root / "urls").exists())

    def test_arm64_linux_installs_like_x86_64(self):
        self.tool("uname", 'case "$1" in -s) echo Linux ;; -m) echo aarch64 ;; *) /usr/bin/uname "$@" ;; esac\n')
        result = self.run_get("1\n\n", "--skip-deps")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue((self.home / ".local/share/ssc/installer/install.py").is_file())
        self.assertIn(f"/ssc-{VERSION}.tar.gz", (self.root / "urls").read_text())

    # Homebrew

    SIGNATURE = (
        'Package "Homebrew.pkg":\n'
        "   Status: signed by a developer certificate issued by Apple for distribution\n"
        "   Notarization: trusted by the Apple notary service\n"
        "   Certificate Chain:\n"
        "    1. Developer ID Installer: Homebrew Maintainer ({team})\n"
        "    2. Developer ID Certification Authority\n"
        "    3. Apple Root CA\n"
    )

    def stateful_sudo(self, works=True):
        """sudo that remembers a password like the real one: -v stores it, -k forgets it.

        works=False: a wrong password or an account that is not an administrator.
        """
        ticket = self.root / "sudo-ticket"
        self.tool("sudo", f'''echo "sudo $*" >> "{self.root}/log"
            case "$1" in
              -v) {f'touch "{ticket}"; exit 0' if works else "exit 1"} ;;
              -k) rm -f "{ticket}"; exit 0 ;;
              -n) shift; if [ "$1" = -v ]; then [ -e "{ticket}" ]; exit $?; fi; exec "$@" ;;
            esac\n''')

    def fake_homebrew_package(self, team="927JGANW46", notarized=True, accepted=True, console=None,
                              installs=True):
        """Homebrew.pkg, the macOS tools that check it, and its installer."""
        (self.release / "Homebrew.pkg").write_text("package")
        signature = self.SIGNATURE.format(team=team)
        if not notarized:
            signature = signature.replace("   Notarization: trusted by the Apple notary service\n", "")
        self.tool("pkgutil", f'[ "$1" = --check-signature ] && printf "%s" \'{signature}\'\n')
        self.tool("spctl", f'echo "spctl $*" >> "{self.root}/log"; exit {0 if accepted else 3}\n')
        self.tool("stat", f'echo "{console or os.environ.get("USER") or "tester"}"\n')
        self.tool("id", f'[ "$1" = -un ] && echo "{os.environ.get("USER") or "tester"}" || /usr/bin/id "$@"\n')
        brew = (f'mkdir -p "{self.brew.parent}"; printf "#!/bin/sh\\necho \\"brew \\$*\\" >> {self.root}/log\\n" '
                f'> "{self.brew}"; chmod +x "{self.brew}"') if installs else ":"
        self.tool("installer", f'echo "installer $*" >> "{self.root}/log"; {brew}\n')
        self.stateful_sudo()
        if self.brew.exists():
            self.brew.unlink()

    def test_missing_homebrew_installs_the_verified_package_with_one_password(self):
        self.fake_homebrew_package()
        result = self.source("ensure_homebrew", "\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("SSC needs administrator permission to install Homebrew. This is a one-time\n"
                      "setup. macOS may ask for your administrator password.\n"
                      "Nothing appears while you type it. SSC does not store your password.", result.stdout)
        self.assertIn("signed by Homebrew and notarized by Apple", result.stdout)
        self.assertIn("nothing else to set up", result.stdout)
        self.assertEqual((self.root / "urls").read_text().strip(),
                         "https://github.com/Homebrew/brew/releases/latest/download/Homebrew.pkg")
        log = self.log()
        self.assertTrue(log[0].startswith("spctl --assess --type install "), log)  # Checked before any sudo.
        self.assertTrue(log[1].startswith("sudo -v -p "), log)  # The password, asked the standard way, once.
        self.assertTrue(log[2].startswith("sudo -n installer -pkg ") and log[2].endswith(" -target /"), log)
        self.assertEqual(log[4], "sudo -k")  # Forgotten afterwards.
        self.assertEqual(log[5], "brew update --quiet")  # Update history set up during the install.
        # The downloaded package is removed.
        self.assertFalse(Path(log[2].split()[4]).exists())
        # Homebrew present: no question, no sudo, no download.
        (self.root / "urls").unlink()
        (self.root / "log").unlink()
        result = self.source("ensure_homebrew")
        self.assertEqual((result.returncode, result.stdout), (0, ""))
        self.assertFalse((self.root / "urls").exists())
        self.assertEqual(self.log(), [])

    def test_a_package_not_signed_by_homebrew_or_not_notarized_is_not_installed(self):
        for options in ({"team": "ABCDE12345"}, {"notarized": False}, {"accepted": False}):
            with self.subTest(options=options):
                self.fake_homebrew_package(**options)
                result = self.source("ensure_homebrew", "\n")
                self.assertEqual(result.returncode, 1)
                self.assertIn("not signed by Homebrew and notarized by Apple", result.stderr)
                self.assertFalse(any(line.startswith(("sudo", "installer")) for line in self.log()))
                (self.root / "log").unlink(missing_ok=True)

    def test_declining_homebrew_or_lacking_admin_rights_changes_nothing(self):
        self.fake_homebrew_package()
        result = self.source("ensure_homebrew", "n\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("SSC needs Homebrew on a Mac", result.stderr)
        self.assertFalse((self.root / "urls").exists())
        self.assertEqual(self.log(), [])
        self.stateful_sudo(works=False)  # Wrong password or not an administrator.
        result = self.source("ensure_homebrew", "y\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("needs an administrator account", result.stderr)
        self.assertFalse(any(line.startswith("installer") for line in self.log()))

    def test_another_account_at_the_screen_is_refused_before_downloading(self):
        self.fake_homebrew_package(console="someone-else")
        result = self.source("ensure_homebrew", "\n")
        self.assertEqual(result.returncode, 1)
        self.assertIn("logged in at this Mac", result.stderr)
        self.assertFalse((self.root / "urls").exists())

    def test_homebrew_package_failures_are_explained(self):
        self.fake_homebrew_package()
        self.tool("installer", "exit 1\n")
        result = self.source("ensure_homebrew", "\n")
        self.assertIn("Homebrew could not be installed", result.stderr)
        self.assertIn("sudo -k", self.log())  # Forgotten also after a failure.
        # A package that ends without the native Homebrew is not accepted.
        self.fake_homebrew_package(installs=False)
        result = self.source("ensure_homebrew", "\n")
        self.assertIn("SSC needs the native Apple silicon Homebrew", result.stderr)

    def test_a_failed_first_update_does_not_stop_the_installation(self):
        self.fake_homebrew_package()
        self.tool("installer", f'mkdir -p "{self.brew.parent}"; printf "#!/bin/sh\\nexit 1\\n" > "{self.brew}"; '
                               f'chmod +x "{self.brew}"\n')
        result = self.source("ensure_homebrew", "\n")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("Homebrew works. Setting up its updates did not finish", result.stdout)

    # Optional Command Line Tools after the installation

    def fake_clt(self, offered=True, search="answers", install="works"):
        """Apple's tools around the Command Line Tools, with sudo -n running commands."""
        clt = self.root / "clt"
        request = self.root / ".com.apple.dt.CommandLineTools.installondemand.in-progress"
        self.tool("xcode-select", f"""echo "xcode-select $*" >> "{self.root}/log"
            case "$1" in
              -p) [ -x "{clt}/usr/bin/git" ] && echo "{clt}" && exit 0; exit 2 ;;
            esac\n""")
        listing = ("* Label: Command Line Tools for Xcode-26.1\\n"
                   "\\tTitle: Command Line Tools for Xcode, Version: 26.1\\n") if offered else ""
        installs = {
            "works": f'printf "Downloading: 50.00%%\\\\r"; mkdir -p "{clt}/usr/bin"; '
                     f'printf "#!/bin/sh\\\\n" > "{clt}/usr/bin/git"; chmod +x "{clt}/usr/bin/git"',
            "fails": 'echo "Error installing updates." >&2; exit 1',
            "stalls": 'printf "Downloading: 10.00%%\\\\r"; exec sleep 30',
            "slow": 'i=0; while [ $i -lt 30 ]; do printf "Downloading: $i%%\\\\r"; i=$((i+1)); sleep 1; done',
        }[install]
        self.tool("softwareupdate", f"""echo "softwareupdate $* request=$(test -e "{request}" && echo yes)" >> "{self.root}/log"
            case "$1" in
              -l) {"exec sleep 30" if search == "hangs" else f"printf '{listing}'"} ;;
              -i) {installs} ;;
            esac\n""")
        self.stateful_sudo()
        self.tool("open", f'echo "open $*" >> "{self.root}/log"\n')
        (self.root / "data").mkdir(exist_ok=True)
        return clt, request

    WINDOW = "Open Apple's installation window instead?"

    def offer(self, *steps):
        """The optional step after a yes, with Homebrew already installed, at a terminal.
        Each step is (question, answer); an answer is written only once its question shows."""
        return self.converse(f'interactive() {{ return 0; }}; data="{self.root}/data"; '
                             'install_command_line_tools; echo "rc=$?"', steps)

    def ask_clt(self, answers, interactive=True):
        override = "interactive() { return 0; }; " if interactive else ""
        return self.source(f'{override}ask_command_line_tools; echo "wanted=$clt_wanted"', answers)

    def test_the_question_comes_only_at_a_terminal_without_developer_tools(self):
        clt, _ = self.fake_clt()
        result = self.ask_clt("\n")
        self.assertIn("Install Apple Command Line Tools (recommended for development)? [Y/n]", result.stdout)
        self.assertIn("wanted=yes", result.stdout)
        self.assertIn("wanted=\n", self.ask_clt("n\n").stdout + "\n")
        result = self.ask_clt("\n", interactive=False)
        self.assertNotIn("Install Apple Command Line Tools", result.stdout)
        self.assertIn("wanted=\n", result.stdout + "\n")
        (clt / "usr/bin").mkdir(parents=True)
        (clt / "usr/bin/git").write_text("#!/bin/sh\n")
        (clt / "usr/bin/git").chmod(0o755)
        result = self.ask_clt("\n")
        self.assertNotIn("Install Apple Command Line Tools", result.stdout)
        # Nothing was searched, installed or asked with sudo while asking.
        self.assertFalse(any(line.startswith(("sudo", "softwareupdate")) for line in self.log()))

    def test_with_homebrew_installed_the_password_is_asked_only_for_a_package(self):
        clt, request = self.fake_clt()
        result = self.offer()
        self.assertIn("rc=0", result.stdout)
        self.assertIn("Apple Command Line Tools are installed.", result.stdout)
        log = self.log()
        search = log.index("softwareupdate -l request=yes")
        password = next(i for i, line in enumerate(log) if line.startswith("sudo -v"))
        self.assertLess(search, password)  # Searched without sudo; the password only for installing.
        self.assertIn("sudo -n softwareupdate -i Command Line Tools for Xcode-26.1", log)
        self.assertIn(f"sudo -n xcode-select --switch {clt}", log)
        self.assertEqual(log[-1], "sudo -k")  # Forgotten afterwards.
        self.assertFalse(request.exists())
        self.assertFalse((self.root / "data/command-line-tools.log").exists())

    def test_one_password_covers_homebrew_and_the_tools_then_is_forgotten(self):
        self.fake_homebrew_package()
        clt, _ = self.fake_clt()
        result = self.source(f'interactive() {{ return 0; }}; data="{self.root}/data"; clt_wanted=yes; '
                             'ensure_homebrew; echo "rc=$? wanted=$clt_wanted"', "\n")
        self.assertIn("rc=0 wanted=tried", result.stdout)  # Not offered a second time in this run.
        self.assertIn("Apple Command Line Tools are installed.", result.stdout)
        self.assertNotIn("needs your Mac password", result.stdout)
        log = self.log()
        self.assertEqual(sum(line.startswith("sudo -v") for line in log), 1, log)  # One password.
        order = [next(i for i, line in enumerate(log) if line.startswith(prefix))
                 for prefix in ("sudo -v", "installer -pkg", "softwareupdate -l", "sudo -n softwareupdate -i")]
        self.assertEqual(order, sorted(order), log)
        # Forgotten before Homebrew or anything else from the internet runs.
        self.assertLess(len(log) - 1 - log[::-1].index("sudo -k"), log.index("brew update --quiet"))
        self.assertFalse((self.root / "sudo-ticket").exists())

    def test_the_end_reminds_of_xcode_select_install_without_the_tools(self):
        self.fake_clt()
        result = self.source('system=Darwin; clt_background=; '
                             'if [[ $system == Darwin && -z $clt_background ]] && ! developer_tools_ready; then clt_later; fi')
        self.assertIn("xcode-select --install", result.stdout)

    def test_nothing_offered_needs_no_password(self):
        self.fake_clt(offered=False)
        result = self.offer((self.WINDOW, "n\n"))
        self.assertIn("does not offer the Command Line Tools", result.stdout)
        self.assertFalse(any(line.startswith("sudo -v") for line in self.log()))

    def test_failed_update_offers_apples_window_without_waiting_for_it(self):
        _, request = self.fake_clt(install="fails")
        result = self.offer((self.WINDOW, "\n"))
        self.assertIn("rc=0", result.stdout)
        self.assertIn("The automatic installation did not finish.", result.stdout)
        self.assertIn("It may appear behind your terminal.", result.stdout)
        self.assertIn("macOS will open a separate installation window.\nIt may appear behind your terminal.\n"
                      "If you don't see it, minimize this window or check your other windows.", result.stdout)
        self.assertIn("xcode-select --install", self.log())
        self.assertIn("open -b com.apple.dt.CommandLineTools.installondemand", self.log())
        details = self.root / "data/command-line-tools.log"
        self.assertIn("Error installing updates.", details.read_text())  # Kept for diagnosis.
        self.assertIn(f"Details: {details}", result.stdout)
        self.assertIn("SSC continues.", result.stdout)
        self.assertFalse(request.exists())
        self.assertIn("sudo -k", self.log())

    def test_nothing_offered_or_a_search_without_answer_falls_back(self):
        for options, message in (({"offered": False}, "does not offer the Command Line Tools"),
                                 ({"search": "hangs"}, "did not respond within 2 seconds.\nSSC can continue without the developer tools.")):
            with self.subTest(options=options):
                self.fake_clt(**options)
                started = time.monotonic()
                result = self.offer((self.WINDOW, "n\n"))  # No to Apple's window.
                self.assertLess(time.monotonic() - started, 15)
                self.assertIn("rc=0", result.stdout)
                self.assertIn(message, result.stdout)
                self.assertIn("Open Apple's installation window instead? [Y/n]", result.stdout)
                self.assertNotIn("xcode-select --install", self.log())
                (self.root / "log").unlink()

    def test_s_skips_without_further_offers_and_leaves_an_installation_alone(self):
        self.fake_clt(search="hangs")
        result = self.offer(("continues either way.", "s"))  # While searching.
        self.assertIn("Skipped the Command Line Tools.", result.stdout)
        self.assertNotIn("installation window", result.stdout)
        self.assertIn("rc=0", result.stdout)
        # During the installation, S only ends SSC's waiting.
        (self.root / "log").unlink()
        self.fake_clt(install="slow")
        result = self.offer(("This usually takes", "s"))  # Once Apple's installation runs.
        self.assertIn("rc=0", result.stdout)
        self.assertIn("The installation can continue in the background", result.stdout)
        installer = f"{self.bin}/softwareupdate -i"
        running = subprocess.run(["pgrep", "-f", installer], capture_output=True)
        self.assertEqual(running.returncode, 0)  # Still installing.
        subprocess.run(["pkill", "-f", installer])

    def test_an_installation_without_progress_stops_the_waiting_only(self):
        self.fake_clt(install="stalls")
        result = self.offer()
        self.assertIn("rc=0", result.stdout)
        self.assertIn("SSC stopped waiting. The installation can continue in the background", result.stdout)
        self.assertNotIn("Open Apple's installation window", result.stdout)
        subprocess.run(["pkill", "-f", f"{self.bin}/softwareupdate"])

    def test_ctrl_c_ends_the_optional_step_but_not_the_installer(self):
        self.fake_clt(search="hangs")
        script = self.root / "functions.sh"
        # Ctrl+C must arrive while the search still waits: the shared 2-second
        # limit can run out first on a busy machine, so this test waits longer.
        rendered = render((ROOT / "get.sh").read_text(), VERSION, self.checksum, self.brew)
        script.write_text(rendered.replace("SSC_CLT_SEARCH_LIMIT=2\n", "SSC_CLT_SEARCH_LIMIT=60\n"))
        process = subprocess.Popen(
            ["/bin/bash", "-c", f'source "{script}"; interactive() {{ return 0; }}; data="{self.root}/data"; '
                                'install_command_line_tools; echo "rc=$?"'],
            stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, env=self.env)
        deadline = time.monotonic() + 10
        while time.monotonic() < deadline and "softwareupdate -l request=yes" not in self.log():
            time.sleep(0.2)
        os.kill(process.pid, signal.SIGINT)
        stdout, _ = process.communicate(timeout=20)
        self.assertEqual(process.returncode, 0)
        self.assertIn("Skipped the Command Line Tools.", stdout)
        self.assertNotIn("installation window", stdout)
        self.assertIn("rc=0", stdout)
        self.assertIn("sudo -k", self.log())
        subprocess.run(["pkill", "-f", f"{self.bin}/softwareupdate"])

    def test_progress_shows_a_bar_and_the_exit_status_in_a_terminal(self):
        script = self.root / "progress.sh"
        script.write_text(render((ROOT / "get.sh").read_text(), VERSION, self.checksum, self.brew))
        body = (f'source "{script}"; log=$(mktemp); '
                '( printf "Downloading: 45.50%%\\r" >"$log"; sleep 2; exit 3 ) & '
                'progress Working $! "$log" || echo "status=$?"; '
                '( sleep 2 ) & progress Searching $! && echo "status=0"; '
                # S skips a step that has not started, but only stops waiting for one that runs on.
                '( sleep 1 ) & progress Find $! "" 0 stop 3</dev/null; '
                '( sleep 1 ) & progress Run $! "" 0 leave 3</dev/null; '
                # In a narrow window the message gets shorter, never the way out.
                '( sleep 1 ) & progress "Downloading and installing a very long step name" $! "" 0 leave 3</dev/null')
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
        raw = output.decode()
        self.assertIn("\x1b[1;38;5;163m[", raw)  # The bar has the SSC heading color.
        text = re.sub(r"\x1b\[[0-9;]*m", "", raw)
        self.assertIn("[#########...........] 45% 0:0", text)
        self.assertIn("Working", text)
        self.assertIn("status=3", text)
        self.assertRegex(text, r"\[\.*####\.*\] 0:0\d Searching")
        self.assertIn("status=0", text)
        self.assertRegex(text, r"Find  Press S to skip")
        self.assertRegex(text, r"Run  Press S to stop waiting")
        self.assertRegex(text, r"\] 0:0\d  Press S to stop waiting")
        for frame in text.split("\r"):
            self.assertLessEqual(len(frame.replace("\x1b[K", "").rstrip("\n")), 80)

    def test_clean_mac_installs_homebrew_before_it_needs_python(self):
        self.fake_mac()
        self.fake_homebrew_package()
        self.tool("python3", f'[ "$1" = -c ] && {{ echo "python-check" >> "{self.root}/log"; exit 0; }}\n'
                             f'echo "python-run $*" >> "{self.root}/log"\n')
        result = self.run_get("1\n\n\n\n")  # Install, Force Nano, no iTerm2, yes to Homebrew.
        self.assertEqual(result.returncode, 0, result.stderr)
        log = [line for line in self.log() if not line.startswith(("sudo", "spctl", "brew"))]
        self.assertTrue(log[0].startswith("installer -pkg "), log)
        self.assertEqual(log[1], "python-check")
        self.assertTrue(log[-1].startswith("python-run "), log)

    # Touch ID for sudo (issue #34)

    def fake_touch_id(self, available=True, state=None):
        """A fake pam.d for touch_id.sh, LocalAuthentication's answer, and an install that needs no root."""
        pam = self.root / "pam.d"
        pam.mkdir(exist_ok=True)
        (pam / "sudo").write_text("auth       include        sudo_local\n")
        if state == "on":
            (pam / "sudo_local").write_text("auth       sufficient     pam_tid.so\n")
        self.tool("osascript", f"echo {'yes' if available else 'no'}\n")
        self.tool("install", f'''echo "install $*" >> "{self.root}/log"
            while [ $# -gt 2 ]; do shift; done; cat "$1" > "$2"\n''')
        self.tool("uname", 'case "$1" in -s) echo Darwin ;; -m) echo arm64 ;; *) /usr/bin/uname "$@" ;; esac\n')
        # The sudo of these tests runs -p commands only with a valid authorization.
        ticket = self.root / "sudo-ticket"
        if (self.bin / "sudo").exists():
            body = (self.bin / "sudo").read_text().replace(
                'case "$1" in', f'case "$1" in\n  -p) shift 2; [ -e "{ticket}" ] || exit 1; exec "$@" ;;', 1)
            (self.bin / "sudo").write_text(body)
        release = self.root / f"release-tree/ssc-{VERSION}"
        release.mkdir(parents=True, exist_ok=True)
        shutil.copy(ROOT / "touch_id.sh", release)
        return {"SSC_PAM_DIR": str(pam)}, f'export SSC_PAM_DIR="{pam}"; ssc_temp="{release.parent}"; '

    def decide(self, answers="", choice="", installed="", interactive=True, **fake):
        env, setup = self.fake_touch_id(**fake)
        override = "interactive() { return 0; }; " if interactive else "interactive() { return 1; }; "
        return self.source(f'{override}{setup}installed="{installed}"; touch_id=; '
                           f'decide_touch_id "{choice}"; echo "touch_id=$touch_id"', answers, env=env)

    def test_an_update_offers_powershell_7_once_and_sets_it_up_in_a_run_of_its_own(self):
        data = self.root / "data"
        (data / "installer").mkdir(parents=True)
        (data / "installer/install.py").write_text("")
        python = self.root / "python"
        python.write_text(f'#!/bin/sh\necho "$*" >> "{self.root}/python-calls"\nexit ${{FAKE_EXIT:-0}}\n')
        python.chmod(0o755)
        question = "Set up PowerShell 7 as well? [y/N]"

        def offer(answers, interactive=True, passed=""):
            override = "interactive() { return 0; }; " if interactive else "interactive() { return 1; }; "
            result = self.source(f'{override}data="{data}"; passed=({passed}); options=(update --yes); '
                                 'powershell_next=; offer_powershell; echo "options=${options[*]} next=$powershell_next"',
                                 answers)
            return result.stdout

        output = offer("y\n")
        self.assertNotIn(question, output)  # No pwsh on PATH.
        self.assertIn("options=update --yes next=\n", output)
        self.tool("pwsh", "exit 0\n")
        output = offer("y\n")
        self.assertIn(question, output)
        self.assertIn("options=update --yes --powershell-next next=yes\n", output)
        output = offer("\n")  # No is the default, and the update records it.
        self.assertIn(question, output)
        self.assertIn("options=update --yes --no-powershell next=\n", output)
        for name, arguments in (("no terminal", {"interactive": False}),
                                ("--powershell given", {"passed": "--powershell"}),
                                ("--no-powershell given", {"passed": "--no-powershell"})):
            with self.subTest(name):
                output = offer("y\n", **arguments)
                self.assertNotIn(question, output)
                self.assertIn("next=\n", output)
        (data / "powershell.json").write_text('{"enabled": false}')  # Answered before.
        output = offer("y\n")
        self.assertNotIn(question, output)
        (data / "powershell.json").unlink()

        expand = f'python="{python}"; data="{data}"; passed=(); powershell_next=%s; expand_powershell; echo "rc=$?"'
        calls = self.root / "python-calls"
        result = self.source(expand % "")
        self.assertFalse(calls.exists())  # Not wanted: nothing runs.
        result = self.source(expand % "yes")
        self.assertIn("rc=0", result.stdout)
        self.assertEqual(calls.read_text().splitlines(),
                         [f"-B -E -s {data}/installer/install.py update --yes --powershell"])
        # --skip-deps holds for this run too: it installs no packages either.
        calls.unlink()
        self.source(expand.replace("passed=()", "passed=(--skip-deps --with-tools)") % "yes")
        self.assertEqual(calls.read_text().splitlines(),
                         [f"-B -E -s {data}/installer/install.py update --yes --powershell --skip-deps"])
        calls.unlink()
        self.assertNotIn("was not set up", result.stdout)
        result = self.source(expand % "yes", env={"FAKE_EXIT": "1"})
        self.assertIn("rc=0", result.stdout)  # The update stays done.
        self.assertIn("PowerShell 7 was not set up. Your SSC update is complete and stays as it is.", result.stdout)
        self.assertIn("To try again: ssc update --powershell", result.stdout)

    def test_touch_id_is_offered_only_on_a_first_interactive_install_where_it_can_be_used(self):
        question = "Enable Touch ID for sudo? [y/N]"
        result = self.decide("y\n")
        self.assertIn(question, result.stdout)
        self.assertIn("your password keeps working", result.stdout)
        self.assertIn("touch_id=yes", result.stdout)
        result = self.decide("\n")  # The default is no.
        self.assertIn(question, result.stdout)
        self.assertIn("touch_id=\n", result.stdout + "\n")
        for name, options in (("an update", {"installed": "v1.1.0"}),
                              ("no terminal", {"interactive": False}),
                              ("no Touch ID here", {"available": False}),
                              ("already on", {"state": "on"}),
                              ("--no-touch-id", {"choice": "no"})):
            with self.subTest(name):
                result = self.decide("y\n", **options)
                self.assertNotIn("Touch ID", result.stdout.replace("touch_id=", ""))
                self.assertIn("touch_id=\n", result.stdout + "\n")
        result = self.decide("", choice="yes", interactive=False)  # --touch-id: wanted, never asked.
        self.assertNotIn(question, result.stdout)
        self.assertIn("touch_id=yes", result.stdout)

    def test_one_password_covers_homebrew_and_touch_id_before_anything_from_the_internet_runs(self):
        self.fake_homebrew_package()
        env, setup = self.fake_touch_id()
        result = self.source(f'{setup}touch_id=yes; ensure_homebrew; echo "rc=$? touch_id=$touch_id"', "\n", env=env)
        self.assertIn("rc=0 touch_id=tried", result.stdout)
        self.assertIn("Touch ID for sudo is on.", result.stdout)
        log = self.log()
        self.assertEqual(sum(line.startswith("sudo -v") for line in log), 1, log)  # One password.
        order = [next(i for i, line in enumerate(log) if line.startswith(prefix))
                 for prefix in ("sudo -v", "installer -pkg", "install -S", "sudo -k", "brew update")]
        self.assertEqual(order, sorted(order), log)
        self.assertIn("auth       sufficient     pam_tid.so", (self.root / "pam.d/sudo_local").read_text())

    def test_the_command_line_tools_password_also_covers_touch_id(self):
        clt, _ = self.fake_clt()
        env, setup = self.fake_touch_id()
        result = self.converse(f'interactive() {{ return 0; }}; data="{self.root}/data"; {setup}touch_id=yes; '
                               'install_command_line_tools; echo "touch_id=$touch_id"')
        self.assertIn("touch_id=tried", result.stdout)
        log = self.log()
        self.assertEqual(sum(line.startswith("sudo -v") for line in log), 1, log)
        self.assertLess(next(i for i, line in enumerate(log) if line.startswith("install -S")),
                        log.index("sudo -k"))

    def test_without_a_sudo_step_install_py_turns_it_on_and_otherwise_nothing_does(self):
        self.fake_mac()
        env, _ = self.fake_touch_id()
        for args, expected in ((("--touch-id",), True), (("--no-touch-id",), False), ((), False)):
            with self.subTest(args=args):
                (self.root / "python-calls").unlink(missing_ok=True)
                result = self.run_get("1\n\n\n", *args, env=env)  # Not a terminal: never asked.
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertNotIn("Enable Touch ID", result.stdout)
                call = self.calls()[0].split()
                self.assertEqual("--touch-id" in call, expected, call)
                self.assertNotIn("--no-touch-id", call)
        self.assertFalse((self.root / "pam.d/sudo_local").exists())  # get.sh itself changed nothing.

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
        # The first command only checks whether Python was there before (issue #16).
        self.assertEqual(self.log(), ["brew list --formula python3 no_ask=1", "brew install python3 no_ask=1"])
        self.assertIn(f"python={self.brew.parent / 'python3'}", result.stdout)

    def test_python_is_reported_as_installed_by_ssc_only_when_it_was_missing(self):
        # For the list after a restore (issue #16): install.py gets --installed-by-get.
        self.log_tool("sudo", 'exec "$@"\n')
        self.log_tool("id", 'echo 1000\n')
        state = self.root / "python-installed"
        self.tool("dpkg-query", f'[ -e "{state}" ] && printf "install ok installed"; exit 0\n')
        self.log_tool("apt-get", f'[ "$1" = install ] && : > "{state}" && printf "#!/bin/sh\\nexit 0\\n" > "{self.bin}/python3" '
                                 f'&& /bin/chmod +x "{self.bin}/python3"; exit 0\n')
        result = self.source("system=Linux; got_by_get=(); ensure_python; echo \"got=${got_by_get[@]+${got_by_get[*]}}\"", "y\n",
                             path=str(self.bin))
        self.assertIn("got=python-apt", result.stdout, result.stderr)
        # Already installed (but not found as a working Python): not SSC's.
        (self.bin / "python3").unlink()
        result = self.source("system=Linux; got_by_get=(); ensure_python; echo \"got=${got_by_get[@]+${got_by_get[*]}}\"", "y\n",
                             path=str(self.bin))
        self.assertIn("got=\n", result.stdout + "\n")
        # Homebrew's Python on a Mac, the same way.
        self.tool("xcode-select", "exit 2\n")
        self.brew.parent.mkdir(parents=True)
        for listed, expected in ((1, "got=python-brew"), (0, "got=")):
            with self.subTest(listed=listed):
                (self.brew.parent / "python3").unlink(missing_ok=True)
                (self.bin / "python3").unlink(missing_ok=True)
                self.brew.write_text(f'#!/bin/sh\n[ "$1" = list ] && exit {listed}\n'
                                     f'printf "#!/bin/sh\\nexit 0\\n" > "{self.brew.parent}/python3"\n'
                                     f'/bin/chmod +x "{self.brew.parent}/python3"\n')
                self.brew.chmod(0o755)
                result = self.source("system=Darwin; got_by_get=(); ensure_python; echo \"got=${got_by_get[@]+${got_by_get[*]}}\"", "",
                                     path=str(self.bin))
                self.assertEqual(result.stdout.strip().splitlines()[-1], expected, result.stderr)

    def test_a_homebrew_python_that_does_not_run_on_this_macos_asks_for_the_update(self):
        self.tool("xcode-select", "exit 2\n")
        self.tool("sw_vers", "echo 26.1\n")
        self.brew.parent.mkdir(parents=True)
        # Python starts, but its XML module needs a newer macOS (as on 26.1).
        self.brew.write_text(f'#!/bin/sh\nprintf "#!/bin/sh\\nexit 1\\n" > "{self.brew.parent}/python3"; '
                             f'/bin/chmod +x "{self.brew.parent}/python3"\n')
        self.brew.chmod(0o755)
        result = self.source("system=Darwin; ensure_python", "", path=str(self.bin))
        self.assertEqual(result.returncode, 1)
        self.assertIn("does not run on macOS 26.1", result.stderr)
        self.assertIn("Software Update", result.stderr)

    def test_recommended_setup_installs_python_with_apt_without_asking(self):
        self.log_tool("sudo", 'exec "$@"\n')
        self.log_tool("id", 'echo 1000\n')
        self.log_tool("apt-get", f'[ "$1" = install ] && printf "#!/bin/sh\\nexit 0\\n" > "{self.bin}/python3" '
                                 f'&& /bin/chmod +x "{self.bin}/python3"; exit 0\n')
        result = self.source("SSC_SETUP_MODE=recommended; system=Linux; ensure_python; echo \"python=$python\"", "",
                             path=str(self.bin))
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertNotIn("[Y/n]", result.stdout)
        self.assertIn("Recommended setup: installing Python 3 with APT", result.stdout)
        self.assertIn(f"python={self.bin / 'python3'}", result.stdout)

    def test_missing_python_on_ubuntu_is_installed_with_apt_after_consent(self):
        self.log_tool("sudo", 'exec "$@"\n')
        self.log_tool("id", 'echo 1000\n')
        self.log_tool("apt-get", f'echo "apt frontend=${{DEBIAN_FRONTEND:-unset}}" >> "{self.root}/log"; '
                                 f'[ "$1" = install ] && printf "#!/bin/sh\\nexit 0\\n" > "{self.bin}/python3" '
                                 f'&& /bin/chmod +x "{self.bin}/python3"; exit 0\n')
        result = self.source("system=Linux; ensure_python", "no\n", path=str(self.bin))
        self.assertIn("sudo apt install python3", result.stderr)
        result = self.source("system=Linux; ensure_python; echo \"python=$python\"", "y\n", path=str(self.bin))
        self.assertEqual(result.returncode, 0, result.stderr)
        log = self.log()
        self.assertIn("sudo /usr/bin/env DEBIAN_FRONTEND=noninteractive apt-get install -y python3", log)
        # Only the install command is noninteractive; apt-get update and the shell keep their settings.
        self.assertEqual(log.count("apt frontend=noninteractive"), 1)
        self.assertEqual(log.count("apt frontend=unset"), 1)
        self.assertIn(f"python={self.bin / 'python3'}", result.stdout)


class PublishedCommandTests(unittest.TestCase):
    """The install command exactly as the README publishes it, with its
    download pointed at a local file (issue #58)."""

    URL = "https://github.com/Hype-Cloud/sexy-shell-config/releases/latest/download/get.sh"

    def setUp(self):
        readme = (ROOT / "README.md").read_text()
        self.command = next(line for line in readme.splitlines() if line.startswith("bash -c ") and self.URL in line)
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)

    def run_command(self, url, shell="bash", stdin=""):
        return subprocess.run([shell, "-c", self.command.replace(self.URL, url)], input=stdin,
                              capture_output=True, text=True, timeout=60)

    def test_get_sh_shows_the_same_command(self):
        self.assertIn(f"#   {self.command}\n", (ROOT / "get.sh").read_text())

    def test_a_failed_download_ends_with_an_error_and_runs_nothing(self):
        for shell in [name for name in ("bash", "zsh", "sh") if shutil.which(name)]:
            with self.subTest(shell):
                result = self.run_command((self.root / "missing" / "get.sh").as_uri(), shell)
                self.assertNotEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertEqual(result.stdout, "")

    def test_the_script_runs_with_the_terminal_input_and_its_own_exit_status(self):
        script = self.root / "get.sh"
        script.write_text('read -r answer\necho "ran with $answer"\nexit 3\n')
        result = self.run_command(script.as_uri(), stdin="yes\n")
        self.assertEqual((result.stdout, result.returncode), ("ran with yes\n", 3), result.stderr)


class StartupFolderTests(GetScriptBase):
    """Zsh that reads its startup files from another folder than HOME is
    refused before any question or download (issue #58); restore is not."""

    def test_zdotdir_from_zshenv_or_the_environment_is_refused_first(self):
        cases = (
            ("~/.zshenv", 'export ZDOTDIR="$HOME/.config/zsh"\n', {}),
            ("~/.zshenv", "[[ -d ~/.zsh ]] && typeset -gx ZDOTDIR=~/.zsh\n", {}),
            ("the environment", "", {"ZDOTDIR": str(self.root / "zsh")}),
        )
        for source, zshenv, env in cases:
            with self.subTest(source=source, zshenv=zshenv):
                (self.home / ".zshenv").write_text(zshenv)
                result = self.run_get("1\n", env=env)
                self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
                self.assertIn(f"(ZDOTDIR, set in {source}), not from your home folder", result.stderr)
                self.assertNotIn("Nano", result.stdout, "refused before the first question")
                self.assertFalse((self.root / "urls").exists(), "nothing was downloaded")

    def test_home_vscode_and_comments_are_not_another_folder(self):
        (self.home / ".zshenv").write_text('# export ZDOTDIR="$HOME/.config/zsh"\nexport ZDOTDIR="$HOME"\n')
        # VS Code's terminal exports a temporary ZDOTDIR of its own.
        env = {"ZDOTDIR": str(self.root / "vscode-zsh"), "VSCODE_INJECTION": "1"}
        result = self.run_get("1\nx\n", env=env)
        self.assertIn("Use Nano as your default terminal editor?", result.stdout, result.stderr)
        self.assertNotIn("ZDOTDIR", result.stderr)

    def test_restore_is_not_refused(self):
        (self.home / ".zshenv").write_text('export ZDOTDIR="$HOME/.config/zsh"\n')
        result = self.run_get("2\nn\n")
        self.assertNotIn("ZDOTDIR", result.stderr)
