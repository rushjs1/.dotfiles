from collections import deque
from dataclasses import dataclass
import math
import os
from pathlib import Path
import time
import tomllib

import history


@dataclass(frozen=True)
class Rule:
    threshold: float
    seconds: int


DEFAULTS = {
    "cpu_pct": Rule(90, 30),
    "gpu_pct": Rule(95, 30),
    "cpu_c": Rule(85, 30),
    "gpu_c": Rule(85, 30),
    "ram_pct": Rule(90, 60),
    "memory_pressure": Rule(10, 15),
    "io_pressure": Rule(10, 15),
}
INTERVAL = 5
LOOKBACK = 120


def settings():
    root = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config")
    path = root / "health-check" / "telemetry.toml"
    config = tomllib.loads(path.read_text()) if path.exists() else {}
    alerts = config.pop("notifications", True)
    if type(alerts) is not bool:
        raise ValueError("notifications must be true or false")
    rules = DEFAULTS.copy()
    for name, overrides in config.items():
        if name not in DEFAULTS or not isinstance(overrides, dict) or overrides.keys() - {"threshold", "seconds"}:
            raise ValueError(f"Unknown telemetry setting in {name}")
        threshold = overrides.get("threshold", rules[name].threshold)
        seconds = overrides.get("seconds", rules[name].seconds)
        limit = 150 if name.endswith("_c") else 100
        if type(threshold) not in (float, int) or not 0 < threshold <= limit:
            raise ValueError(f"Invalid threshold for {name}")
        if type(seconds) is not int or not INTERVAL <= seconds <= 3600:
            raise ValueError(f"Invalid duration for {name}")
        rules[name] = Rule(threshold, seconds)
    return rules, alerts


@dataclass
class Episode:
    start: int
    last: int
    peak: float | None
    id: int | None = None


class Recorder:
    def __init__(self, db, rules, alert):
        self.db = db
        self.rules = rules
        self.alert = alert
        self.episodes = {}
        window = LOOKBACK + max(rule.seconds for rule in rules.values())
        self.pending_detail = deque(maxlen=2 + math.ceil(window / INTERVAL))
        self.minute = []
        self.last = None
        self.day = None
        self.next_profile = 0
        with db:
            db.execute("UPDATE incidents SET ended=last_seen, outcome='interrupted' WHERE ended IS NULL")

    def _begin(self, kind, now):
        event = self.episodes[kind]
        rule = self.rules.get(kind)
        with self.db:
            event.id = self.db.execute(
                """INSERT INTO incidents(kind, started, detected, last_seen, threshold, peak)
                   VALUES (?, ?, ?, ?, ?, ?)""",
                (kind, event.start, now, now, rule.threshold if rule else None, event.peak)
            ).lastrowid
            history.drain_detail(self.db, self.pending_detail, event.start - LOOKBACK)
        self.next_profile = 0
        self.alert(kind)

    def kernel_event(self, kind, now):
        self._check_gap(now)
        if kind in self.episodes:
            self.episodes[kind].last = now
        else:
            self.episodes[kind] = Episode(now, now, None)
            self._begin(kind, now)

    def _update(self, event, outcome=None):
        if event.id is None:
            return
        ended = max(event.last, self.last or 0) if outcome else None
        self.db.execute(
            "UPDATE incidents SET last_seen=?, ended=?, peak=?, outcome=? WHERE id=?",
            (event.last, ended, event.peak, outcome, event.id))
        history.drain_detail(self.db, self.pending_detail, event.start - LOOKBACK)

    def _finish(self, kind, outcome):
        with self.db:
            self._update(self.episodes.pop(kind), outcome)

    def _flush(self, outcome=None):
        with self.db:
            if self.minute:
                history.merge_rollups(self.db, self.minute)
            for event in self.episodes.values():
                self._update(event, outcome)
        self.minute.clear()

    def close(self, outcome="stopped"):
        self._flush(outcome)
        self.episodes.clear()
        self.pending_detail.clear()
        self.last = None

    def _check_gap(self, now):
        if self.last is not None and not 0 <= now - self.last <= 2 * INTERVAL:
            self.close("gap")

    def sample(self, now, values):
        self._check_gap(now)
        if self.minute and self.minute[0][0] // 60 != now // 60:
            self._flush()
        day = time.localtime(now).tm_yday
        if day != self.day:
            with self.db:
                history.expire(self.db, now)
            self.day = day
        self.last = now
        self.minute.append((now, values))
        self.pending_detail.append(self.minute[-1])
        for kind, rule in self.rules.items():
            reading = values[kind]
            if reading is not None and reading > rule.threshold:
                event = self.episodes.get(kind)
                if event is None:
                    self.episodes[kind] = Episode(now, now, reading)
                    continue
                event.last = now
                event.peak = max(event.peak, reading)
                if event.id is None and now - event.start >= rule.seconds:
                    self._begin(kind, now)
            elif kind in self.episodes:
                self._finish(kind, "missing" if reading is None else "recovered")
        for kind in self.episodes.keys() - self.rules.keys():
            if now - self.episodes[kind].last >= 30:
                self._finish(kind, "captured")

    def profile_due(self, now):
        if now >= self.next_profile and any(e.id is not None for e in self.episodes.values()):
            self.next_profile = now + 60
            return True
        return False
