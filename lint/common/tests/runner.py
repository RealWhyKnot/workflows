from __future__ import annotations

import os
import sys
import time
import unittest
from concurrent.futures import ProcessPoolExecutor, as_completed
from dataclasses import dataclass
from pathlib import Path
from typing import TYPE_CHECKING

if TYPE_CHECKING:
    from collections.abc import Iterator

TESTS = Path(__file__).resolve().parent
TOP_LEVEL = TESTS.parents[2]
SLOWEST_SHOWN = 5


@dataclass(frozen=True, slots=True)
class Outcome:
    test_id: str
    seconds: float
    ran: int
    skipped: int
    problems: list[str]


def flatten(suite: unittest.TestSuite) -> Iterator[unittest.TestCase]:
    for item in suite:
        if isinstance(item, unittest.TestSuite):
            yield from flatten(item)
        else:
            yield item


def run_one(test_id: str) -> Outcome:
    started = time.monotonic()
    result = unittest.TestResult()
    result.buffer = True
    _ = unittest.defaultTestLoader.loadTestsFromName(test_id).run(result)
    reports = (("FAIL", result.failures), ("ERROR", result.errors))
    problems = [f"{label}: {test.id()}\n{trace}" for label, pairs in reports for test, trace in pairs]
    problems.extend(f"UNEXPECTED SUCCESS: {test.id()}\n" for test in result.unexpectedSuccesses)
    return Outcome(test_id, time.monotonic() - started, result.testsRun, len(result.skipped), problems)


def main() -> int:
    loader = unittest.TestLoader()
    suite = loader.discover(str(TESTS), top_level_dir=str(TOP_LEVEL))
    if loader.errors:
        _ = sys.stderr.write("".join(str(error) for error in loader.errors))
        return 1
    return run_tests([test.id() for test in flatten(suite)])


def run_tests(test_ids: list[str]) -> int:
    if not test_ids:
        _ = sys.stderr.write(f"No tests found under {TESTS}. Test files must be named test_*.py.\n")
        return 1
    started = time.monotonic()
    outcomes: list[Outcome] = []
    default_workers = max(1, (os.cpu_count() or 1) // 2) if sys.platform == "win32" else (os.cpu_count() or 1)
    workers = max(1, min(len(test_ids), default_workers))
    with ProcessPoolExecutor(max_workers=workers) as pool:
        for future in as_completed(pool.submit(run_one, test_id) for test_id in test_ids):
            outcome = future.result()
            outcomes.append(outcome)
            for problem in outcome.problems:
                _ = sys.stdout.write(f"{problem}\n")
            _ = sys.stdout.flush()
    elapsed = time.monotonic() - started
    slowest = sorted(outcomes, key=lambda outcome: outcome.seconds, reverse=True)[:SLOWEST_SHOWN]
    _ = sys.stdout.write("Slowest tests:\n")
    for outcome in slowest:
        _ = sys.stdout.write(f"  {outcome.seconds:6.2f} s {outcome.test_id}\n")
    ran = sum(outcome.ran for outcome in outcomes)
    skipped = sum(outcome.skipped for outcome in outcomes)
    problems = sum(len(outcome.problems) for outcome in outcomes)
    _ = sys.stdout.write(f"Ran {ran} tests in {elapsed:.1f} s on {workers} workers ({skipped} skipped)\n")
    if problems:
        _ = sys.stdout.write(f"FAILED ({problems} problems)\n")
        return 1
    _ = sys.stdout.write("OK\n")
    return 0
