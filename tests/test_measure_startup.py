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

    def test_reload_drain_has_a_deadline_for_continuous_output(self):
        with patch.object(measure_startup.select, 'select', return_value=([7], [], [])), \
             patch.object(measure_startup.os, 'read', return_value=b'noise'), \
             patch.object(measure_startup.time, 'perf_counter', side_effect=[0, 1, 2]):
            with self.assertRaisesRegex(RuntimeError, 'did not settle'):
                measure_startup.drain(7)

    def test_reload_drain_rejects_a_closed_shell(self):
        with patch.object(measure_startup.select, 'select', return_value=([7], [], [])), \
             patch.object(measure_startup.os, 'read', return_value=b''):
            with self.assertRaisesRegex(RuntimeError, 'shell closed'):
                measure_startup.drain(7)

    def test_stop_reads_the_terminal_until_the_shell_ends(self):
        # macOS: an exiting shell waits for its unread output to drain (#72).
        with patch.object(measure_startup.os, 'killpg'), patch.object(measure_startup.os, 'kill'), \
             patch.object(measure_startup.os, 'waitpid', side_effect=[(0, 0), (0, 0), (5, 9)]), \
             patch.object(measure_startup.select, 'select', return_value=([7], [], [])), \
             patch.object(measure_startup.os, 'read', return_value=b'output') as read, \
             patch.object(measure_startup.os, 'close') as close:
            measure_startup.stop(5, 7)
        self.assertEqual(read.call_count, 2)
        close.assert_called_once_with(7)

    def test_reload_does_not_accept_old_startup_marker(self):
        with patch.object(measure_startup.os, 'write') as write, \
             patch.object(measure_startup.select, 'select', return_value=([7], [], [])), \
             patch.object(measure_startup.os, 'read', side_effect=[measure_startup.READY, b'__SSC_42_RELOADED']), \
             patch.object(measure_startup.time, 'perf_counter', side_effect=[1, 1, 2, 2, 2.1]):
            value = measure_startup.wait_ready(7, 'zsh', 0, then=b'reload\r', marker=b'__SSC_42_RELOADED')
            self.assertEqual(value, 2100)
            self.assertIn(b'echo __SSC_$((6*7))_RELOADED\r', [call.args[1] for call in write.call_args_list])
