from datetime import datetime
import os
from pathlib import Path
import sqlite3
import time

from metrics import METRICS

INSERT_DETAIL = f"INSERT OR IGNORE INTO incident_samples VALUES (:ts, {', '.join(':' + m for m in METRICS)})"
COLUMNS = ", ".join(f"{m} REAL" for m in METRICS)
STATS = ", ".join(
    f"{m} REAL, {m}_min REAL, {m}_max REAL, {m}_n INTEGER" for m in METRICS
)
SCHEMA = f"""
CREATE TABLE IF NOT EXISTS samples (
    ts INTEGER PRIMARY KEY, readings INTEGER NOT NULL, {STATS}
) STRICT;
CREATE TABLE IF NOT EXISTS daily_summary (
    day TEXT PRIMARY KEY, readings INTEGER NOT NULL, {STATS}
) STRICT;
CREATE TABLE IF NOT EXISTS incidents (
    id INTEGER PRIMARY KEY, kind TEXT NOT NULL, started INTEGER NOT NULL,
    detected INTEGER NOT NULL, last_seen INTEGER NOT NULL, ended INTEGER,
    threshold REAL, peak REAL, outcome TEXT
) STRICT;
CREATE INDEX IF NOT EXISTS incidents_started ON incidents(started);
CREATE TABLE IF NOT EXISTS incident_samples (ts INTEGER PRIMARY KEY, {COLUMNS}) STRICT;
CREATE TABLE IF NOT EXISTS processes (
    ts INTEGER, pid INTEGER, name TEXT, cpu_pct REAL, rss_mib REAL, gpu_gfx_pct REAL,
    PRIMARY KEY(ts, pid)
) STRICT, WITHOUT ROWID;
CREATE TABLE IF NOT EXISTS health_checks (
    id INTEGER PRIMARY KEY, ts INTEGER NOT NULL, seconds REAL, cpu_pct REAL,
    cpu_peak_pct REAL, iowait_pct REAL, gpu_pct REAL, gpu_peak_pct REAL,
    cpu_peak_c REAL, gpu_peak_c REAL, ssd_peak_c REAL, ram_pct REAL,
    available_gib REAL, swap_used_gib REAL, swap_in_pages INTEGER, swap_out_pages INTEGER
) STRICT;
CREATE INDEX IF NOT EXISTS checks_ts ON health_checks(ts);
"""


def connect():
    root = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state")
    folder = root / "health-check"
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    if folder.is_symlink() or folder.stat().st_uid != os.getuid():
        raise PermissionError("Expected a private, user-owned telemetry directory")
    folder.chmod(0o700)
    path = folder / "telemetry.sqlite3"
    fd = os.open(path, os.O_CREAT | os.O_RDWR | os.O_NOFOLLOW, 0o600)
    try:
        os.fchmod(fd, 0o600)
    finally:
        os.close(fd)
    db = sqlite3.connect(path, timeout=3)
    db.execute("PRAGMA journal_mode=WAL")
    db.execute("PRAGMA synchronous=NORMAL")
    db.execute("PRAGMA wal_autocheckpoint=128")
    db.executescript(SCHEMA)
    return db


def merge_rollups(db, rows):
    ts = rows[0][0]
    day = time.strftime("%Y-%m-%d", time.localtime(ts))
    groups = [[v[m] for _, v in rows if v[m] is not None] for m in METRICS]
    for table, key, value in (("samples", "ts", ts - ts % 60), ("daily_summary", "day", day)):
        previous = db.execute(f"SELECT * FROM {table} WHERE {key}=?", (value,)).fetchone()
        row = [value, len(rows) + (previous[1] if previous else 0)]
        for i, values in enumerate(groups):
            offset = 2 + 4 * i
            avg, low, high, count = previous[offset:offset + 4] if previous else (None, None, None, 0)
            if values:
                n = count + len(values)
                avg = ((avg or 0) * count + sum(values)) / n
                low = min(values) if low is None else min(low, min(values))
                high = max(values) if high is None else max(high, max(values))
                count = n
            row.extend((avg, low, high, count))
        db.execute(f"INSERT OR REPLACE INTO {table} VALUES ({','.join('?' for _ in row)})", row)


def drain_detail(db, pending, since):
    while pending and pending[-1][0] >= since:
        ts, values = pending.pop()
        db.execute(INSERT_DETAIL, {"ts": ts, **values})


def expire(db, now):
    for table, days in (("samples", 90), ("processes", 30), ("incident_samples", 30),
                        ("health_checks", 365)):
        db.execute(f"DELETE FROM {table} WHERE ts < ?", (now - days * 86400,))
    db.execute("DELETE FROM incidents WHERE started < ? AND ended IS NOT NULL",
               (now - 365 * 86400,))


def save_check(db, report):
    cpu, ram = report["cpu"], report["memory"]
    swap = report["swap_pages_during_sample"]
    gpu = report["gpu"]

    def peak(chip, label):
        return max((s["max"] for s in report["sensors"]
                    if s["chip"] == chip and s["label"] == label and s["unit"] == "C"),
                   default=None)

    db.execute(
        "INSERT INTO health_checks VALUES (NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        (int(datetime.fromisoformat(report["sample_ended_at"]).timestamp()), report["sample_seconds"],
         cpu["busy_pct"], max(cpu["busy_pct_samples"], default=None), cpu["iowait_pct"],
         gpu["busy_pct"], gpu["peak_pct"], peak("k10temp", "Tctl"), peak("amdgpu", "edge"),
         peak("nvme", "Composite"), ram["used_pct"], ram["available_gib"], ram["swap_used_gib"],
         swap["pswpin"], swap["pswpout"]),
    )
