"""Upgrades from the releases people have installed (#63): each release's own
installer, from its tag, sets up a scratch home; the current installer
updates it; the new shell starts; restore brings back the original files
without the network. Needs the release tags in the checkout (CI fetches
them); without them the test is skipped and says so."""
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
RELEASES = ("v1.0.0", "v1.1.0")
ORIGINAL = {".zshrc": b"# mine\nalias ll='ls -l'\n", ".zprofile": b"# my profile\n"}


class UpgradeTests(unittest.TestCase):
    def test_a_released_installation_updates_and_restores_offline(self):
        if not shutil.which("zsh"):
            self.skipTest("zsh is required")
        for tag in RELEASES:
            with self.subTest(tag):
                found = subprocess.run(["git", "-C", str(ROOT), "rev-parse", "-q", "--verify",
                                        f"refs/tags/{tag}^{{commit}}"], capture_output=True)
                if found.returncode:
                    self.skipTest(f"the tag {tag} is not in this checkout")
                self.upgrade(tag)

    def upgrade(self, tag):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        root = Path(temp.name).resolve()
        home, tools, old = root / "home", root / "bin", root / "old"
        for folder in (home, tools, old):
            folder.mkdir()
        for name, content in ORIGINAL.items():
            (home / name).write_bytes(content)
        env = {key: value for key, value in os.environ.items()
               if key not in ("ZDOTDIR", "WSL_DISTRO_NAME", "COLUMNS", "NO_COLOR")
               and not key.startswith(("HOMEBREW_", "SSH_", "XDG_"))}
        env.update(HOME=str(home), XDG_DATA_HOME=str(home / "data"), TERM="dumb",
                   PATH=f"{tools}:/usr/bin:/bin", HOMEBREW_PREFIX=str(root / "no-homebrew"))

        def run(*argv):
            return subprocess.run([str(part) for part in argv], env=env, stdin=subprocess.DEVNULL,
                                  capture_output=True, text=True, timeout=300)

        # The release exactly as tagged, as its get.sh would unpack and run it.
        archive = subprocess.run(["git", "-C", str(ROOT), "archive", tag], capture_output=True, check=True)
        subprocess.run(["tar", "-x", "-C", str(old)], input=archive.stdout, check=True)
        result = run(old / "install.sh", "install", "--skip-deps", "--yes")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        (home / "data/ssc/version").write_text(tag + "\n")  # get.sh records it.
        released = (home / ".zshrc").read_bytes()

        result = run(ROOT / "install.sh", "update", "--skip-deps", "--yes")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Backup of your current configuration", result.stdout)
        self.assertNotEqual((home / ".zshrc").read_bytes(), released)
        started = run("zsh", "--no-globalrcs", "-ic", "print -r -- started")
        self.assertEqual((started.stdout.strip(), started.stderr), ("started", ""))

        # Offline: every way to the network fails, and says so if it is tried.
        for name in ("curl", "git", "wget"):
            (tools / name).write_text(f'#!/bin/sh\necho "{name} was called" >> "{root}/network"\nexit 7\n')
            (tools / name).chmod(0o755)
        result = run(ROOT / "install.sh", "restore", "--yes")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse((root / "network").exists())
        self.assertEqual({name: (home / name).read_bytes() for name in ORIGINAL}, ORIGINAL)
        self.assertFalse((home / ".ssc-tips.zsh").exists())


if __name__ == "__main__":
    unittest.main()
