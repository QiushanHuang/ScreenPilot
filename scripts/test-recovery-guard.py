#!/usr/bin/env python3
"""Exercise the actual guard using temporary lease files and an inert helper."""

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time
import unittest

GUARD = Path(sys.argv.pop(1) if len(sys.argv) > 1 else ".build/release/ConnectionGuard").resolve()


class RecoveryGuardTests(unittest.TestCase):
    def setUp(self):
        self.scratch = tempfile.TemporaryDirectory()
        self.addCleanup(self.scratch.cleanup)
        self.root = Path(self.scratch.name)
        self.lease = self.root / "lease.json"
        self.lease.write_text(json.dumps({"created": time.time(), "displays": []}))
        helper = self.root / "fake-display"
        helper.write_text("#!/bin/sh\nprintf '%s\\n' \"$1\" >> commands\n"
                          "echo '{\"ok\":true,\"displays\":[]}'\n")
        helper.chmod(0o700)
        self.owner = subprocess.Popen(["/bin/sleep", "30"])
        self.addCleanup(self.stop, self.owner)
        self.write("keep")
        self.guard = subprocess.Popen(
            [GUARD, helper, self.lease, self.root, str(self.owner.pid)], cwd=self.root
        )
        self.addCleanup(self.stop, self.guard)
        limit = time.monotonic() + 3
        while not (self.root / "ready").exists():
            self.assertIsNone(self.guard.poll())
            self.assertLess(time.monotonic(), limit)
            time.sleep(0.01)

    @staticmethod
    def stop(proc):
        if proc.poll() is None:
            proc.terminate()
            proc.wait(timeout=2)

    def write(self, name, text="1"):
        temp = self.root / "pending"
        temp.write_text(text)
        os.replace(temp, self.root / name)

    def assert_restored(self):
        self.assertEqual(self.guard.wait(timeout=2), 0)
        self.assertTrue(json.loads((self.root / "result.json").read_text())["ok"])
        self.assertEqual((self.root / "commands").read_text(), "snapshot\n")

    def test_request_interrupts_manual_hold(self):
        self.write("deadline", str(time.time() - 1))
        time.sleep(0.15)
        self.assertIsNone(self.guard.poll())
        self.write("restore")
        self.assert_restored()

    def test_owner_exit_interrupts_manual_hold(self):
        self.stop(self.owner)
        self.assert_restored()

    def test_exited_owner_does_not_need_to_be_reaped_first(self):
        # An exited process can still have a PID until its parent collects it.
        self.owner.terminate()
        self.assert_restored()

    def test_rearming_expired_hold_does_not_use_the_previous_deadline(self):
        # Exercise the two-file transition repeatedly with a deadline too far
        # in the future for scheduler latency to explain an early recovery.
        for _ in range(40):
            self.write("keep")
            self.write("deadline", str(time.time() - 60))
            self.write("deadline", str(time.time() + 30))
            (self.root / "keep").unlink()
            time.sleep(0.004)
            self.assertFalse((self.root / "restoring").exists(), "Stale deadline used")
        self.write("restore")
        self.assert_restored()

    def test_deadline_extension_and_hold(self):
        self.write("deadline", str(time.time() + 0.5))
        (self.root / "keep").unlink()
        time.sleep(0.1)
        self.write("deadline", str(time.time() + 3))
        time.sleep(0.55)
        self.assertIsNone(self.guard.poll())
        self.write("keep")
        self.write("deadline", str(time.time() - 1))
        time.sleep(0.15)
        self.assertIsNone(self.guard.poll())
        deadline = time.time() + 0.35
        self.write("deadline", str(deadline))
        (self.root / "keep").unlink()
        self.assert_restored()
        self.assertGreaterEqual((self.root / "restoring").stat().st_mtime, deadline - 0.01)


if __name__ == "__main__":
    unittest.main()
