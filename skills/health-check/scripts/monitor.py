#!/usr/bin/env python3

from contextlib import closing
import os
import select
import shutil
import signal
import subprocess
import sys
import time

import history
from incidents import INTERVAL, Recorder, settings
from metrics import Sampler, process_snapshot, top_processes


KERNEL_PATTERN = r"(?i)oom-kill:|out of memory: killed process|amdgpu.*GPU reset (begin|failed|succeeded)"
ALERTS = {
    "cpu_c": "Sustained high CPU temperature",
    "gpu_c": "Sustained high GPU temperature",
    "memory_pressure": "Applications are waiting for memory",
    "io_pressure": "Applications are waiting for disk I/O",
    "oom": "Linux ran out of memory",
    "gpu_reset": "The graphics driver reported a GPU reset",
}


def notifier(enabled):
    command = shutil.which("notify-send") if enabled else None
    last_alert = {}

    def alert(kind):
        now = time.monotonic()
        if not command or kind not in ALERTS or now - last_alert.get(kind, -600) < 600:
            return
        last_alert[kind] = now
        try:
            subprocess.run([command, "--app-name=Health check", ALERTS[kind],
                            "Incident recorded in local health history."], timeout=2, check=True)
        except (OSError, subprocess.SubprocessError) as exc:
            print(f"Desktop notification unavailable: {exc}", file=sys.stderr)

    return alert


def watch_kernel():
    return subprocess.Popen(
        ["journalctl", "-k", "--follow", "--lines=0", "--no-pager",
         "--output=cat", "--grep", KERNEL_PATTERN],
        stdout=subprocess.PIPE, bufsize=0,
    )


def run(db):
    rules, notifications = settings()
    recorder = Recorder(db, rules, notifier(notifications))
    sampler = Sampler()
    running = True

    def stop(*_):
        nonlocal running
        running = False

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    deadline = time.monotonic() + INTERVAL
    journal = None
    retry_at = 0
    previous = None
    try:
        while running:
            if journal is None and time.monotonic() >= retry_at:
                try:
                    journal = watch_kernel()
                    pending = b""
                except OSError:
                    print("Kernel journal unavailable, retrying in one minute", file=sys.stderr)
                    retry_at = time.monotonic() + 60
            ready, _, _ = select.select([journal.stdout] if journal else [], [], [],
                                        max(0, deadline - time.monotonic()))
            if not running:
                break
            if ready:
                data = os.read(journal.stdout.fileno(), 65536)
                if data:
                    *lines, pending = (pending + data).split(b"\n")
                    for line in lines:
                        kind = "gpu_reset" if b"gpu reset" in line.lower() else "oom"
                        recorder.kernel_event(kind, int(time.time()))
                else:
                    journal.stdout.close()
                    journal.wait()
                    journal = None
                    print("Kernel journal stopped, retrying in one minute", file=sys.stderr)
                    retry_at = time.monotonic() + 60
            if time.monotonic() < deadline:
                continue
            now = int(time.time())
            recorder.sample(now, sampler.read())
            due = recorder.profile_due(now)
            if previous is not None or due:
                snapshot = process_snapshot()
                if previous is not None and 0 < now - profile_start <= 2 * INTERVAL:
                    rows = top_processes(previous, snapshot)
                    with db:
                        db.executemany("INSERT OR REPLACE INTO processes VALUES (?,?,?,?,?,?)",
                                       ((now, *row) for row in rows))
                previous = snapshot if due else None
                profile_start = now
            deadline += INTERVAL
            if time.monotonic() >= deadline:
                deadline = time.monotonic() + INTERVAL
    finally:
        if journal is not None:
            journal.terminate()
            journal.stdout.close()
            journal.wait()
        recorder.close()


if __name__ == "__main__":
    os.umask(0o077)
    with closing(history.connect()) as connection:
        run(connection)
