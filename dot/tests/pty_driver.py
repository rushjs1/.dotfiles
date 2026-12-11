#!/usr/bin/env python3
"""Minimal PTY driver for interactive dot CLI tests.

Usage: pty_driver.py [--eof-after TRIGGER] [--expect-rc N] [--env K=V ...]
                     [--reply TRIGGER=RESPONSE ...] -- CMD [ARGS...]
"""
import argparse, os, pty, select, subprocess, sys, time

if '--' not in sys.argv:
    raise SystemExit('Missing -- CMD')
split = sys.argv.index('--')
cmd = sys.argv[split + 1:]
parser = argparse.ArgumentParser()
parser.add_argument('--env', action='append', default=[])
parser.add_argument('--reply', action='append', default=[])
parser.add_argument('--eof-after')
parser.add_argument('--expect-rc', type=int, default=0)
opts = parser.parse_args(sys.argv[1:split])
env = dict(os.environ, **dict(kv.split('=', 1) for kv in opts.env))
replies = [tuple(part.encode() for part in r.split('=', 1)) for r in opts.reply]
eof_after = opts.eof_after.encode() if opts.eof_after is not None else None
expect_rc = opts.expect_rc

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
