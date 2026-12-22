# Local resource history

The user service records this PC while the user manager runs. It starts at login. Logging out, suspending the PC, or stopping the unit can leave gaps. A gap means there was no observation. The monitor never terminates applications or shuts the PC down.

## Read the history

Set the path once per shell.

```bash
db="${XDG_STATE_HOME:-$HOME/.local/state}/health-check/telemetry.sqlite3"
```

Check coverage and the last ten minutes. Times in the database are Unix seconds, except for the local calendar date in `daily_summary`. Each `samples.ts` marks the beginning of a minute. The current minute stays in memory until the next one starts.

```bash
sqlite3 -readonly -header -column "$db" <<'SQL'
SELECT datetime(min(ts),'unixepoch','localtime') AS first_minute,
       datetime(max(ts),'unixepoch','localtime') AS last_minute,
       sum(readings) AS readings FROM samples;

SELECT datetime(ts,'unixepoch','localtime') AS minute, readings,
       round(cpu_pct,1) AS cpu_avg, cpu_pct_max, gpu_pct_max, cpu_c_max,
       gpu_c_max, available_mib_min, memory_pressure_max, io_pressure_max
FROM samples ORDER BY ts DESC LIMIT 10;
SQL
```

Find incidents in the last day. For a local date range, replace the cutoff with
`unixepoch('2026-12-22 09:00:00','utc')` and add an exclusive upper bound.
Include incidents that began earlier and overlap the window.

```bash
sqlite3 -readonly -header -column "$db" <<'SQL'
SELECT id, kind, datetime(started,'unixepoch','localtime') AS start,
       coalesce(ended,last_seen)-started AS observed_seconds,
       threshold, peak, coalesce(outcome,'open') AS outcome
FROM incidents WHERE coalesce(ended,last_seen) >= unixepoch()-86400
ORDER BY started DESC LIMIT 50;
SQL
```

Inspect the most recent incident. Replace the subquery for `max(id)` with a specific numeric ID to inspect another one.

```bash
sqlite3 -readonly -header -column "$db" <<'SQL'
SELECT datetime(s.ts,'unixepoch','localtime') AS local_time,
       s.cpu_pct, s.gpu_pct, s.cpu_c, s.gpu_c, s.available_mib, s.io_pressure
FROM incidents i JOIN incident_samples s
  ON s.ts BETWEEN i.started-120 AND coalesce(i.ended,i.last_seen)
WHERE i.id=(SELECT max(id) FROM incidents) ORDER BY s.ts;

SELECT datetime(p.ts,'unixepoch','localtime') AS local_time,
       p.name, p.pid, p.cpu_pct, p.rss_mib, p.gpu_gfx_pct
FROM incidents i JOIN processes p
  ON p.ts BETWEEN i.detected AND coalesce(i.ended,unixepoch())
WHERE i.id=(SELECT max(id) FROM incidents) ORDER BY p.ts, p.cpu_pct DESC;
SQL
```

Compare daily summaries and manual checks.

```bash
sqlite3 -readonly -header -column "$db" <<'SQL'
SELECT day, readings, round(cpu_pct,1) AS cpu_avg, round(gpu_pct,1) AS gpu_avg,
       cpu_c_max, gpu_c_max, ssd_c_max, ram_pct_max, swap_mib_max
FROM daily_summary ORDER BY day DESC LIMIT 14;
SELECT datetime(ts,'unixepoch','localtime') AS checked, seconds,
       cpu_pct, gpu_pct, cpu_peak_c, gpu_peak_c, available_gib
FROM health_checks ORDER BY ts DESC LIMIT 10;
SQL
```

## Interpret the numbers

- Every five seconds the monitor reads Linux counters and AMD sensors. CPU percentages cover the previous interval. GPU load and temperatures are snapshots. Spikes between readings can be missed.
- Each metric in `samples` and `daily_summary` has a mean and columns ending in `_min`, `_max`, and `_n` for extremes and valid counts. A full minute normally has 12 readings. Missing values are NULL. Daily means weight each valid reading equally.
- `cpu_pct` excludes idle and I/O wait. `load1` is the one-minute load average. `ram_pct` uses available memory. `vram_mib` covers the GPU's reserved memory. `power_w` is the AMD PPT sensor alone. It cannot measure power at the wall.
- `cpu_c` is the AMD Tctl control reading. `gpu_c` is the GPU edge reading. `ssd_c` is the hottest NVMe composite reading. Temperatures are in degrees Celsius.
- The pressure columns give the Linux PSI **some** average over ten seconds, in percent. They measure time that at least one task waited for the resource.
- The monitor saves two minutes of available readings before the first high reading and records detail until recovery. Each confirmed incident has a start, detection time, peak and outcome. Active incident information can lag by a minute. A service interruption closes an unfinished incident at its last persisted observation when the service restarts.
- The monitor ranks processes over a five-second interval at detection and once per minute during a sustained incident. Overlapping incidents share these rows. Process CPU can exceed 100% across cores. RSS includes shared pages. GPU graphics time measures visible AMD graphics clients only. Shared handles, exited processes and unavailable counters limit attribution. The app responsible for an out-of-memory event may have exited already.
- Kernel out-of-memory kills and AMD GPU resets trigger a 30-second capture. Repeated messages extend that window. The journal follower sees new events only while it runs.
- The monitor expires detailed samples and process names after 30 days, minute summaries after 90 days, and closed incidents and manual checks after 365 days. Daily summaries remain. Expiration runs at startup and once per local day. SQLite can reuse freed pages.
- The private directory has mode 0700. The database has mode 0600. Never publish the database, its WAL files, raw logs, machine identifiers, or process output.

## Configure thresholds

The table shows the default rules. A reading must stay above the threshold for the stated time. Alerts indicate a reason to investigate. They do not establish a hardware limit.

| Setting | Threshold | Seconds | Desktop notification |
| --- | ---: | ---: | --- |
| cpu_pct | 90% | 30 | No |
| gpu_pct | 95% | 30 | No |
| cpu_c | 85°C | 30 | Yes |
| gpu_c | 85°C | 30 | Yes |
| ram_pct | 90% | 60 | No |
| memory_pressure | 10% | 15 | Yes |
| io_pressure | 10% | 15 | Yes |

To override defaults, create `~/.config/health-check/telemetry.toml` under your XDG config directory. For example, this configuration silences desktop notifications and changes the GPU load rule. It leaves incident logging on.

```toml
notifications = false

[gpu_pct]
threshold = 97
seconds = 60
```

Restart the service after changing the file. Durations are integers from 5 through 3600 seconds. The monitor checks each rule every five seconds. It calls `notify-send` when available for sustained heat, memory or I/O pressure, out-of-memory kills and GPU resets. Each type has a ten-minute notification cooldown.

## Manage the service

Run these commands to inspect status and recent errors.

```bash
systemctl --user status health-telemetry.service
journalctl --user -u health-telemetry.service -n 20 --no-pager
```

To enable the service on a new Linux installation with this dotfiles checkout, run the following commands.

```bash
systemctl --user enable --now "$HOME/.dotfiles/skills/health-check/health-telemetry.service"
```

After changing the unit, run `systemctl --user daemon-reload`. After changing the code or configuration, run `systemctl --user restart health-telemetry.service`.

To stop background collection and turn off login startup, run `systemctl --user disable --now health-telemetry.service`. This leaves the history in place. Manual checks with `--record` still append a summary.

Run the tests from this skill's directory with `python3 -B -m unittest discover -s tests -v`. They use temporary databases.
