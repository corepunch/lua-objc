#!/usr/bin/env python3
"""Measure the app and newly launched macOS WebKit services in the same run."""

import argparse
import os
from pathlib import Path
import re
import statistics
import subprocess
import time


ROOT = Path(__file__).resolve().parents[2]
WEBKIT = re.compile(r"/com\.apple\.WebKit\.(?:WebContent|Networking|GPU)(?:\.Development)?$")
FOOTPRINT = re.compile(r"\[(\d+)\]:.*?Footprint:\s+([\d,]+) B", re.MULTILINE)
MIB = 1024**2


def webkit_processes():
    processes = subprocess.check_output(["ps", "-axo", "pid=,comm="], text=True)
    found = {}
    for process in processes.splitlines():
        pid, command = process.strip().split(maxsplit=1)
        if WEBKIT.search(command):
            found[int(pid)] = command.rsplit(".", 1)[-1]
    return found


def measure(app_pid, existing_webkit):
    new_webkit = {pid: kind for pid, kind in webkit_processes().items() if pid not in existing_webkit}
    pids = [app_pid, *new_webkit]
    output = subprocess.check_output(
        ["footprint", "--noCategories", "-f", "bytes", *map(str, pids)],
        text=True,
    )
    sizes = {int(pid): int(count.replace(",", "")) for pid, count in FOOTPRINT.findall(output)}
    if not all(pid in sizes for pid in pids):
        raise RuntimeError(f"Incomplete footprint data for {pids}:\n{output}")
    return sizes[app_pid], {pid: (kind, sizes[pid]) for pid, kind in new_webkit.items()}


def summarize(stage, samples):
    app = [size for size, _ in samples]
    webkit = [sum(size for _, size in processes.values()) for _, processes in samples]
    total = [a + w for a, w in zip(app, webkit)]
    medians = (statistics.median(values) / MIB for values in (app, webkit, total))
    app_mib, webkit_mib, total_mib = medians
    print(
        f"{stage:25} app {app_mib:6.1f} MiB   WebKit {webkit_mib:6.1f} MiB   total {total_mib:6.1f} MiB",
        flush=True,
    )
    for pid, (kind, size) in samples[-1][1].items():
        print(f"  {kind} pid {pid}: {size / MIB:.1f} MiB", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--captures", type=Path, help="directory for visual QA captures")
    args = parser.parse_args()
    env = os.environ.copy()
    env.pop("YOUTUBE_API_KEY", None)
    if args.captures:
        args.captures.mkdir(parents=True, exist_ok=True)
        env["YOUTUBE_BENCHMARK_CAPTURES"] = str(args.captures.resolve())
    baseline = webkit_processes()
    stages = []
    with subprocess.Popen(
        [
            "./lua-objc",
            "--capture-plan=scripts/youtube-benchmark/plan.lua",
            "scripts/youtube-benchmark/fixture.lua",
        ],
        cwd=ROOT,
        env=env,
        stdout=subprocess.PIPE,
        text=True,
    ) as app:
        try:
            for line in app.stdout:
                if not line.startswith("YOUTUBE_MEMORY "):
                    print(line.rstrip(), flush=True)
                    continue
                stage = line.split()[1]
                samples = []
                for _ in range(3):
                    samples.append(measure(app.pid, baseline))
                    time.sleep(0.45)
                if stage in {"one-tab", "ten-tabs"} and any(processes for _, processes in samples):
                    raise RuntimeError("Another WebKit process started while browsing. Repeat the benchmark with other UI tests stopped.")
                summarize(stage, samples)
                stages.append(stage)
            if app.wait() != 0:
                return app.returncode
        finally:
            if app.poll() is None:
                app.terminate()
    return int(stages != ["one-tab", "ten-tabs", "playing"])


if __name__ == "__main__":
    raise SystemExit(main())
