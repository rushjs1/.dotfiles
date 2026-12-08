#!/usr/bin/env python3
"""Minimal PTY driver for interactive dot CLI tests.

Usage: pty.py [--eof-after TRIGGER] [--expect-rc N] [--env K=V ...]
              [--reply TRIGGER=RESPONSE ...] -- CMD [ARGS...]
"""
import os, pty, select, subprocess, sys, time

env = dict(os.environ)
replies = []
eof_after = None
expect_rc = 0
args = sys.argv[1:]
i = 0
while i < len(args):
    a = args[i]
    if a == '--':
        cmd = args[i + 1:]
        break
    elif a == '--env':
        k, v = args[i + 1].split('=', 1)
        env[k] = v
        i += 2
    elif a == '--reply':
        trig, resp = args[i + 1].split('=', 1)
        replies.append((trig.encode(), resp.encode()))
        i += 2
    elif a == '--eof-after':
        eof_after = args[i + 1].encode()
        i += 2
    elif a == '--expect-rc':
        expect_rc = int(args[i + 1])
        i += 2
    else:
        raise SystemExit(f'Unknown arg: {a}')
else:
    raise SystemExit('Missing -- CMD')

master, slave = pty.openpty()
proc = subprocess.Popen(cmd, stdin=slave, stdout=slave, stderr=slave, env=env, close_fds=True)
os.close(slave)
buf = bytearray()
sent = set()
eof_sent = False
deadline = time.time() + 20

while time.time() < deadline:
    r, _, _ = select.select([master], [], [], 0.1)
    if r:
        try:
            chunk = os.read(master, 4096)
        except OSError:
            break
        if not chunk:
            break
        buf.extend(chunk)
        for idx, (trig, resp) in enumerate(replies):
            if idx not in sent and trig in buf:
                os.write(master, resp + b'\n')
                sent.add(idx)
        if eof_after is not None and not eof_sent and eof_after in buf:
            os.write(master, b'\x04\x04')
            eof_sent = True
    if proc.poll() is not None:
        break

os.close(master)
rc = proc.wait(timeout=5)
sys.stdout.buffer.write(buf)
if rc != expect_rc:
    sys.stderr.write(f'PTY command exited {rc}, expected {expect_rc}\n')
    sys.exit(1)
