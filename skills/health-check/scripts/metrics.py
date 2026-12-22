from itertools import zip_longest
from operator import attrgetter
import math
import os
from pathlib import Path
import time
from typing import NamedTuple

METRICS = ('cpu_pct', 'iowait_pct', 'load1', 'ram_pct', 'available_mib', 'swap_mib',
           'gpu_pct', 'vram_mib', 'cpu_c', 'gpu_c', 'ssd_c', 'power_w',
           'memory_pressure', 'io_pressure', 'cpu_pressure')
REDISCOVER_SECONDS = 300
TOP_LIMIT = 12
PAGE_MIB = os.sysconf('SC_PAGE_SIZE') / 2**20
HZ = os.sysconf('SC_CLK_TCK')


def _text(path):
    with open(path, errors='replace') as f:
        return f.read()


def read_optional(path):
    try:
        return _text(path).strip()
    except OSError:
        return None


def read_number(path, scale=1):
    try:
        value = float(_text(path)) / scale
        return value if math.isfinite(value) else None
    except (OSError, ValueError):
        return None


def cpu_times():
    # user nice system idle iowait irq softirq steal; guest is already in user/nice.
    try:
        with open('/proc/stat') as f:
            return list(map(int, f.readline().split()[1:9]))
    except (OSError, ValueError):
        return []


def cpu_percentages(before, after):
    delta = [new - old for old, new in zip(before, after)]
    total = sum(delta)
    if len(delta) != 8 or total <= 0 or min(delta) < 0:
        return None, None, None
    busy = total - delta[3] - delta[4]
    return tuple(round(100 * ticks / total, 2) for ticks in (busy, delta[4], delta[7]))


def memory_kib():
    keys = ('MemTotal', 'MemAvailable', 'SwapTotal', 'SwapFree')
    mem = {}
    with open('/proc/meminfo') as f:
        for line in f:
            key, value = line.split(':', 1)
            if key in keys:
                mem[key] = int(value.split()[0])
                if len(mem) == len(keys):
                    break
    return mem


def _amdgpu_device():
    for card in sorted(Path('/sys/class/drm').glob('card[0-9]*')):
        if '-' not in card.name and (card / 'device/driver').resolve().name == 'amdgpu':
            return card / 'device'
    return None


def gpu_busy():
    device = _amdgpu_device()
    return None if device is None else read_number(device / 'gpu_busy_percent')


def _labelled(hwmon, kind, label):
    for label_path in sorted(hwmon.glob(f'{kind}*_label')):
        if read_optional(label_path) != label:
            continue
        stem = label_path.name.removesuffix('_label')
        for suffix in ('_average', '_input') if kind == 'power' else ('_input',):
            if (hwmon / (stem + suffix)).exists():
                return hwmon / (stem + suffix)
    return None


def _discover():
    paths = {'gpu_busy': None, 'vram': None, 'gpu_c': None, 'power': None,
             'cpu_c': None, 'ssd': []}
    device = _amdgpu_device()
    if device is not None:
        for key, filename in (('gpu_busy', 'gpu_busy_percent'), ('vram', 'mem_info_vram_used')):
            if (device / filename).exists():
                paths[key] = device / filename
        for hwmon in (device / 'hwmon').glob('hwmon*'):
            paths['gpu_c'] = paths['gpu_c'] or _labelled(hwmon, 'temp', 'edge')
            paths['power'] = paths['power'] or _labelled(hwmon, 'power', 'PPT')
    for hwmon in sorted(Path('/sys/class/hwmon').glob('hwmon*')):
        name = read_optional(hwmon / 'name')
        if name == 'k10temp' and paths['cpu_c'] is None:
            paths['cpu_c'] = _labelled(hwmon, 'temp', 'Tctl')
        elif name == 'nvme':
            composite = _labelled(hwmon, 'temp', 'Composite')
            if composite is not None:
                paths['ssd'].append(composite)
    return paths


class Sampler:
    def __init__(self):
        self._rediscover_at = 0
        self._cpu = cpu_times()

    def _sysfs(self, key, scale=1):
        path = self._paths[key]
        value = None if path is None else read_number(path, scale)
        if path is not None and value is None:
            self._rediscover_at = 0
        return value

    def read(self):
        if time.monotonic() >= self._rediscover_at:
            self._paths = _discover()
            self._rediscover_at = time.monotonic() + REDISCOVER_SECONDS
        out = dict.fromkeys(METRICS)
        current = cpu_times()
        out['cpu_pct'], out['iowait_pct'], _ = cpu_percentages(self._cpu, current)
        self._cpu = current
        try:
            out['load1'] = os.getloadavg()[0]
        except OSError:
            pass
        try:
            mem = memory_kib()
            out['ram_pct'] = round(100 * (1 - mem['MemAvailable'] / mem['MemTotal']), 2)
            out['available_mib'] = round(mem['MemAvailable'] / 1024, 1)
            out['swap_mib'] = round((mem['SwapTotal'] - mem['SwapFree']) / 1024, 1)
        except (OSError, KeyError, IndexError, ValueError, ZeroDivisionError):
            pass
        out['gpu_pct'] = self._sysfs('gpu_busy')
        vram = self._sysfs('vram', 2**20)
        out['vram_mib'] = None if vram is None else round(vram, 1)
        out['cpu_c'] = self._sysfs('cpu_c', 1000)
        out['gpu_c'] = self._sysfs('gpu_c', 1000)
        out['power_w'] = self._sysfs('power', 1_000_000)
        ssd = [t for t in (read_number(p, 1000) for p in self._paths['ssd']) if t is not None]
        if len(ssd) < len(self._paths['ssd']):
            self._rediscover_at = 0
        out['ssd_c'] = max(ssd, default=None)
        for resource in ('memory', 'io', 'cpu'):
            try:
                with open(f'/proc/pressure/{resource}') as f:
                    out[f'{resource}_pressure'] = float(f.readline().split()[1].removeprefix('avg10='))
            except (OSError, IndexError, ValueError):
                pass
        return out


def _gpu_clients(pid):
    fd_dir = f'/proc/{pid}/fd'
    try:
        fds = os.listdir(fd_dir)
    except OSError:
        return
    for fd in fds:
        try:
            if not os.readlink(f'{fd_dir}/{fd}').startswith('/dev/dri/'):
                continue
            info = dict(line.split(':', 1) for line in
                        _text(f'/proc/{pid}/fdinfo/{fd}').splitlines() if ':' in line)
            if info.get('drm-driver', '').strip() != 'amdgpu' or 'drm-client-id' not in info:
                continue
            key = (info.get('drm-pdev', '').strip(), info['drm-client-id'].strip())
            # amdgpu omits engines that have never run, so a missing line means 0 ns.
            value, unit = info.get('drm-engine-gfx', '0 ns').split()
            if unit == 'ns':
                yield key, int(value)
        except (OSError, ValueError):
            continue


class Process(NamedTuple):
    start: int
    name: str
    ticks: int
    rss_pages: int


class Snapshot(NamedTuple):
    time: float
    processes: dict[int, Process]
    clients: dict[tuple[str, str], tuple[int, int]]


class Usage(NamedTuple):
    pid: int
    name: str
    cpu_pct: float | None
    rss_mib: float
    gpu_gfx_pct: float | None


def iter_processes():
    me = os.getpid()
    for name in os.listdir('/proc'):
        if not name.isdecimal() or int(name) == me:
            continue
        pid = int(name)
        try:
            stat = _text(f'/proc/{pid}/stat')
            end = stat.rindex(')')
            fields = stat[end + 2:].split()
            yield pid, Process(int(fields[19]), stat[stat.index('(') + 1:end],
                               int(fields[11]) + int(fields[12]), int(fields[21]))
        except (OSError, ValueError, IndexError):
            continue


def process_snapshot():
    procs, clients = {}, {}
    for pid, proc in iter_processes():
        procs[pid] = proc
        for key, ns in _gpu_clients(pid):
            owner, previous = clients.get(key, (pid, ns))
            if (proc.start, pid) < (procs[owner].start, owner):
                owner = pid
            clients[key] = owner, max(ns, previous)
    return Snapshot(time.monotonic(), procs, clients)


def top_processes(before, after):
    elapsed = after.time - before.time
    if elapsed <= 0:
        return []
    gpu_ns = {}
    resets = set()
    for key, (pid, ns) in after.clients.items():
        old = before.clients.get(key)
        if old is None or pid != old[0]:
            continue
        if ns < old[1]:
            resets.add(pid)
        else:
            gpu_ns[pid] = gpu_ns.get(pid, 0) + ns - old[1]
    rows = []
    for pid, proc in after.processes.items():
        old = before.processes.get(pid)
        cpu = gpu = None
        if old is not None and old.start == proc.start:
            if proc.ticks >= old.ticks:
                cpu = round(100 * (proc.ticks - old.ticks) / HZ / elapsed, 2)
            if pid in gpu_ns and pid not in resets:
                gpu = round(100 * gpu_ns[pid] / 1e9 / elapsed, 2)
        rows.append(Usage(pid, proc.name, cpu, round(proc.rss_pages * PAGE_MIB, 1), gpu))
    rankings = [sorted((r for r in rows if key(r)), key=key, reverse=True)
                for key in map(attrgetter, ('cpu_pct', 'rss_mib', 'gpu_gfx_pct'))]
    picked = {}
    for tier in zip_longest(*rankings):
        for row in tier:
            if row is not None:
                picked.setdefault(row.pid, row)
                if len(picked) == TOP_LIMIT:
                    return list(picked.values())
    return list(picked.values())
