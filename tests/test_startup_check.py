"""Acceptance cases for distinguishing startup from resized status output."""
import sandbox  # noqa: F401
import unittest
from startup_check import resized_status_is_compact


class ResizeCheckTests(unittest.TestCase):
    def test_multiple_mounts_in_the_initial_full_overview_are_allowed(self):
        raw = '  logo Kernel: Darwin\nDisk (/): system\nDisk (/Volumes/a): extra\n'
        self.assertTrue(resized_status_is_compact(raw + 'Kernel: Darwin\nMemory: 1 GiB\n'))

    def test_a_full_overview_after_resize_is_rejected(self):
        raw = ' logo Kernel: Darwin\nDisk (/): system\nKernel: Darwin\nDisk (/): system\n'
        self.assertFalse(resized_status_is_compact(raw))

    def test_a_small_logo_beside_the_compact_overview_after_resize_is_allowed(self):
        # #109 (2026-12-09): the compact layout keeps its small logo where it fits.
        raw = ' logo Kernel: Darwin\nDisk (/): system\n logo Kernel: Darwin\nMemory: 1 GiB\n'
        self.assertTrue(resized_status_is_compact(raw))

    def test_missing_or_duplicate_overviews_and_an_initial_compact_layout_are_rejected(self):
        for raw in ('Kernel: Darwin\n', 'Kernel: Darwin\nKernel: Darwin\n',
                    'logo Kernel: Darwin\nDisk (/): system\nKernel: Darwin\nKernel: Darwin\n'):
            with self.subTest(raw=raw):
                self.assertFalse(resized_status_is_compact(raw))
