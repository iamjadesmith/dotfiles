import os
import pathlib
import stat
import subprocess
import sys
import tempfile
import unittest

import nix_build_retry as retry

SCRIPT = pathlib.Path(retry.__file__)


def start(ident, kind):
    return {"action": "start", "id": ident, "type": kind, "level": 4}


def progress(ident, done):
    return {"action": "result", "id": ident, "type": 105, "fields": [done, 0, 0, 0]}


class MonitorTest(unittest.TestCase):
    def setUp(self):
        self.monitor = retry.Monitor(window=60, min_rate=1000)

    def run_rate(self, rate, seconds=120, begin=0):
        result = False
        for now in range(begin, begin + seconds + 1, 10):
            self.monitor.event(progress(1, now * rate))
            result = self.monitor.slow(now)
        return result

    def test_trickle_is_slow(self):
        self.monitor.event(start(1, retry.ACT_FILE_TRANSFER))
        self.assertTrue(self.run_rate(10))

    def test_healthy_download_is_not_slow(self):
        self.monitor.event(start(1, retry.ACT_FILE_TRANSFER))
        self.assertFalse(self.run_rate(5000))

    def test_waits_for_a_full_window(self):
        self.monitor.event(start(1, retry.ACT_FILE_TRANSFER))
        self.assertFalse(self.run_rate(10, seconds=50))

    def test_running_build_is_never_interrupted(self):
        self.monitor.event(start(1, retry.ACT_FILE_TRANSFER))
        self.monitor.event(start(2, retry.ACT_BUILD))
        self.assertFalse(self.run_rate(10))
        self.monitor.event({"action": "stop", "id": 2})
        self.assertFalse(self.monitor.slow(121))
        self.assertTrue(self.run_rate(10, begin=130))

    def test_slows_after_a_fast_start(self):
        self.monitor.event(start(1, retry.ACT_FILE_TRANSFER))
        self.assertFalse(self.run_rate(5000))
        for now in range(130, 200, 10):
            slow = self.monitor.slow(now)
        self.assertTrue(slow)

    def test_evaluation_without_downloads_is_not_slow(self):
        for now in range(0, 300, 10):
            self.assertFalse(self.monitor.slow(now))


class CommandTest(unittest.TestCase):
    """Runs the script against a fake `nix` that counts its runs."""

    def run_fake(self, body, **env):
        with tempfile.TemporaryDirectory() as folder:
            nix = pathlib.Path(folder, "nix")
            nix.write_text(
                f"#!{sys.executable}\nimport pathlib, sys, time\n"
                f"log = pathlib.Path({folder!r}, 'runs')\n"
                "log.open('a').write('x')\nrun = len(log.read_text())\n"
                "def emit(text): print('@nix ' + text, file=sys.stderr, flush=True)\n"
                + body
            )
            nix.chmod(nix.stat().st_mode | stat.S_IXUSR)
            result = subprocess.run(
                [sys.executable, str(SCRIPT), "x"],
                env={
                    **os.environ,
                    "PATH": folder,
                    "NIX_RETRY_WINDOW": "0.4",
                    "NIX_RETRY_ATTEMPTS": "3",
                    **env,
                },
                capture_output=True,
                text=True,
                timeout=30,
            )
            return result, len(pathlib.Path(folder, "runs").read_text())

    STALL = "emit('{\"action\":\"start\",\"id\":1,\"type\":101,\"level\":4}')\n"

    def test_restarts_a_stalled_download_then_succeeds(self):
        result, runs = self.run_fake(
            self.STALL + "if run == 1: time.sleep(20)\nprint('/nix/store/done')\n"
        )
        self.assertEqual((result.returncode, runs), (0, 2))
        self.assertEqual(result.stdout, "/nix/store/done\n")
        self.assertIn("restarting (attempt 2 of 3)", result.stderr)

    def test_build_failure_is_returned_without_retrying(self):
        result, runs = self.run_fake(
            "emit('{\"action\":\"msg\",\"level\":0,\"msg\":\"error: broken\"}')\n"
            "sys.exit(1)\n"
        )
        self.assertEqual((result.returncode, runs), (1, 1))
        self.assertIn("error: broken", result.stderr)

    def test_last_attempt_is_left_alone(self):
        result, runs = self.run_fake(
            self.STALL + "time.sleep(20 if run < 3 else 2)\n"
        )
        self.assertEqual((result.returncode, runs), (0, 3))


if __name__ == "__main__":
    unittest.main()
