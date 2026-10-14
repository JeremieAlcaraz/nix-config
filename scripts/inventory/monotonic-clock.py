#!/usr/bin/env python3
"""Print a system-wide monotonic timestamp for separate shell subprocesses.

On macOS Python < 3.10, time.monotonic() has a process-local origin. Never
subtract its values from separate interpreters. CLOCK_MONOTONIC exposes the
same kernel clock to all processes on the supported Unix (macOS/Linux) hosts.
See https://docs.python.org/3.10/library/time.html#time.monotonic
"""

import time


if __name__ == "__main__":
    print(f"{time.clock_gettime(time.CLOCK_MONOTONIC):.9f}")
