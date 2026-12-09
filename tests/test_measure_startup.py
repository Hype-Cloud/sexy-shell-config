"""A timeout must not become an apparently faster successful benchmark."""
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parent))
import sandbox  # noqa: E402,F401
import measure_startup


class StartupMeasurementTests(unittest.TestCase):
    def test_partial_timeout_fails_instead_of_discarding_the_sample(self):
        with patch.object(measure_startup, 'once', side_effect=[100.0, None, 50.0]):
            with self.assertRaisesRegex(RuntimeError, 'sample 2/3'):
                measure_startup.sample('zsh', 3)

    def test_successful_samples_preserve_the_tail(self):
        with patch.object(measure_startup, 'once', side_effect=[100.0, 900.0, 50.0]):
            self.assertEqual(measure_startup.sample('zsh', 3), [100.0, 900.0, 50.0])
