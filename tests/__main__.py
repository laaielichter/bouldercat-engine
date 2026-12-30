"""Runs the tests side by side, each in a process of its own: python3 tests

With words after it, only the tests that have one of them in their name: python3 tests export
"""

import os
import subprocess
import sys
import time
import unittest
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

HERE = Path(__file__).resolve().parent


def jobs(suite: unittest.TestSuite) -> list[str]:
    """A test each, but a class that prepares something for all of its tests stays together."""
    found: dict[str, None] = {}
    for test in suite:
        if isinstance(test, unittest.TestSuite):
            found.update(dict.fromkeys(jobs(test)))
        elif "setUpClass" in vars(type(test)):
            found[test.id().rpartition(".")[0]] = None
        else:
            found[test.id()] = None
    return list(found)


def run(name: str) -> tuple[str, float, int, str]:
    began = time.monotonic()
    done = subprocess.run([sys.executable, "-m", "unittest", name], cwd=HERE, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    return name, time.monotonic() - began, done.returncode, done.stdout.decode("utf-8", "replace")


def main() -> int:
    began, failed = time.monotonic(), []
    loader, wanted = unittest.TestLoader(), sys.argv[1:] or [""]
    names = [name for name in jobs(loader.discover(str(HERE))) if any(word in name for word in wanted)]
    if loader.errors:
        print("\n".join(loader.errors))
        return 1
    with ThreadPoolExecutor(max(1, (os.cpu_count() or 1) - 1)) as workers:
        for done in as_completed([workers.submit(run, name) for name in names]):
            name, seconds, code, said = done.result()
            print(f"{'FAILED' if code else 'skipped' if 'OK (skipped' in said else 'ok':8}{seconds:6.1f} s  {name}", flush=True)
            if code:
                failed.append(f"{'=' * 80}\n{name}\n{said}")
    print("\n".join(failed))
    print(f"{len(names)} tests, {len(failed)} failed, {time.monotonic() - began:.0f} s")
    return 1 if failed or not names else 0


if __name__ == "__main__":
    sys.exit(main())
