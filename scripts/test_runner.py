#!/usr/bin/env python3
"""Run each headless test in its own process with bounded concurrency."""

import argparse
from concurrent.futures import ThreadPoolExecutor, as_completed
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import threading
import time


TIMEOUT = 120
STOP_GRACE = 0.25


def load_timings(path):
    try:
        value = json.loads(path.read_text())
        if isinstance(value, dict):
            return {key: float(duration) for key, duration in value.items()
                    if isinstance(key, str) and isinstance(duration, (int, float)) and duration >= 0}
    except (OSError, ValueError):
        pass
    return {}


def save_timings(path, values):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, prefix=".test-times-", delete=False) as file:
        temporary = Path(file.name)
        try:
            json.dump(values, file, sort_keys=True)
            file.close()
            os.replace(temporary, path)
        finally:
            temporary.unlink(missing_ok=True)


class TestRunner:
    def __init__(self, jobs, timeout=TIMEOUT):
        self.jobs, self.timeout = jobs, timeout
        self.lock = threading.Lock()
        self.stopped = threading.Event()
        self.active = set()

    def stop(self):
        self.stopped.set()
        with self.lock:
            for process in tuple(self.active):
                try:
                    os.killpg(process.pid, signal.SIGTERM)
                except ProcessLookupError:
                    pass
        def force_stop():
            with self.lock:
                for process in tuple(self.active):
                    try:
                        os.killpg(process.pid, signal.SIGKILL)
                    except ProcessLookupError:
                        pass
        timer = threading.Timer(STOP_GRACE, force_stop)
        timer.daemon = True
        timer.start()

    def run_one(self, test, command):
        start = time.monotonic()
        with self.lock:
            if self.stopped.is_set():
                return test, 130, 0, "Cancelled before starting.\n"
            try:
                process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                           start_new_session=True)
            except OSError as error:
                return test, 1, time.monotonic() - start, f"Could not start test: {error}\n"
            self.active.add(process)
        try:
            try:
                output, _ = process.communicate(timeout=self.timeout)
                status = process.returncode
            except subprocess.TimeoutExpired:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                output, _ = process.communicate()
                output += f"\nTimed out after {self.timeout} seconds.\n".encode()
                status = 124
            except BaseException:
                try:
                    os.killpg(process.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                process.communicate()
                raise
        finally:
            with self.lock:
                self.active.discard(process)
        text = output.decode("utf-8", errors="replace")
        # A few older scripts report TestKit failures without exiting nonzero.
        if status == 0 and any(line.startswith("FAIL:") for line in text.splitlines()):
            status = 1
        return test, status, time.monotonic() - start, text

    def run(self, tests, command):
        results = []
        with ThreadPoolExecutor(max_workers=self.jobs) as executor:
            futures = {executor.submit(self.run_one, test, command(test)): test for test in tests}
            for future in as_completed(futures):
                try:
                    result = future.result()
                except Exception as error:
                    result = futures[future], 1, 0, f"Test runner error: {error}\n"
                results.append(result)
                test, status, _, output = result
                print(f"--- {test} ---", flush=True)
                if output:
                    print(output, end="" if output.endswith("\n") else "\n", flush=True)
                if status:
                    print(f"Test failed (exit {status}): {test}", flush=True)
                print(flush=True)
        return results


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--jobs", type=int, default=min(8, os.cpu_count() or 1))
    parser.add_argument("tests", nargs="+")
    args = parser.parse_args()
    if args.jobs < 1:
        parser.error("--jobs must be positive")
    timings_path = Path("build/test-times.json")
    timings = load_timings(timings_path)
    tests = sorted(args.tests, key=lambda test: (-timings.get(test, 0), test))
    runner = TestRunner(args.jobs)
    interrupted = []

    def stop(signum, _frame):
        interrupted.append(signum)
        runner.stop()

    signal.signal(signal.SIGINT, stop)
    signal.signal(signal.SIGTERM, stop)
    results = runner.run(tests, lambda test: ["./lua-objc", "--test", test])
    if not interrupted:
        timings.update({test: duration for test, _, duration, _ in results})
        save_timings(timings_path, timings)
    failed = sum(status != 0 for _, status, _, _ in results)
    print(f"{len(results)} test runs: {len(results) - failed} passed, {failed} failed")
    return 128 + interrupted[0] if interrupted else (1 if failed else 0)


if __name__ == "__main__":
    sys.exit(main())
