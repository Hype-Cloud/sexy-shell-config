"""dependencies.json and dependencies.py (issue #74): the values, the strict
checks, the copies in get.sh and get.ps1, and the read-only observation."""
import contextlib
import copy
import io
import json
import os
from pathlib import Path
import re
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
import cleanup  # noqa: E402
import dependencies  # noqa: E402
import install as installer  # noqa: E402

FASTFETCH = "https://github.com/fastfetch-cli/fastfetch/releases/download/2.71.0/fastfetch-linux-"


class ManifestTests(unittest.TestCase):
    def setUp(self):
        self.manifest = dependencies.load()
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()

    def write(self, content):
        path = self.root / "dependencies.json"
        if isinstance(content, bytes):
            path.write_bytes(content)
        else:
            path.write_text(content if isinstance(content, str) else json.dumps(content), encoding="utf-8")
        return path

    def test_the_values_are_the_ones_ssc_used_before_the_manifest(self):
        # Moving them into the manifest changed none of them. A pin bump changes
        # this test on purpose, in its own reviewed PR (#76).
        self.assertEqual({name: (entry["source"], entry["commit"], entry["systems"])
                          for name, entry in installer.CHECKOUTS.items()}, {
            "oh-my-zsh": ("https://github.com/ohmyzsh/ohmyzsh.git", "d745fbf3bd49a5038e089d7d343ca89db0cbaaff",
                          ["macos", "linux"]),
            "powerlevel10k": ("https://github.com/romkatv/powerlevel10k.git",
                              "35833ea15f14b71dbcebc7e54c104d8d56ca5268", ["linux"]),
            "fzf-legacy": ("https://github.com/junegunn/fzf.git", "d7d2ac39513f2068f70fbe717d212c9bce8750ed", ["linux"]),
        })
        # v0.1.0 to v1.1.0 all shipped these same commits, so no checkout has an
        # earlier one to replace yet.
        self.assertEqual({name: entry["replaces"] for name, entry in installer.CHECKOUTS.items()},
                         {"oh-my-zsh": [], "powerlevel10k": [], "fzf-legacy": []})
        self.assertEqual(installer.FASTFETCH["version"], "2.71.0")
        self.assertEqual(installer.FASTFETCH_DEBS, {
            "x86_64": (FASTFETCH + "amd64.deb", "6dc0b71c03e58f9f981a6b3c62b4fa3fb30b9d5ee9fa783302c91ea4c2a3600e"),
            "aarch64": (FASTFETCH + "aarch64.deb", "ee894a030fb6fecc5151ebe83ce55c9c72966fd1c708ee6be23af448c0a5f149"),
        })
        self.assertEqual(installer.FORMULAE, (
            "zsh", "git", "curl", "nano", "eza", "fastfetch", "fzf", "zoxide",
            "powerlevel10k", "zsh-autosuggestions", "zsh-syntax-highlighting", "zsh-you-should-use"))
        self.assertEqual(installer.TOOLS, ("python", "toilet", "jq", "ripgrep", "fd", "bat", "lazygit"))
        self.assertEqual(installer.POWERSHELL_FORMULAE, ("oh-my-posh",))
        self.assertEqual(installer.APT_PACKAGES, (
            "zsh", "git", "curl", "ca-certificates", "nano", "eza", "fzf", "zoxide",
            "zsh-autosuggestions", "zsh-syntax-highlighting"))
        self.assertEqual(installer.APT_TOOLS, ("python3", "toilet", "jq", "ripgrep", "fd-find", "bat", "lazygit"))
        self.assertIsNone(installer.DEPENDENCIES_ERROR)

    def test_install_py_keeps_no_pin_of_its_own(self):
        source = (ROOT / "install.py").read_text()
        self.assertEqual(re.findall(r"\b[0-9a-f]{40}\b|\b[0-9a-f]{64}\b", source), [])
        for entry in installer.CHECKOUTS.values():
            self.assertNotIn(entry["source"], source)
        self.assertNotIn("fastfetch/releases", source)

    def test_get_sh_carries_the_bootstrap_values(self):
        # get.sh runs before the release archive is there, so it keeps its own
        # copy; this keeps the two equal.
        text = (ROOT / "get.sh").read_text()
        homebrew = self.manifest["bootstrap"]["homebrew"]
        self.assertIn(f"\nSSC_HOMEBREW_PKG={homebrew['package']}\n", text)
        self.assertIn(f"\nSSC_HOMEBREW_TEAM={homebrew['team-id']}\n", text)
        self.assertEqual(re.findall(r'"\$SSC_BREW" install (\S+)', text), [homebrew["python"]])
        self.assertEqual(re.findall(r"apt-get install -y (\S+) <&3", text), [self.manifest["bootstrap"]["apt"]["python"]])

    def test_get_ps1_lists_the_winget_packages_of_the_manifest(self):
        # get.ps1 runs on Windows without Python, so it keeps its own tables:
        # the PowerShell 7 packages, and the optional tools of -WithTools.
        text = (ROOT / "get.ps1").read_text()
        for function, group in (("Get-SscPackageList", "powershell"), ("Get-SscExtraPackageList", "tools")):
            body = text[text.index(f"function {function} {{"):]
            body = body[:body.index("\n    }\n")]
            both = re.findall(r"'([^']*)'", re.search(r"\$both = @\(([^)]*)\)", body).group(1))
            rows = re.findall(r"\[pscustomobject\]@\{ Id = '([^']+)'; Name = '([^']+)'; Command = '([^']+)'; "
                              r"Architectures = (\$both|@\([^)]*\)); Options = @\(([^)]*)\); Family = '([^']*)' \}", body)
            self.assertEqual(len(rows), body.count("[pscustomobject]"))
            listed = [{"id": id_, "name": name, "command": command,
                       "architectures": both if architectures == "$both" else re.findall(r"'([^']*)'", architectures),
                       "options": re.findall(r"'([^']*)'", options), "family": family or None}
                      for id_, name, command, architectures, options, family in rows]
            self.assertEqual(listed, self.manifest["packages"]["winget"][group], function)

    def test_checkouts_are_fetched_on_the_systems_the_manifest_names(self):
        fetched = {}
        for system in ("Darwin", "Linux"):
            with mock.patch.object(installer.platform, "system", return_value=system), \
                    mock.patch.object(installer, "install_brew_dependencies", return_value="git"), \
                    mock.patch.object(installer, "install_apt_dependencies"), \
                    mock.patch.object(installer.subprocess, "run", return_value=mock.Mock(returncode=1, stdout=b"")), \
                    mock.patch.object(installer, "install_pinned", return_value=None) as pinned, \
                    mock.patch.dict(os.environ, SSC_TEST_SANDBOX=""):  # Every package step is a mock.
                installer.install_dependencies(self.root, False)  # Linux: fzf without --zsh.
            fetched[system] = {call.args[2] for call in pinned.call_args_list}
        self.assertEqual(installer.CHECKOUTS, self.manifest["checkouts"])
        for name, entry in self.manifest["checkouts"].items():
            for system, label in (("Darwin", "macos"), ("Linux", "linux")):
                self.assertEqual(name in fetched[system], label in entry["systems"], (name, system))

    def test_a_manifest_that_is_not_exactly_right_is_refused(self):
        def change(edit):
            data = copy.deepcopy(self.manifest)
            edit(data)
            return data

        checkout = self.manifest["checkouts"]["oh-my-zsh"]
        cases = {
            "a key twice": '{"schema": 1, ' + json.dumps(self.manifest)[1:],
            "an unknown key": change(lambda d: d["checkouts"]["oh-my-zsh"].update(branch="master")),
            "a missing key": change(lambda d: d["bootstrap"].pop("apt")),
            "an unknown checkout": change(lambda d: d["checkouts"].update({"zsh-z": checkout})),
            "a short commit": change(lambda d: d["checkouts"]["oh-my-zsh"].update(commit=checkout["commit"][:39])),
            "an upper-case commit": change(lambda d: d["checkouts"]["oh-my-zsh"].update(commit=checkout["commit"].upper())),
            "a branch for a commit": change(lambda d: d["checkouts"]["oh-my-zsh"].update(commit="master")),
            "no list of earlier commits": change(lambda d: d["checkouts"]["oh-my-zsh"].pop("replaces")),
            "a short earlier commit": change(lambda d: d["checkouts"]["oh-my-zsh"].update(
                replaces=[checkout["commit"][:12]])),
            "the pin as an earlier commit": change(lambda d: d["checkouts"]["oh-my-zsh"].update(
                replaces=[checkout["commit"]])),
            "an earlier commit twice": change(lambda d: d["checkouts"]["oh-my-zsh"].update(
                replaces=["a" * 40, "a" * 40])),
            "an http source": change(lambda d: d["checkouts"]["oh-my-zsh"].update(
                source=checkout["source"].replace("https", "http"))),
            "a source off GitHub": change(lambda d: d["checkouts"]["oh-my-zsh"].update(
                source="https://example.com/ohmyzsh/ohmyzsh.git")),
            "a source with a line break": change(lambda d: d["checkouts"]["oh-my-zsh"].update(
                source=checkout["source"] + "\n")),
            "an unknown system": change(lambda d: d["checkouts"]["oh-my-zsh"].update(systems=["windows"])),
            "no system": change(lambda d: d["checkouts"]["oh-my-zsh"].update(systems=[])),
            "a short checksum": change(lambda d: d["artifacts"]["fastfetch-deb"]["files"]["x86_64"].update(
                sha256="0" * 63)),
            "a URL of another version": change(lambda d: d["artifacts"]["fastfetch-deb"].update(version="2.72.0")),
            "an http URL": change(lambda d: d["artifacts"]["fastfetch-deb"]["files"]["x86_64"].update(
                url=FASTFETCH.replace("https", "http") + "amd64.deb")),
            "an unknown CPU": change(lambda d: d["artifacts"]["fastfetch-deb"]["files"].update(
                riscv64=d["artifacts"]["fastfetch-deb"]["files"]["x86_64"])),
            "one checksum for two files": change(lambda d: d["artifacts"]["fastfetch-deb"]["files"]["aarch64"].update(
                sha256=d["artifacts"]["fastfetch-deb"]["files"]["x86_64"]["sha256"])),
            "schema 2": change(lambda d: d.update(schema=2)),
            "schema true": change(lambda d: d.update(schema=True)),
            "schema as text": change(lambda d: d.update(schema="1")),
            "a package name with a command": change(lambda d: d["packages"]["apt"]["required"].append("zsh;reboot")),
            "an upper-case package": change(lambda d: d["packages"]["apt"]["tools"].append("Jq")),
            "a package twice": change(lambda d: d["packages"]["homebrew"]["required"].append("git")),
            "a package in two groups": change(lambda d: d["packages"]["apt"]["tools"].append("git")),
            "a WinGet ID twice": change(lambda d: d["packages"]["winget"]["powershell"].append(
                dict(d["packages"]["winget"]["powershell"][0], command="pwsh2", id="microsoft.powershell"))),
            "a WinGet option with a value of its own": change(
                lambda d: d["packages"]["winget"]["powershell"][0].update(options=["--override", "/S /D=C:\\"])),
            "an unknown Windows CPU": change(
                lambda d: d["packages"]["winget"]["powershell"][0].update(architectures=["x86"])),
            "a lower-case team ID": change(lambda d: d["bootstrap"]["homebrew"].update({"team-id": "927jganw46"})),
            "Homebrew from elsewhere": change(lambda d: d["bootstrap"]["homebrew"].update(
                package="https://example.com/Homebrew.pkg")),
            "NaN": json.dumps(self.manifest).replace('"schema": 1', '"schema": NaN'),
            "not UTF-8": b'{"schema": "\xff"}',
            "not JSON": "{",
            "a list": "[]",
            "too large": " " * (dependencies.LIMIT + 1),
        }
        for name, content in cases.items():
            with self.subTest(name):
                with self.assertRaisesRegex(dependencies.ManifestError, r"^dependencies\.json"):
                    dependencies.load(self.write(content))
        # The unchanged manifest passes the same way.
        self.assertEqual(dependencies.load(self.write(self.manifest)), self.manifest)

    def test_a_link_or_a_missing_manifest_is_refused(self):
        target = self.write(self.manifest)
        link = self.root / "link.json"
        link.symlink_to(target)
        for path in (link, self.root / "missing.json", self.root):
            with self.subTest(path.name), self.assertRaises(dependencies.ManifestError):
                dependencies.load(path)


class DamagedManifestTests(unittest.TestCase):
    """Install and update stop before any change; restore and recover work."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.home = self.root / "home"
        self.home.mkdir()
        self.repo = self.root / "repo"
        shutil.copytree(ROOT, self.repo, ignore=shutil.ignore_patterns(".git", "dist", "__pycache__"))
        self.env = dict(os.environ, HOME=str(self.home), XDG_DATA_HOME=str(self.home / "data"))
        for name in ("ZDOTDIR", "VSCODE_INJECTION"):
            self.env.pop(name, None)

    def run_installer(self, *args):
        return subprocess.run([self.repo / "install.sh", *args], env=self.env, capture_output=True, text=True)

    def test_install_and_update_stop_restore_and_recover_work(self):
        (self.home / ".zshrc").write_text("# mine\n")
        (self.repo / "dependencies.json").write_text("{")
        result = self.run_installer("--skip-deps", "--yes", "install")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("This SSC download is damaged (dependencies.json is not valid JSON", result.stderr + result.stdout)
        self.assertEqual(sorted(path.name for path in self.home.iterdir()), [".zshrc"])  # Not even SSC's folder.

        (self.repo / "dependencies.json").write_text((ROOT / "dependencies.json").read_text())
        result = self.run_installer("--skip-deps", "--yes", "install")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        installed = (self.home / ".zshrc").read_text()
        self.assertNotEqual(installed, "# mine\n")

        (self.repo / "dependencies.json").write_text('{"schema": 2}')
        for command in ("install", "update"):
            result = self.run_installer("--skip-deps", "--yes", command)
            self.assertNotEqual(result.returncode, 0, command)
            self.assertIn("so it cannot install or update. Nothing was changed.", result.stderr + result.stdout)
            self.assertEqual((self.home / ".zshrc").read_text(), installed)
        result = self.run_installer("recover")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        result = self.run_installer("restore")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual((self.home / ".zshrc").read_text(), "# mine\n")


class ObservationTests(unittest.TestCase):
    def setUp(self):
        self.manifest = dependencies.load()
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.home = self.root / "home"
        self.data = self.home / ".local/share/ssc"
        self.data.mkdir(parents=True)
        self.environ = {"PATH": str(self.home / "bin")}

    def checkout(self, name, head):
        (self.data / name / ".git").mkdir(parents=True)
        (self.data / name / ".git/HEAD").write_text(head + "\n")

    def observe(self, system, machine, **patches):
        with contextlib.ExitStack() as stack:
            stack.enter_context(mock.patch.object(dependencies.platform, "system", return_value=system))
            stack.enter_context(mock.patch.object(dependencies.platform, "machine", return_value=machine))
            for name, value in patches.items():
                stack.enter_context(mock.patch.object(dependencies, name, value))
            report = dependencies.observe(self.manifest, home=self.home, environ=self.environ,
                                          homebrew=self.root / "homebrew")
        self.assertNotIn(str(self.root), json.dumps(report))  # No local path.
        return report

    def test_linux_checkouts_packages_and_the_fastfetch_deb(self):
        self.checkout("oh-my-zsh", self.manifest["checkouts"]["oh-my-zsh"]["commit"])
        self.checkout("powerlevel10k", "0" * 40)
        cleanup.record(self.data, "apt", ["eza"], first_install=True)
        cleanup.record(self.data, "apt", ["fastfetch"], source="official .deb")
        bin_folder = self.home / "bin"
        bin_folder.mkdir()
        zsh = bin_folder / "zsh"
        zsh.write_bytes(b"\x7fELF\x02\x01\x01" + bytes(11) + (183).to_bytes(2, "little") + bytes(40))
        zsh.chmod(0o755)
        versions = {"eza": {"version": "0.18.2-1", "architecture": "arm64"},
                    "fastfetch": {"version": "2.71.0", "architecture": "arm64"}}
        report = self.observe("Linux", "aarch64", _dpkg_versions=lambda names: {n: versions.get(n) for n in names})
        self.assertEqual(report["checkouts"], {
            "oh-my-zsh": {"state": "pinned", "commit": self.manifest["checkouts"]["oh-my-zsh"]["commit"]},
            "powerlevel10k": {"state": "different", "commit": "0" * 40},
            "fzf-legacy": {"state": "absent"},
        })
        self.assertEqual(report["inventory"], "complete")
        self.assertEqual(report["packages"]["required"]["eza"],
                         {"installed": versions["eza"], "installed_by_ssc": True})
        self.assertEqual(report["packages"]["required"]["zsh"], {"installed": None, "installed_by_ssc": False})
        self.assertEqual(report["artifacts"]["fastfetch-deb"], {
            "version": "2.71.0", "for_this_cpu": True, "installed": versions["fastfetch"],
            "installed_by_ssc": "official .deb"})
        self.assertEqual(report["commands"]["zsh"], {"source": "home", "architecture": ["aarch64"]})
        self.assertIsNone(report["commands"]["git"])

    def test_without_an_inventory_or_package_database_ownership_stays_unknown(self):
        (self.data / cleanup.INVENTORY).write_text("{")
        (self.data / "oh-my-zsh").mkdir()  # No .git: not something to judge.
        report = self.observe("Linux", "riscv64", _dpkg_versions=lambda names: None)
        self.assertEqual(report["inventory"], "missing or unreadable")
        self.assertEqual(report["packages"], {"manager": "apt", "state": "unknown"})
        self.assertEqual(report["checkouts"]["oh-my-zsh"], {"state": "unknown"})
        self.assertEqual(report["artifacts"]["fastfetch-deb"],
                         {"version": "2.71.0", "for_this_cpu": False, "installed": None, "installed_by_ssc": None})

    def test_macos_reads_homebrew_s_links_and_runs_no_brew(self):
        prefix = self.root / "homebrew"
        for formula, version, links in (("eza", "0.23.5", ("eza",)), ("python@3.15", "3.15.2", ("python",))):
            (prefix / "Cellar" / formula / version).mkdir(parents=True)
            for link in links:
                (prefix / "opt").mkdir(exist_ok=True)
                (prefix / "opt" / link).symlink_to(Path("../Cellar") / formula / version)
        (prefix / "opt" / "fzf").symlink_to(self.root)  # Not a keg.
        cleanup.record(self.data, "brew-formula", ["eza"])
        with mock.patch.object(dependencies.subprocess, "run", side_effect=AssertionError("ran a command")):
            report = self.observe("Darwin", "arm64")
        self.assertEqual(report["checkouts"], {"oh-my-zsh": {"state": "absent"}})
        self.assertEqual(report["packages"]["manager"], "homebrew")
        self.assertEqual(report["packages"]["required"]["eza"],
                         {"installed": {"formula": "eza", "version": "0.23.5"}, "installed_by_ssc": True})
        self.assertEqual(report["packages"]["tools"]["python"]["installed"], {"formula": "python@3.15", "version": "3.15.2"})
        self.assertIsNone(report["packages"]["required"]["fzf"]["installed"])
        self.assertEqual(report["inventory"], "partial")
        self.assertEqual(report["artifacts"], {})

    def test_the_cpu_comes_from_the_program_header(self):
        def program(name, content):
            path = self.root / name
            path.write_bytes(content)
            return path

        def fat(*cpus):
            return (b"\xca\xfe\xba\xbe" + len(cpus).to_bytes(4, "big")
                    + b"".join(cpu.to_bytes(4, "big") + subtype.to_bytes(4, "big") + bytes(12) for cpu, subtype in cpus))

        cases = {
            "elf-x86_64": (b"\x7fELF\x02\x01\x01" + bytes(11) + (62).to_bytes(2, "little"), ["x86_64"]),
            "elf-aarch64": (b"\x7fELF\x02\x01\x01" + bytes(11) + (183).to_bytes(2, "little"), ["aarch64"]),
            "macho-arm64": (b"\xcf\xfa\xed\xfe" + (0x0100000C).to_bytes(4, "little") + bytes(4), ["arm64"]),
            "universal": (fat((0x01000007, 3), (0x0100000C, 2)), ["x86_64", "arm64e"]),
            "script": (b"#!/bin/sh\n", ["script"]),
            "java-class": (b"\xca\xfe\xba\xbe\x00\x00\x00\x34" + bytes(32), None),
            "text": (b"hello", None),
        }
        for name, (content, expected) in cases.items():
            with self.subTest(name):
                self.assertEqual(dependencies.architecture(program(name, content)), expected)
        self.assertIsNone(dependencies.architecture(self.root / "missing"))

    def test_the_command_prints_json_and_no_path(self):
        env = dict(os.environ, HOME=str(self.home), XDG_DATA_HOME=str(self.home / ".local/share"))
        result = subprocess.run([sys.executable, ROOT / "dependencies.py", "observe"], env=env,
                                capture_output=True, text=True, check=True)
        self.assertEqual(json.loads(result.stdout)["observation"], 1)
        self.assertNotIn(str(self.home), result.stdout)
        wrong = subprocess.run([sys.executable, ROOT / "dependencies.py"], capture_output=True, text=True)
        self.assertEqual(wrong.returncode, 2)



class CapabilityTests(unittest.TestCase):
    """The check before the configuration is written (issue #75), with
    stand-in tools: what works, what is missing, what only seems to work."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.data = self.root / "data"
        self.data.mkdir()
        self.distribution = self.root / "fzf-examples"
        self.tool("zsh", 'echo 5.9')
        self.tool("fzf", 'case $1 in --version) echo "0.60.0 (brew)";; --zsh) echo "# fzf keys";; esac')
        self.tool("zoxide", 'case $1 in --version) echo "zoxide 0.9.4";; init) echo "function z {}";; esac')
        self.tool("eza", 'case $1 in --version) printf "eza - a modern ls\\nv0.20.0 [+git]\\n";; *) echo .;; esac')
        self.tool("fastfetch", 'case $1 in --version) echo "fastfetch 2.71.0 (aarch64)";; '
                               '--config) echo \'[{"type": "OS", "result": {}}]\';; esac')

    def tool(self, name, script):
        path = self.bin / name
        path.write_text(f"#!/bin/sh\n{script}\n")
        path.chmod(0o755)

    def check(self, mac=False, timeout=5, powershell=False):
        results = dependencies.check(mac, self.data, path=str(self.bin) + os.pathsep + "/bin" + os.pathsep + "/usr/bin",
                                     timeout=timeout, distribution=self.distribution, powershell=powershell)
        self.assertNotIn(str(self.root), json.dumps(results))  # No local path.
        return results

    def test_everything_works(self):
        results = self.check()
        self.assertEqual(results["zsh"], {"status": "ok", "native": None, "version": "5.9"})
        self.assertEqual(results["fzf"], {"status": "ok", "native": None, "version": "0.60.0", "zsh": "fzf --zsh"})
        self.assertEqual({name: (entry["status"], entry["version"]) for name, entry in results.items()}, {
            "zsh": ("ok", "5.9"), "fzf": ("ok", "0.60.0"), "zoxide": ("ok", "0.9.4"), "eza": ("ok", "0.20.0"),
            "fastfetch": ("ok", "2.71.0")})
        self.assertIsNone(dependencies.zsh_problem(results))
        self.assertEqual(dependencies.notes(results, mac=False), [])

    def test_missing_tools_are_named_and_zsh_is_required(self):
        for name in ("fzf", "zoxide", "eza", "fastfetch"):
            (self.bin / name).unlink()
        results = dependencies.check(False, self.data, path=str(self.bin), timeout=5, distribution=self.distribution)
        self.assertEqual([results[name]["status"] for name in ("fzf", "zoxide", "eza", "fastfetch")], ["missing"] * 4)
        self.assertEqual(len(dependencies.notes(results, mac=False)), 4)
        self.assertIn("Not available in the new shell: the system overview (Fastfetch). fastfetch is not installed.",
                      dependencies.notes(results, mac=False))
        self.assertIsNone(dependencies.zsh_problem(results))
        (self.bin / "zsh").unlink()
        results = dependencies.check(False, self.data, path=str(self.bin), timeout=5, distribution=self.distribution)
        self.assertEqual(dependencies.zsh_problem(results), "Zsh is not installed (it is not on PATH)")
        self.tool("zsh", "echo 'zsh: cannot load /usr/lib/zsh/5.9/zsh/zle.so' >&2; exit 1")
        problem = dependencies.zsh_problem(self.check())
        self.assertEqual(problem, "Zsh does not start (exit code 1: zsh: cannot load <path>)")
        self.tool("zsh", "echo")  # Exit code 0, but no version: not a working Zsh.
        self.assertTrue(dependencies.zsh_problem(self.check()).startswith("Zsh does not start"))

    def test_powershell_7_and_its_prompt_are_checked_only_with_the_powershell_target(self):
        self.assertNotIn("pwsh", self.check())
        self.tool("pwsh", 'case $1 in --version) echo "PowerShell 7.5.2";; *) echo "7.5.2";; esac')
        self.tool("oh-my-posh", 'case $1 in --version) echo "19.8.0";; '
                                'init) echo "unknown flag: --print" >&2; exit 1;; esac')
        results = self.check(powershell=True)
        self.assertEqual((results["pwsh"]["status"], results["pwsh"]["version"]), ("ok", "7.5.2"))
        self.assertEqual(results["oh-my-posh"]["status"], "failed")
        self.assertIn("Not working in PowerShell 7: SSC's prompt; PowerShell keeps its own. oh-my-posh 19.8.0: it does "
                      "not set up SSC's prompt (oh-my-posh init pwsh) (exit code 1: unknown flag: --print).",
                      dependencies.notes(results, mac=False))
        self.tool("oh-my-posh", 'case $1 in --version) echo "26.1.0";; init) echo "& oh-my-posh.ps1";; esac')
        self.tool("pwsh", "exit 1")
        results = self.check(powershell=True)
        self.assertEqual((results["pwsh"]["status"], results["oh-my-posh"]["status"]), ("failed", "ok"))
        self.assertTrue(any(line.startswith("Not working in PowerShell 7: SSC's profile. pwsh")
                            for line in dependencies.notes(results, mac=False)))

    def test_an_fzf_without_zsh_integration_uses_the_same_fallbacks_as_the_shell(self):
        self.tool("fzf", 'case $1 in --version) echo "0.44.1 (debian)";; '
                         '--zsh) echo "unknown option: --zsh" >&2; exit 2;; esac')
        results = self.check()
        self.assertEqual(results["fzf"]["status"], "failed")
        self.assertIn("Not working in the new shell: Ctrl+T and Ctrl+R (fzf). fzf 0.44.1: it has no Zsh integration "
                      "(fzf --zsh) (exit code 2: unknown option: --zsh); install fzf 0.48 or later, which has "
                      "fzf --zsh.", dependencies.notes(results, mac=False))
        self.distribution.mkdir()
        (self.distribution / "key-bindings.zsh").write_text("# keys\n")
        self.assertEqual(self.check()["fzf"], {"status": "ok", "native": None, "version": "0.44.1",
                                               "zsh": "the distribution's files"})
        (self.data / "fzf-legacy/shell").mkdir(parents=True)
        (self.data / "fzf-legacy/shell/key-bindings.zsh").write_text("# keys\n")
        self.assertEqual(self.check()["fzf"]["zsh"], "SSC's copy")
        self.assertEqual(self.check(mac=True)["fzf"]["status"], "failed")  # The Mac's zshrc has no fallback.

    def test_what_only_seems_to_work_or_never_ends_fails(self):
        self.tool("zoxide", 'case $1 in --version) echo "zoxide 0.9.4";; esac')  # init prints nothing.
        self.tool("fastfetch", 'case $1 in --version) echo "fastfetch 1.12.2";; '
                               '--config) echo "Error: unknown module type Disk";; esac')  # Exit 0, not JSON.
        self.tool("eza", 'case $1 in --version) echo "v0.10.0";; '
                         '*) echo "Flag --icons cannot take a value" >&2; exit 3;; esac')
        results = self.check()
        self.assertEqual({name: results[name]["status"] for name in ("zoxide", "fastfetch", "eza")},
                         {"zoxide": "failed", "fastfetch": "failed", "eza": "failed"})
        self.assertEqual(results["fastfetch"]["detail"],
                         "Fastfetch does not accept SSC's settings (exit code 0: Error: unknown module type Disk)")
        self.assertIn("plain ls is used", " ".join(dependencies.notes(results, mac=False)))
        self.tool("fastfetch", 'case $1 in --version) echo "fastfetch 2.71.0";; *) sleep 5;; esac')
        results = self.check(timeout=1)
        self.assertEqual(results["fastfetch"]["detail"], "Fastfetch does not accept SSC's settings (it did not finish)")

    def test_a_tool_built_for_another_cpu_is_named(self):
        with mock.patch.object(dependencies.platform, "machine", return_value="aarch64"), \
                mock.patch.object(dependencies, "architecture",
                                  side_effect=lambda path: ["x86_64"] if path.endswith("eza") else ["aarch64"]):
            results = self.check()
        self.assertFalse(results["eza"]["native"])
        self.assertTrue(results["zsh"]["native"])
        self.assertEqual(dependencies.notes(results, mac=False),
                         ["eza is not built for this computer's CPU, so it runs emulated and slower; "
                          "install the native build."])

    def test_the_result_is_kept_for_observe_and_a_damaged_record_is_unknown(self):
        dependencies.save_check(self.data, self.check())
        self.assertEqual(dependencies.last_check(self.data)["tools"]["zsh"]["version"], "5.9")
        (self.data / dependencies.CHECK_RECORD).write_text("{")
        self.assertIsNone(dependencies.last_check(self.data))
        dependencies.save_check(self.root / "missing" / "folder", {})  # A failed write changes nothing.

    def test_the_installer_stops_before_any_change_when_zsh_is_missing(self):
        home = self.root / "home"
        home.mkdir()
        (home / ".zshrc").write_text("# mine\n")
        argv = ["install.py", "--skip-deps", "--yes", "install"]
        missing = {"zsh": {"status": "missing"}}
        with mock.patch.dict(os.environ, {"HOME": str(home), "XDG_DATA_HOME": str(home / "data")}), \
                mock.patch.object(sys, "argv", argv), \
                mock.patch.object(installer.powershell_setup, "find_pwsh", return_value=None), \
                mock.patch.object(installer.dependencies, "check", return_value=missing), \
                contextlib.redirect_stdout(io.StringIO()):
            os.environ.pop("ZDOTDIR", None)
            with self.assertRaisesRegex(ValueError, "^Zsh is not installed .*, so SSC did not change your shell "
                                                    "configuration"):
                installer.main()
        self.assertEqual((home / ".zshrc").read_text(), "# mine\n")
        self.assertFalse((home / ".zprofile").exists())


if __name__ == "__main__":
    unittest.main()
