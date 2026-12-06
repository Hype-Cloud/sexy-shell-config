"""Guard the public repository and release payload against personal data.

Gitleaks covers credentials in CI. This test covers what secret scanners do not:
absolute paths into a personal home directory, private network addresses,
local hostnames and unexpected e-mail addresses in distributed files.
"""
from pathlib import Path
import re
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.

ROOT = Path(__file__).resolve().parents[1]
SKIP_DIRS = {".git", "__pycache__", "dist"}
SKIP_SUFFIXES = {".ttf"}
# Upstream copyright notices that ship with the Powerlevel10k template.
ALLOWED_EMAILS = {"roman.perepelitsa@gmail.com", "bhilburn@gmail.com"}
# File names that look like local hostnames: the PowerShell profile's
# profile.local.ps1, like ~/.zshrc.local.
ALLOWED_HOSTNAMES = {"profile.local"}
PATTERNS = {
    "personal macOS home path": re.compile(r"/Users/(?!Shared\b)[A-Za-z0-9._-]+"),
    "personal Linux home path": re.compile(r"/home/(?!linuxbrew\b)[A-Za-z0-9._-]+"),
    "private IPv4 address": re.compile(
        r"\b(?:10\.\d{1,3}|192\.168|172\.(?:1[6-9]|2\d|3[01]))\.\d{1,3}\.\d{1,3}\b"),
    "local hostname": re.compile(
        r"(?<![\w./-])[A-Za-z0-9-]+\.(?:local|lan|home\.arpa|internal)\b(?![\w/-])"),
    "private key": re.compile(r"BEGIN [A-Z ]*PRIVATE KEY"),
}
EMAIL = re.compile(r"[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}")


def distributed_files():
    for path in sorted(ROOT.rglob("*")):
        relative = path.relative_to(ROOT)
        if path.is_file() and not SKIP_DIRS.intersection(relative.parts) \
                and path.suffix not in SKIP_SUFFIXES and relative.parts[0] != "tests":
            yield relative, path.read_text(encoding="utf-8", errors="replace")


class PrivacyTests(unittest.TestCase):
    def test_no_personal_paths_addresses_or_keys(self):
        findings = []
        for relative, text in distributed_files():
            for label, pattern in PATTERNS.items():
                findings += [f"{relative}: {label}" for match in pattern.finditer(text)
                             if not (label == "local hostname" and match[0] in ALLOWED_HOSTNAMES)]
            findings += [f"{relative}: e-mail address" for match in EMAIL.finditer(text)
                         if match[0].lower() not in ALLOWED_EMAILS]
        self.assertEqual(findings, [])

    def test_ignored_local_files_stay_out_of_git(self):
        ignored = (ROOT / ".gitignore").read_text().split()
        for entry in (".zshrc.local", ".env", ".env.*"):
            self.assertIn(entry, ignored)


if __name__ == "__main__":
    unittest.main()
