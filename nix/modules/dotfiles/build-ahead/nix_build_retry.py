"""Run `nix build`, restarting it when its downloads slow to a crawl.

Nix only gives up on a download that stops completely, so a connection that
trickles can hold a build for hours. This follows Nix's internal-json log and
restarts the build when nothing is compiling and downloads stay below a minimum
speed. Finished paths stay in the store, so a restart only repeats the slow
files. The last attempt is never interrupted.

Usage: nix-build-retry <nix build arguments>
"""

import json
import os
import queue
import signal
import subprocess
import sys
import threading
import time
from collections import deque

# Activity and result numbers from Nix's logging.hh.
ACT_COPY_PATH = 100
ACT_FILE_TRANSFER = 101
ACT_BUILD = 105
RES_PROGRESS = 105
RES_BUILD_LOG_LINE = 101


class Monitor:
    """Tracks running builds and download progress from Nix log events."""

    def __init__(self, window, min_rate):
        self.window = window
        self.min_rate = min_rate
        self.activities = {}
        self.done = {}
        self.total = 0
        self.samples = deque()

    def event(self, event):
        action = event.get("action")
        ident = event.get("id")
        if action == "start":
            self.activities[ident] = event.get("type")
        elif action == "stop":
            self.activities.pop(ident, None)
            self.done.pop(ident, None)
        elif action == "result" and event.get("type") == RES_PROGRESS:
            if self.activities.get(ident) in (ACT_COPY_PATH, ACT_FILE_TRANSFER):
                done = event["fields"][0]
                self.total += max(0, done - self.done.get(ident, 0))
                self.done[ident] = done

    def slow(self, now):
        """True once downloads alone have been too slow for a full window."""
        kinds = set(self.activities.values())
        transferring = ACT_FILE_TRANSFER in kinds
        if ACT_BUILD in kinds or not transferring:
            self.samples.clear()
            return False
        self.samples.append((now, self.total))
        while len(self.samples) > 1 and now - self.samples[1][0] >= self.window:
            self.samples.popleft()
        start, total = self.samples[0]
        if now - start < self.window:
            return False
        return (self.total - total) / (now - start) < self.min_rate


def show(event):
    """Print what a person or the journal needs, without progress noise."""
    action = event.get("action")
    text = None
    if action == "msg" and event.get("level", 0) <= 3:
        text = event.get("msg")
    elif action == "start" and event.get("level", 9) <= 3:
        text = event.get("text")
    elif action == "result" and event.get("type") == RES_BUILD_LOG_LINE:
        text = event["fields"][0]
    if text:
        print(text, file=sys.stderr, flush=True)


def read_lines(stream, lines):
    for line in stream:
        lines.put(line)
    lines.put(None)


def attempt(command, monitor, poll):
    """Run one build. Returns its exit status, or None if it was too slow."""
    process = subprocess.Popen(
        command, stderr=subprocess.PIPE, text=True, errors="replace"
    )
    lines = queue.Queue()
    threading.Thread(
        target=read_lines, args=(process.stderr, lines), daemon=True
    ).start()
    check = time.monotonic() + poll
    try:
        while True:
            try:
                line = lines.get(timeout=max(0, check - time.monotonic()))
            except queue.Empty:
                line = ""
            if line is None:
                return process.wait()
            if line.startswith("@nix "):
                event = json.loads(line[5:])
                show(event)
                if monitor:
                    monitor.event(event)
            elif line:
                sys.stderr.write(line)
            if time.monotonic() >= check:
                check = time.monotonic() + poll
                if monitor and monitor.slow(time.monotonic()):
                    return None
    finally:
        if process.poll() is None:
            process.send_signal(signal.SIGINT)
            try:
                process.wait(30)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


def main(arguments):
    if not arguments:
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    attempts = int(os.environ.get("NIX_RETRY_ATTEMPTS", 5))
    window = float(os.environ.get("NIX_RETRY_WINDOW", 120))
    min_rate = float(os.environ.get("NIX_RETRY_MIN_KIB", 1024)) * 1024
    command = ["nix", "build", "--log-format", "internal-json", *arguments]
    for number in range(1, attempts + 1):
        last = number == attempts
        monitor = None if last else Monitor(window, min_rate)
        status = attempt(command, monitor, min(5, window / 4))
        if status is not None:
            return status if status >= 0 else 128 - status
        print(
            f"nix-build-retry: downloads below {min_rate / 1024:.0f} KiB/s for "
            f"{window:.0f} s, restarting (attempt {number + 1} of {attempts})",
            file=sys.stderr,
            flush=True,
        )


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        sys.exit(main(sys.argv[1:]))
    except KeyboardInterrupt:
        sys.exit(130)
