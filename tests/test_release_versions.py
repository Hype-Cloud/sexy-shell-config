"""Versions of releases and internal builds (#108): tests/release_versions.py."""

import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401  What tests may change: see tests/sandbox.py.
from release_versions import check, key, check_reservations, plan_build  # noqa: E402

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

    def test_reservations_survive_artifact_deletion_and_pin_source(self):
        source = 'a' * 40
        ledger = {'v1.2.0-beta.1': source}
        self.assertIsNone(check_reservations('v1.2.0-beta.1', True, ledger, source))
        self.assertIsNotNone(check_reservations('v1.2.0-beta.1', True, ledger, 'b' * 40))
        self.assertIsNotNone(check_reservations('v1.2.0-beta.2', True, ledger, source))
        self.assertIsNotNone(check_reservations('v1.2.0-beta.1', False, ledger, source))
        self.assertIsNone(check_reservations('v1.2.0-beta.2', False, ledger, source))
        self.assertIsNotNone(check_reservations('v1.2.0-beta.1', True, [], source))
        self.assertIsNotNone(check_reservations('v1.2.0-beta.1', True, {'v1.2.0-beta.1': 'main'}, source))
        ledger['v1.2.0-beta.3'] = source
        self.assertIsNotNone(check_reservations('v1.2.0-beta.2', False, ledger, source))
        self.assertIsNotNone(check_reservations('v1.2.0-beta.1', True, ledger, source))

    def test_reservation_commit_plans_only_its_exact_parent(self):
        source, head = 'a' * 40, 'b' * 40
        ledger = {'v1.2.0-beta.1': source}
        self.assertEqual(plan_build('', '', '', 'branch', head, source, ledger),
                         {'version': 'v1.2.0-beta.1', 'internal': 'true', 'source': source})
        self.assertEqual(plan_build('', '', '', 'branch', head, 'c' * 40, ledger)['version'], 'v0.0.0')
        self.assertEqual(plan_build('v1.2.0', '', '', 'tag', head, source, ledger)['internal'], 'false')
        for args in [('v1.2.0', 'v1.2.0-beta.1', source), ('', 'v1.2.0-beta.1', head), ('', '', source)]:
            with self.assertRaises(ValueError):
                plan_build(*args, 'tag', head, source, ledger)
        with self.assertRaises(ValueError):
            plan_build('', '', '', 'branch', head, source, {**ledger, 'v1.2.0-beta.2': source})

    def test_only_an_internal_build_skips_waiting_for_macos(self):
        # Maintainer, 2026-12-13 (v1.2): an internal prebuild does not wait
        # for the macOS jobs, which still run apart; a public release needs them.
        release = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
        self.assertIn("macos: ${{ needs.plan.outputs.internal == 'true' && 'without' || 'with' }}", release)
        self.assertIn("  checks-macos:\n", release)
        self.assertIn("    if: needs.plan.outputs.internal == 'true'\n", release)
        self.assertIn("      macos: only\n", release)
        self.assertIn("  release:\n    needs: [plan, checks]\n", release)
        ci = (ROOT / ".github/workflows/ci.yml").read_text(encoding="utf-8")
        self.assertIn("        type: string\n        default: with\n", ci)
        self.assertIn("  macos:\n    if: inputs.macos != 'without'\n", ci)
        self.assertEqual(ci.count("    if: inputs.macos != 'only'\n"), 2)

    def test_workflow_uses_the_check(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
        self.assertIn('python3 tests/release_versions.py "$VERSION" "$INTERNAL"', workflow)
        self.assertIn("name: ssc-internal-${{ env.VERSION }}", workflow)
        self.assertIn('group: ssc-release-versions', workflow)
        self.assertIn('cancel-in-progress: false', workflow)
        self.assertIn('reservations.json "$(git rev-parse HEAD)"', workflow)
        self.assertIn('SOURCE_INPUT: ${{ inputs.internal_source }}', workflow)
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
