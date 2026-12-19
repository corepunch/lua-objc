import contextlib
import io
import json
from pathlib import Path
import sys
import tempfile
import threading
import unittest
from unittest.mock import patch
import subprocess

from test_runner import TestRunner, load_timings, save_timings


class RunnerTests(unittest.TestCase):
    def test_runs_every_test_and_reports_failure_output(self):
        runner = TestRunner(2)
        commands = {
            "pass": "print('passed')",
            "failure": "print('failure details'); raise SystemExit(4)",
            "reported": "print('FAIL: assertion was not propagated')",
        }
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            results = runner.run(list(commands), lambda name: [sys.executable, "-c", commands[name]])
        by_name = {test: status for test, status, _, _ in results}
        self.assertEqual(by_name, {"pass": 0, "failure": 4, "reported": 1})
        self.assertIn("failure details", output.getvalue())
        self.assertIn("FAIL: assertion was not propagated", output.getvalue())

    def test_timeout_is_a_failure(self):
        runner = TestRunner(1, timeout=0.1)
        _, status, _, output = runner.run_one("slow", [sys.executable, "-c", "import signal; signal.pause()"])
        self.assertEqual(status, 124)
        self.assertIn("Timed out", output)
        self.assertFalse(runner.active)

    def test_a_missing_test_binary_fails_without_losing_other_results(self):
        runner = TestRunner(1)
        _, status, _, output = runner.run_one("missing", ["/no/such/test-binary"])
        self.assertNotEqual(status, 0)
        self.assertIn("Could not start test", output)
        self.assertFalse(runner.active)

    def test_worker_errors_are_reported_without_hiding_other_tests(self):
        class BrokenRunner(TestRunner):
            def run_one(self, test, command):
                if test == "broken":
                    raise RuntimeError("worker failed")
                return super().run_one(test, command)
        runner = BrokenRunner(2)
        with contextlib.redirect_stdout(io.StringIO()) as output:
            results = runner.run(["broken", "pass"], lambda _: [sys.executable, "-c", "pass"])
        self.assertEqual({name: status for name, status, _, _ in results}, {"broken": 1, "pass": 0})
        self.assertIn("worker failed", output.getvalue())

    def test_a_stopped_runner_does_not_start_more_tests(self):
        runner = TestRunner(1)
        runner.stop()
        _, status, _, output = runner.run_one("cancelled", ["/no/such/test-binary"])
        self.assertEqual(status, 130)
        self.assertIn("Cancelled", output)
        self.assertFalse(runner.active)

    def test_stopping_terminates_an_active_test_process(self):
        runner = TestRunner(1)
        ready = threading.Event()
        original_popen = subprocess.Popen
        def start(*args, **kwargs):
            process = original_popen(*args, **kwargs)
            ready.set()
            return process
        results = []
        with patch("test_runner.subprocess.Popen", side_effect=start):
            worker = threading.Thread(target=lambda: results.append(runner.run_one(
                "running", [sys.executable, "-c", "import signal; signal.pause()"])))
            worker.start()
            self.assertTrue(ready.wait(2), "test process did not start")
            with runner.lock:
                self.assertEqual(len(runner.active), 1)
            runner.stop()
            worker.join(2)
            self.assertFalse(worker.is_alive(), "stopped test process was not reaped")
        self.assertNotEqual(results[0][1], 0)
        self.assertFalse(runner.active)

    def test_timing_cache_is_optional_and_replaceable(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "timings.json"
            self.assertEqual(load_timings(path), {})
            path.write_text("bad json")
            self.assertEqual(load_timings(path), {})
            save_timings(path, {"one": 1.5, "two": 0.25})
            self.assertEqual(load_timings(path), {"one": 1.5, "two": 0.25})
            self.assertEqual(sorted(p.name for p in path.parent.iterdir()), ["timings.json"])
            self.assertEqual(json.loads(path.read_text())["one"], 1.5)

if __name__ == "__main__":
    unittest.main()
