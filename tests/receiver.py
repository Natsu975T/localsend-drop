#!/usr/bin/env python3
"""Run the official localsend-cli as a test receiver inside a pseudo-terminal.

  receiver.py DEST_DIR [--answer y|n|none] [--alias NAME]

It answers every incoming request with the given key ("none" leaves it pending)
and mirrors the CLI output to stdout. Used by tests/run_tests.sh.
"""

import argparse
import os
import pty
import re
import select
import signal
import sys
import time

ap = argparse.ArgumentParser()
ap.add_argument("dest")
ap.add_argument("--answer", default="y", choices=["y", "n", "none"])
ap.add_argument("--alias", default="LSDropTestReceiver")
a = ap.parse_args()

os.makedirs(a.dest, exist_ok=True)
env = dict(os.environ, LOCALSEND_ALIAS=a.alias, LOCALSEND_DESTINATION=a.dest, TERM="xterm")
pid, fd = pty.fork()
if pid == 0:
    os.execvpe("localsend-cli", ["localsend-cli"], env)

stop = False
signal.signal(signal.SIGTERM, lambda *_: globals().__setitem__("stop", True))
buf = ""
answered = 0
try:
    while not stop:
        r, _, _ = select.select([fd], [], [], 0.2)
        if not r:
            continue
        try:
            data = os.read(fd, 4096).decode(errors="replace")
        except OSError:
            break
        sys.stdout.write(data)
        sys.stdout.flush()
        buf += data
        # The CLI asks to Accept / Decline / Accept-and-Pair (Y/N/P).
        if a.answer != "none" and re.search(r"\[?Y\]?.{0,40}\[?N\]?", buf[-400:]) and \
                buf.count("Y/N") + buf.lower().count("accept") > answered:
            time.sleep(0.3)
            os.write(fd, a.answer.encode())
            answered = buf.count("Y/N") + buf.lower().count("accept")
finally:
    try:
        os.write(fd, b"\x03")
        time.sleep(0.3)
        os.kill(pid, signal.SIGTERM)
    except OSError:
        pass
    os.waitpid(pid, 0)
