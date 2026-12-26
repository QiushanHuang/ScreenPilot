#!/usr/bin/env python3
"""Paired benchmark of ScreenPilot's process runner against the v1.8 source baseline."""
from pathlib import Path
import argparse
import csv
import io
import statistics
import subprocess

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--base", default="96d8ac6")
args = parser.parse_args()
root = Path(__file__).resolve().parents[1]
relative = "Sources/DisplayCore/ProcessRunner.swift"
old = subprocess.check_output(["git", "show", args.base + ":" + relative], cwd=root, text=True)
work = root / ".build" / "runner-comparison"
work.mkdir(exist_ok=True, parents=True)
baseline = "import Foundation\nimport Darwin\n" + old[old.index("public enum ProcessRunner"):old.index("public final class OperationPermit")]
(work / "Before.swift").write_text(baseline.replace("enum ProcessRunner", "enum Before"), encoding="utf8")
(work / "main.swift").write_text(r'''
import Foundation
import Darwin

func cpu(_ r: rusage) -> Int {
    let user = r.ru_utime, system = r.ru_stime
    return (user.tv_sec + system.tv_sec) * 1_000_000 + Int(user.tv_usec + system.tv_usec)
}
let payload = #"{"ok":true,"current":62,"maximum":100,"verified":true}"#
let expected = Data((payload + "\n").utf8)
let echo = URL(fileURLWithPath: "/bin/echo")
let runners = [Before.run, ProcessRunner.run]
print("round,variant,cpu_us,elapsed_ms,context_switches")
for round in -12..<300 {
    for j in 0..<2 {
        let variant = (round + j) & 1
        var first = rusage(), last = rusage()
        getrusage(RUSAGE_SELF, &first)
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try autoreleasepool { try runners[variant](echo, [payload], 4) }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
        getrusage(RUSAGE_SELF, &last)
        precondition(!result.timedOut && result.code == 0 && result.output == expected)
        guard round >= 0 else { continue }
        let count = last.ru_nvcsw + last.ru_nivcsw - first.ru_nvcsw - first.ru_nivcsw
        print("\(round),\(variant),\(cpu(last)-cpu(first)),\(elapsed),\(count)")
    }
}
''', encoding="utf8")
subprocess.run(["swiftc", "-O", "-module-cache-path", str(work / "modules"),
                str(root / relative), str(work / "Before.swift"), str(work / "main.swift"),
                "-o", str(work / "compare")], check=True)
out = subprocess.check_output([str(work / "compare")], text=True)
(work / "samples.csv").write_text(out, encoding="utf8")
rows = list(csv.DictReader(io.StringIO(out)))
for variant, name in enumerate((args.base, "working tree")):
    sample = [r for r in rows if int(r["variant"]) == variant]
    assert len(sample) == 300
    print(name, "p50", {key: round(statistics.median(float(r[key]) for r in sample), 3)
                        for key in ("cpu_us", "elapsed_ms", "context_switches")})
print(work / "samples.csv")
