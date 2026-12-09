"""Versions of releases and internal builds (#108): tests/release_versions.py."""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.
from release_versions import check, key  # noqa: E402

ROOT = Path(__file__).resolve().parents[1]
TAGS = ["refs/tags/v1.0.0\n", "refs/tags/v1.1.0\n", "refs/tags/v1.2.0-beta.2\n"]
ARTIFACTS = ["ssc-test\n", "ssc-internal-v1.2.0-beta.3\n", "ssc-internal-v1.3.0-rc.1\n"]


class Versions(unittest.TestCase):
    def test_order(self):
        order = ["v1.1.0", "v1.2.0-beta.2", "v1.2.0-beta.10", "v1.2.0-rc.1", "v1.2.0"]
        self.assertEqual(sorted(order, key=key), order)
        for bad in ["1.2.0", "v1.2", "v01.2.0", "v1.2.0-alpha.1", "v1.2.0-beta.0", "v1.2.0-beta"]:
            self.assertIsNone(key(bad), bad)

    def test_internal_build_goes_up(self):
        self.assertIsNone(check("v1.2.0-beta.4", True, TAGS, ARTIFACTS))
        self.assertIsNone(check("v1.2.0-rc.1", True, TAGS, ARTIFACTS))
        self.assertIsNone(check("v1.4.0-beta.1", True, TAGS, ARTIFACTS))
        # Reused, at or below an earlier one, or a release's version.
        for version in ["v1.2.0-beta.3", "v1.2.0-beta.2", "v1.2.0-beta.1", "v1.3.0-beta.9",
                        "v1.2.0", "v1.1.0-rc.1", "v1.0.0-beta.5", "v0.0.0", "nonsense"]:
            self.assertIsNotNone(check(version, True, TAGS, ARTIFACTS), version)

    def test_release_never_reuses_an_internal_version(self):
        self.assertIsNone(check("v1.2.0-beta.4", False, TAGS, ARTIFACTS))
        self.assertIsNone(check("v1.2.0", False, TAGS, ARTIFACTS))
        self.assertIn("internal build", check("v1.2.0-beta.3", False, TAGS, ARTIFACTS))

    def test_public_prerelease_is_above_consumed_internal_versions(self):
        for version in ["v1.2.0-beta.1", "v1.2.0-beta.2", "v1.2.0-beta.3"]:
            self.assertIsNotNone(check(version, False, [], ARTIFACTS), version)
        self.assertIsNone(check("v1.2.0-rc.1", False, [], ARTIFACTS))
        self.assertIsNotNone(check("v1.3.0-beta.99", False, [], ARTIFACTS))
        self.assertIsNone(check("v1.2.0", False, [], ARTIFACTS))

    def test_workflow_uses_the_check(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
        self.assertIn('python3 tests/release_versions.py "$VERSION" "$INTERNAL"', workflow)
        self.assertIn("name: ssc-internal-${{ env.VERSION }}", workflow)
        # No tag, draft or release for an internal build.
        self.assertIn("if: env.INTERNAL != 'true' && (github.ref_type == 'tag'", workflow)
        # Inputs reach the shell only through the environment, never pasted
        # into a script.
        self.assertIn("INTERNAL_INPUT: ${{ inputs.internal_version }}", workflow)
        script = False
        for line in workflow.splitlines():
            if line.strip().startswith("run: |"):
                script, indent = True, len(line) - len(line.lstrip())
            elif script and line.strip() and len(line) - len(line.lstrip()) <= indent:
                script = False
            if script:
                self.assertNotIn("${{ inputs.", line)

if __name__ == "__main__":
    unittest.main()
