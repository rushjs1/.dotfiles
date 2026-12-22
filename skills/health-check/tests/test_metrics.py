from pathlib import Path
import sys
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))

from metrics import HZ, Process, Sampler, Snapshot, top_processes
from monitor import notifier


class MetricsTest(unittest.TestCase):
    def test_per_core_cpu_and_graphics_shares(self):
        client = ('card', '1')
        a = Snapshot(1, {7: Process(42, 'app', 0, 100)}, {client: (7, 1)})
        b = Snapshot(3, {7: Process(42, 'app', 3 * HZ, 200)}, {client: (7, 500000001)})
        row, = top_processes(a, b)
        self.assertEqual((row.cpu_pct, row.gpu_gfx_pct), (150, 25))

    def test_reused_pid_transferred_client_and_reset(self):
        client = ('card', '2')
        procs = {7: Process(42, 'app', 12, 100)}
        after = Snapshot(3, procs, {client: (7, 1000000)})
        for owner, counter in [(9, 0), (7, 2000000)]:
            before = Snapshot(2, procs, {client: (owner, counter)})
            row, = top_processes(before, after)
            self.assertIsNone(row.gpu_gfx_pct)
        reused = Snapshot(2, {7: Process(32, 'other', 2, 100)}, {client: (7, 0)})
        row, = top_processes(reused, after)
        self.assertIsNone(row.gpu_gfx_pct)
        self.assertIsNone(row.cpu_pct)

    def test_cpu_interval_excludes_idle_and_wait(self):
        with patch('metrics.cpu_times', side_effect=[[0] * 8, [10, 0, 10, 70, 10, 0, 0, 0], [0] * 8]):
            sampler = Sampler()
            result = sampler.read()
            self.assertEqual((result['cpu_pct'], result['iowait_pct']), (20, 10))
            self.assertIsNone(sampler.read()['cpu_pct'])

    def test_high_load_silent_and_warnings_rate_limited(self):
        with patch('monitor.shutil.which', return_value='notify-send'), patch('monitor.subprocess.run') as send:
            alert = notifier(True)
            for name in ('cpu_pct', 'gpu_pct', 'ram_pct'):
                alert(name)
            send.assert_not_called()
            alert('cpu_c')
            alert('cpu_c')
            send.assert_called_once()
            alert('oom')
            self.assertEqual(send.call_count, 2)
            notifier(False)('cpu_c')
            self.assertEqual(send.call_count, 2)
