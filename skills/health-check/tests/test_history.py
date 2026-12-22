from contextlib import closing
from pathlib import Path
import json
import os
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

SCRIPTS = Path(__file__).resolve().parents[1] / "scripts"
sys.path.insert(0, str(SCRIPTS))

import history
from incidents import DEFAULTS, Recorder, settings


class HistoryTest(unittest.TestCase):
    def setUp(self):
        folder = self.enterContext(TemporaryDirectory())
        self.enterContext(patch.dict(os.environ, XDG_STATE_HOME=folder, XDG_CONFIG_HOME=folder))
        self.file = Path(folder) / "health-check" / "telemetry.sqlite3"
        self.db = self.enterContext(closing(history.connect()))
        self.alerts = []
        self.rec = Recorder(self.db, DEFAULTS, self.alerts.append)

    def row(self, sql):
        return self.db.execute(sql).fetchone()

    def sample(self, at, **values):
        self.rec.sample(at, dict.fromkeys(history.METRICS) | values)

    def test_merge_across_restart_and_ignore_missing(self):
        self.sample(5, cpu_pct=10, gpu_c=50)
        self.sample(10, cpu_pct=30)
        self.rec.close()
        self.rec = Recorder(self.db, DEFAULTS, self.alerts.append)
        self.sample(20, cpu_pct=50)
        self.rec.close()
        for table in ("samples", "daily_summary"):
            self.assertEqual(self.row(f"SELECT readings,cpu_pct,cpu_pct_min,cpu_pct_max,"
                                      f"gpu_c,gpu_c_n,ssd_c FROM {table}"),
                             (3, 30, 10, 50, 50, 1, None))

    def test_short_spikes_and_suspend_do_not_trigger(self):
        for t in [0, 5, 10, 15, 20, 25, 300, 305]:
            self.sample(t, cpu_pct=100)
        self.sample(310, cpu_pct=90)
        self.rec.close()
        self.assertEqual(self.row("SELECT count(*) FROM incidents"), (0,))
        self.assertEqual(self.row("SELECT count(*) FROM incident_samples"), (0,))

    def test_sustained_incident_includes_prior_two_minutes(self):
        for t in range(0, 180, 5):
            self.sample(t, gpu_pct=5)
        for t in range(180, 265, 5):
            self.sample(t, gpu_pct=100 if t == 195 else 97)
        self.sample(265, gpu_pct=5)
        self.assertEqual(self.row("SELECT count(*),kind,started,detected,last_seen,ended,peak,outcome "
                                  "FROM incidents"), (1,"gpu_pct",180,210,260,265,100,"recovered"))
        self.assertEqual(self.row("SELECT min(ts),max(ts),count(*) FROM incident_samples"),
                         (60, 265, 42))
        self.assertEqual(self.alerts, ["gpu_pct"])

    def test_simultaneous_events_share_details_and_profiles(self):
        due = []
        for t in range(0, 100, 5):
            self.sample(t, memory_pressure=20, io_pressure=30)
            if self.rec.profile_due(t):
                due.append(t)
        self.rec.close()
        self.assertEqual(due, [15, 75])
        self.assertEqual(self.row("SELECT count(*) FROM incident_samples"), (20,))
        self.assertEqual(self.row("SELECT count(*) FROM incidents WHERE outcome='stopped'"), (2,))

    def test_later_detection_can_extend_the_lookback(self):
        for t in range(0, 205, 5):
            self.sample(t, ram_pct=95 if t >= 150 else 40, gpu_pct=99 if t >= 170 else 0)
        self.assertEqual(self.row("SELECT min(ts) FROM incident_samples"), (50,))
        for t in (205, 210):
            self.sample(t, ram_pct=95, gpu_pct=99)
        self.assertEqual(self.alerts, ["gpu_pct", "ram_pct"])
        self.assertEqual(self.row("SELECT min(ts),max(ts),count(*) FROM incident_samples"), (30,210,37))

    def test_kernel_burst_and_recovery_after_crash(self):
        self.sample(5)
        self.rec.kernel_event("oom", 8)
        self.rec.kernel_event("oom", 9)
        for t in range(10, 45, 5):
            self.sample(t)
        self.assertEqual(self.row("SELECT count(*),kind,last_seen,ended FROM incidents"), (1,"oom",9,40))
        self.rec.kernel_event("gpu_reset", 41)
        with closing(history.connect()) as db:
            Recorder(db, DEFAULTS, self.alerts.append)
        self.assertEqual(self.row("SELECT outcome, ended FROM incidents WHERE kind='gpu_reset'"),
                         ("interrupted", 41))

    def test_kernel_event_on_resume_starts_new_capture(self):
        self.sample(0)
        self.sample(5)
        self.rec.kernel_event("gpu_reset", 600)
        self.sample(605)
        self.assertTrue(self.rec.profile_due(605))
        self.rec.close()
        self.assertEqual(self.row("SELECT started,ended FROM incidents"), (600,605))
        self.assertEqual(self.row("SELECT min(ts) FROM incident_samples"), (605,))

    def test_retention_keeps_daily_totals(self):
        self.sample(10)
        self.rec.kernel_event("oom", 11)
        self.rec.close()
        self.db.execute("INSERT INTO processes VALUES(10,1,'sample',10,12,NULL)")
        self.db.execute("INSERT INTO health_checks(ts) VALUES(10)")
        for days, expected in [(31,(0,0,1,1,1,1)), (91,(0,0,0,1,1,1)), (366,(0,0,0,0,0,1))]:
            history.expire(self.db, 86400 * days)
            self.assertEqual(tuple(self.row(f"SELECT count(*) FROM {t}")[0] for t in
                                   ("processes","incident_samples","samples","health_checks",
                                    "incidents","daily_summary")), expected)

    def test_configuration(self):
        path = self.file.with_name("telemetry.toml")
        path.write_text("notifications = false\n[cpu_c]\nthreshold = 82\n")
        rules, alerts = settings()
        self.assertEqual(rules["cpu_c"].threshold, 82)
        self.assertFalse(alerts)
        for config in ("[cpu_c]\nthreshold = -1", "[gpu_pct]\nseconds = 0", "unknown=true"):
            path.write_text(config)
            with self.assertRaises(ValueError):
                settings()

    def test_manual_check_and_private_permissions(self):
        def check(*args):
            output = subprocess.check_output([sys.executable, "-B", SCRIPTS / "collect.py",
                                              "--seconds", "2", *args])
            return json.loads(output)
        self.assertNotIn("recorded", check())
        self.assertEqual(self.row("SELECT count(*) FROM health_checks"), (0,))
        result = check("--record")
        self.assertTrue(result["recorded"])
        self.assertEqual(self.row("SELECT cpu_pct, gpu_pct FROM health_checks"),
                         (result["cpu"]["busy_pct"], result["gpu"]["busy_pct"]))
        self.assertEqual(self.file.stat().st_mode & 0o777, 0o600)
        self.assertEqual(self.file.parent.stat().st_mode & 0o777, 0o700)
        self.assertEqual(self.row("PRAGMA integrity_check"), ("ok",))


if __name__ == "__main__":
    unittest.main()
