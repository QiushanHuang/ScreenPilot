#!/usr/bin/env python3
"""Measure offscreen AppKit/SwiftUI batches in separate release-mode XCTest processes.

Run on an otherwise quiet Mac. Use --against to alternate two compatible
checkouts. Each is built once with the same opt-in test in a private package
copy. RSS and physical footprint are end-of-batch process sizes. Peak RSS is
cumulative since process launch, including XCTest and the warm-up.
"""

import argparse
from datetime import datetime
import json
import os
from pathlib import Path
import shutil
from statistics import median
import subprocess
import tempfile


ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / ".build" / "ui-cost"
TEST = Path("Tests/ScreenPilotTests/InterfaceCostTests.swift")


def summarize(name, source, runs):
    print(f"\n{name}")
    print("Median batch         Count    Wall ms     CPU ms   RSS MiB   Peak MiB   Footprint MiB")
    for batch in zip(*runs):
        label, count = batch[0]["name"], batch[0]["count"]
        metrics = ("wallMS", "cpuMS", "rssMiB", "peakRSSMiB", "footprintMiB")
        values = [median(row[key] for row in batch) for key in metrics]
        print(f"{label:20} {count:5} " + " ".join(f"{n:10.2f}" for n in values))
    result = OUTPUT / datetime.now().strftime(f"interface-{name}-%Y%m%d-%H%M%S-%f.json")
    result.write_text(json.dumps({"source": str(source.resolve()), "runs": runs}, indent=2) + "\n")
    print(f"Raw samples in {result}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--source", type=Path, default=ROOT, help="Swift package to measure")
    parser.add_argument("--against", type=Path, help="optional baseline with the same test fixture API")
    parser.add_argument("--runs", type=int, default=5, help="independent test processes")
    args = parser.parse_args()
    if args.runs < 1:
        parser.error("--runs must be positive")

    OUTPUT.mkdir(parents=True, exist_ok=True)
    sources = {"current": args.source}
    if args.against:
        sources["baseline"] = args.against
    results = {name: [] for name in sources}
    command = ["swift", "test", "-c", "release", "-j", "4", "-Xswiftc",
               "-DSCREENPILOT_MEASURE_INTERFACE", "--filter", "InterfaceCostTests"]
    with tempfile.TemporaryDirectory(dir=OUTPUT) as scratch:
        for name, source in sources.items():
            package = Path(scratch) / name
            package.mkdir()
            shutil.copy2(source / "Package.swift", package)
            for folder in ("Sources", "Tests"):
                shutil.copytree(source / folder, package / folder)
            shutil.copy2(ROOT / TEST, package / TEST)
            # Compile using the test action so @testable targets are built
            # with the same flags. Exclude the warm-up process from all pairs.
            env = dict(os.environ, SCREENPILOT_INTERFACE_REPORT=str(package / "warmup.json"))
            subprocess.run(command, cwd=package, env=env, check=True)
        for i in range(args.runs):
            names = list(sources)
            if i % 2:
                names.reverse()
            for name in names:
                package = Path(scratch) / name
                report = package / f"samples-{i}.json"
                env = dict(os.environ, SCREENPILOT_INTERFACE_REPORT=str(report))
                subprocess.run(command + ["--skip-build"], cwd=package, env=env, check=True)
                results[name].append(json.loads(report.read_text()))
    for name, source in sources.items():
        summarize(name, source, results[name])


if __name__ == "__main__":
    main()
