#!/usr/bin/env python3
"""Compare local ConnectionGuard executables on inert, held leases (macOS)."""
import argparse
import ctypes
import json
import os
from pathlib import Path
import subprocess
import tempfile
import time


# Darwin's rusage_info_v0 (sys/resource.h), sampled for our own test children.
class Usage(ctypes.Structure):
    _fields_ = [("uuid", ctypes.c_uint8 * 16)] + [
        (key, ctypes.c_uint64) for key in (
            "user", "system", "idle", "interrupt", "pageins", "wired",
            "resident", "footprint", "start", "exit"
        )
    ]


def sample(proc):
    usage = Usage()
    if proc.poll() is not None:
        raise RuntimeError("Fixture stopped before the measurement finished")
    if get_usage(proc.pid, 0, ctypes.byref(usage)):
        raise OSError(ctypes.get_errno(), "proc_pid_rusage")
    return usage


def compare(binaries, seconds):
    with tempfile.TemporaryDirectory() as root:
        jobs = []
        try:
            for i, binary in enumerate(binaries):
                work = Path(root) / str(i)
                work.mkdir()
                helper = work / "mock"
                helper.write_text("#!/bin/sh\necho '{\"ok\":true,\"displays\":[]}'\n")
                helper.chmod(0o700)
                lease = work / "lease.json"
                lease.write_text(json.dumps({"created": time.time(), "displays": []}))
                (work / "keep").write_text("keep")
                child = subprocess.Popen([binary.resolve(), helper, lease, work, str(os.getpid())], cwd=work)
                jobs.append((binary, work, child))
                deadline = time.monotonic() + 5
                while not (work / "ready").exists():
                    if child.poll() is not None or time.monotonic() > deadline:
                        raise RuntimeError("Fixture failed to start")
                    time.sleep(0.02)
            time.sleep(1)
            before = [sample(p) for _, _, p in jobs]
            start = time.monotonic()
            time.sleep(seconds)
            after = [sample(p) for _, _, p in jobs]
            duration = time.monotonic() - start
            for (binary, work, child), a, b in zip(jobs, before, after):
                print(json.dumps(dict(binary=str(binary), seconds=round(duration, 3),
                                      interrupt_wakeups=b.interrupt - a.interrupt,
                                      idle_wakeups=b.idle - a.idle, footprint=b.footprint)))
                (work / "restore").write_text("restore")
                if child.wait(timeout=5):
                    raise RuntimeError("Fixture did not restore cleanly")
        finally:
            for _, _, child in jobs:
                if child.poll() is None:
                    child.terminate()
                    child.wait(timeout=4)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("guards", type=Path, nargs="+")
    parser.add_argument("--seconds", type=int, default=60)
    args = parser.parse_args()
    get_usage = ctypes.CDLL("/usr/lib/libproc.dylib", use_errno=True).proc_pid_rusage
    get_usage.argtypes = [ctypes.c_int, ctypes.c_int, ctypes.POINTER(Usage)]
    compare(args.guards, args.seconds)
