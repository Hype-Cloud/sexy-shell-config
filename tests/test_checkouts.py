"""Replacing one of SSC's own checkouts at a commit SSC shipped earlier with
the pinned one (issue #76), with real Git and a local upstream: the old copy
stays until the configuration transaction commits, comes back on failure or
on recover without the network, and anything SSC did not make or that was
changed is refused and left byte for byte."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import dependencies  # noqa: E402
import install as installer  # noqa: E402

NAME = "oh-my-zsh"


def git(*args, cwd=None):
    return subprocess.run(["git", "-c", "user.name=SSC test", "-c", "user.email=test@example.invalid",
                           "-c", "commit.gpgsign=false", "-c", "init.defaultBranch=main", *args],
                          cwd=cwd, check=True, capture_output=True, text=True).stdout.strip()


def tree(folder):
    """Every file under folder (Git's own files too) with its SHA-256."""
    return {str(path.relative_to(folder)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in sorted(folder.rglob("*")) if path.is_file() and not path.is_symlink()}


class CheckoutReplacementTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir()
        self.data = self.home / "data/ssc"
        upstream = self.root / "upstream"
        upstream.mkdir()
        git("init", "-q", cwd=upstream)
        git("config", "uploadpack.allowAnySHA1InWant", "true", cwd=upstream)
        (upstream / ".gitignore").write_text("cache/\nlog/\ncustom/*\n")
        self.commits = {}
        for label, text in (("old", "echo old\n"), ("new", "echo new\n"), ("other", "echo other\n"),
                            ("broken", "if then (\n"), ("missing", None)):
            entry = upstream / "oh-my-zsh.sh"
            if text is None:
                entry.unlink()
            else:
                entry.write_text(text)
            git("add", "-A", cwd=upstream)
            git("commit", "-q", "-m", label, cwd=upstream)
            self.commits[label] = git("rev-parse", "HEAD", cwd=upstream)
        self.upstream = upstream
        self.source = f"file://{upstream}"
        self.pin("new")
        self.env = {"HOME": str(self.home), "XDG_DATA_HOME": str(self.home / "data")}
        for patcher in (mock.patch.object(installer.powershell_setup, "find_pwsh", return_value=None),
                        # tests/test_dependencies.py covers the capability check.
                        mock.patch.object(installer.dependencies, "check", return_value={"zsh": {"status": "ok"}})):
            patcher.start()
            self.addCleanup(patcher.stop)

    def pin(self, commit, replaces=("old",)):
        patcher = mock.patch.dict(installer.CHECKOUTS, {NAME: {
            "source": self.source, "commit": self.commits.get(commit, commit),
            "replaces": [self.commits[label] for label in replaces], "systems": ["macos", "linux"]}})
        patcher.start()
        self.addCleanup(patcher.stop)

    def move_to(self, folder, label):
        """As a user would: fetch another commit into the checkout and detach at it."""
        git("-C", str(folder), "fetch", "--quiet", "--depth=1", self.source, self.commits[label])
        git("-C", str(folder), "checkout", "-q", "--detach", self.commits[label])

    def v1_checkout(self, commit="old"):
        """The checkout v0.1.0 to v1.1.0 left: an empty repository, one
        commit fetched by its ID, HEAD detached at it."""
        folder = self.data / NAME
        self.data.mkdir(parents=True, exist_ok=True)
        subprocess.run(["git", "init", "-q", folder], check=True)
        subprocess.run(["git", "-C", folder, "fetch", "--quiet", "--depth=1", self.source, self.commits[commit]],
                       check=True)
        subprocess.run(["git", "-C", folder, "checkout", "-q", "--detach", "FETCH_HEAD"], check=True)
        return folder

    def run_installer(self, *args):
        def dependencies_step(data, *rest):
            replacement = installer.install_pinned(data, "git", NAME)
            return [replacement] if replacement else []

        with mock.patch.dict(os.environ, self.env), mock.patch.object(sys, "argv", ["install.py", *args]), \
                mock.patch.object(installer, "install_dependencies", side_effect=dependencies_step), \
                mock.patch("sys.stdout.isatty", return_value=False):
            installer.main()

    def assert_settled(self):
        for path in installer.checkout_paths(self.data, NAME)[1:] + (self.data / "write-in-progress",):
            self.assertFalse(os.path.lexists(path), path)

    def head(self):
        return dependencies.checkout_head(self.data / NAME)

    def test_a_clean_checkout_at_an_earlier_pin_is_replaced_in_the_transaction(self):
        folder = self.v1_checkout()
        (folder / "cache").mkdir()
        (folder / "cache/grep-alias").write_text("regenerated\n")  # Oh My Zsh writes this itself.
        with mock.patch("sys.stdout", new_callable=lambda: __import__("io").StringIO()) as output:
            self.run_installer("--yes")
        self.assertEqual(self.head(), self.commits["new"])
        self.assertEqual((folder / "oh-my-zsh.sh").read_text(), "echo new\n")
        self.assertIn(f"Updated {NAME} to {self.commits['new'][:12]}.", output.getvalue())
        self.assertTrue((self.home / ".zshrc").exists())
        self.assert_settled()
        before = tree(folder)
        with mock.patch("sys.stdout", new_callable=lambda: __import__("io").StringIO()) as output:
            self.run_installer("--yes")  # Again: at the pin, nothing to do.
        self.assertNotIn("Downloading", output.getvalue())
        self.assertEqual(tree(folder), before)

    def test_a_checkout_ssc_did_not_make_or_that_was_changed_is_refused_and_left_byte_for_byte(self):
        def edited(folder):
            (folder / "oh-my-zsh.sh").write_text("echo mine\n")

        def own_file(folder):
            (folder / "custom").mkdir()
            (folder / "custom/mine.zsh").write_text("alias mine=true\n")  # Ignored by Git, still the user's.

        def clone(folder):
            shutil.rmtree(folder)
            subprocess.run(["git", "clone", "-q", self.source, folder], check=True)
            subprocess.run(["git", "-C", folder, "checkout", "-q", "--detach", self.commits["old"]], check=True)

        cases = {
            "an edited file": (edited, "it has changes (oh-my-zsh.sh)"),
            "an untracked file": (lambda f: (f / "notes.txt").write_text("mine\n"), "it has changes (notes.txt)"),
            "an ignored file of the user's": (own_file, "it has changes (custom/mine.zsh)"),
            "a branch": (lambda f: git("-C", str(f), "branch", "mine"), "it has branches, tags or remotes of its own"),
            "a remote": (lambda f: git("-C", str(f), "remote", "add", "origin", self.source), "it has branches, tags or remotes of its own"),
            "a clone": (clone, "SSC did not download it"),
            "a commit SSC never shipped": (lambda f: self.move_to(f, "other"), "it is not at a commit SSC shipped"),
        }
        for label, (change, reason) in cases.items():
            with self.subTest(label):
                shutil.rmtree(self.home)
                self.home.mkdir()
                folder = self.v1_checkout()
                change(folder)
                before = tree(folder)
                with self.assertRaises(ValueError) as refused:
                    self.run_installer("--yes")
                self.assertIn(f"SSC cannot update its copy of {NAME} in {folder}: {reason}", str(refused.exception))
                self.assertEqual(tree(folder), before)
                self.assertFalse((self.home / ".zshrc").exists())
                self.assert_settled()

    def test_a_link_in_place_of_the_checkout_is_refused_and_kept(self):
        mine = self.root / "my-oh-my-zsh"
        mine.mkdir()
        self.data.mkdir(parents=True)
        (self.data / NAME).symlink_to(mine)
        with self.assertRaisesRegex(ValueError, "SSC cannot update its copy"):
            self.run_installer("--yes")
        self.assertEqual(os.readlink(self.data / NAME), str(mine))

    def test_a_failed_download_or_check_leaves_the_old_checkout(self):
        cases = {
            "a commit the source does not have": ("f" * 40, subprocess.CalledProcessError, ""),
            "no oh-my-zsh.sh": ("missing", ValueError, "has no oh-my-zsh.sh"),
        }
        if shutil.which("zsh"):
            cases["a syntax error"] = ("broken", ValueError, "Zsh cannot read oh-my-zsh.sh")
        for label, (commit, error, message) in cases.items():
            with self.subTest(label):
                shutil.rmtree(self.home)
                self.home.mkdir()
                self.pin(commit)
                folder = self.v1_checkout()
                before = tree(folder)
                with self.assertRaisesRegex(error, message), \
                        mock.patch.object(installer.dependencies, "shell_path", return_value=os.environ["PATH"]):
                    self.run_installer("--yes")
                self.assertEqual(tree(folder), before)
                self.assertFalse((self.home / ".zshrc").exists())
                self.assert_settled()

    def test_a_failed_configuration_write_puts_the_old_checkout_back(self):
        folder = self.v1_checkout()
        before = tree(folder)
        write = installer.write

        def full_disk(path, value):
            if path.name == ".zshrc" and value is not None:
                self.assertEqual(self.head(), self.commits["new"])  # Swapped in by then.
                raise OSError(28, "No space left on device")
            write(path, value)

        with mock.patch.object(installer, "write", side_effect=full_disk), \
                self.assertRaisesRegex(OSError, "No space left"):
            self.run_installer("--yes")
        self.assertEqual(tree(folder), before)
        self.assertFalse((self.home / ".zshrc").exists())
        self.assert_settled()

    def interrupt(self):
        """Stop the run as a power cut would, after the swap: no rollback."""
        write = installer.write

        def power_cut(path, value):
            if path.name == ".zshrc" and value is not None:
                raise SystemExit("power cut")
            write(path, value)

        with mock.patch.object(installer, "write", side_effect=power_cut), self.assertRaises(SystemExit):
            self.run_installer("--yes")
        self.assertTrue((self.data / "write-in-progress").exists())

    def test_an_interrupted_replacement_is_recovered_without_the_network_or_the_manifest(self):
        for moment in ("after the swap", "between the two renames"):
            with self.subTest(moment):
                shutil.rmtree(self.home)
                self.home.mkdir()
                if not self.upstream.exists():
                    (self.root / "offline").rename(self.upstream)
                folder = self.v1_checkout()
                before = tree(folder)
                self.interrupt()
                destination, staged, previous = installer.checkout_paths(self.data, NAME)
                if moment == "between the two renames":
                    destination.rename(staged)
                self.upstream.rename(self.root / "offline")  # No network from here on.
                with self.assertRaisesRegex(ValueError, "A previous configuration write was interrupted"):
                    self.run_installer("restore", "--yes")  # Restore is a separate step; it waits.
                with mock.patch("sys.stdout", new_callable=lambda: __import__("io").StringIO()) as output:
                    self.run_installer("recover", "--dry-run")
                self.assertIn(f"Would put back {NAME} at {self.commits['old'][:12]}", output.getvalue())
                with mock.patch.object(installer, "CHECKOUTS", {}), \
                        mock.patch.object(installer, "DEPENDENCIES_ERROR", dependencies.ManifestError("damaged")):
                    self.run_installer("recover")
                self.assertEqual(tree(folder), before)
                self.assert_settled()

    def test_recovery_leaves_a_checkout_that_changed_after_the_interruption(self):
        self.v1_checkout()
        self.interrupt()
        destination, staged, previous = installer.checkout_paths(self.data, NAME)
        self.move_to(destination, "other")
        kept = tree(previous), tree(destination)
        with self.assertRaisesRegex(ValueError, f"Changed after interruption: .*{NAME}"):
            self.run_installer("recover")
        self.assertEqual((tree(previous), tree(destination)), kept)
        self.assertTrue((self.data / "write-in-progress").exists())

    def test_copies_left_by_a_stopped_run_are_settled_next_time(self):
        folder = self.v1_checkout("new")
        destination, staged, previous = installer.checkout_paths(self.data, NAME)
        shutil.copytree(folder, staged)
        shutil.copytree(folder, previous)
        before = tree(folder)
        self.run_installer("--yes")
        self.assertEqual(tree(folder), before)
        self.assert_settled()
        # A kept copy where the checkout is missing goes back.
        folder.rename(previous)
        self.run_installer("restore", "--yes")
        self.assertEqual(tree(folder), before)
        self.assert_settled()


if __name__ == "__main__":
    unittest.main()
