#!/usr/bin/env python3
"""acacia-power stops an unused Acacia, never one that is in use, and never forces a stop."""
import importlib.util
import json
import sys
import time
from pathlib import Path

sys.dont_write_bytecode = True
PATH = Path(__file__).resolve().parents[2] / "hosts/crocus/scripts/acacia-power.py"
spec = importlib.util.spec_from_file_location("acacia_power", PATH)
power = importlib.util.module_from_spec(spec)
spec.loader.exec_module(power)
HOUR = 3600


def simulate(action, state="running", uptime=48 * HOUR, idle=0, exitcode=0):
    calls = []

    def fake(*command, timeout=180):
        calls.append(command)
        if command[:2] == ("qm", "status"):
            return f"status: {state}\n"
        if command[:3] == ("qm", "guest", "exec"):
            now = int(time.time())
            return json.dumps({"exitcode": exitcode, "out-data": f"{uptime}\n{now}\n{now - idle}.5\n"})
        return ""

    power.run = fake
    try:
        result = action()
    except RuntimeError:
        result = "error"
    return result, [c for c in calls if c[1] in ("start", "shutdown", "stop")]


STOP = [("qm", "shutdown", "133", "--timeout", "120")]
assert simulate(lambda: power.auto(14), idle=2 * HOUR)[1] == []
assert simulate(lambda: power.auto(14), idle=4 * HOUR)[1] == STOP
assert simulate(lambda: power.auto(23), idle=2 * HOUR)[1] == STOP
assert simulate(lambda: power.auto(2), idle=600)[1] == []
assert simulate(lambda: power.auto(23), idle=9 * HOUR, uptime=600)[1] == []
assert simulate(lambda: power.auto(23), state="stopped")[1] == []
assert simulate(lambda: power.auto(23), idle=9 * HOUR, exitcode=1) == ("error", [])
assert simulate(lambda: power.turn_off(False), idle=300) == (3, [])
assert simulate(lambda: power.turn_off(False), idle=HOUR) == (0, STOP)
assert simulate(lambda: power.turn_off(True), idle=300) == (0, STOP)
assert simulate(power.turn_on, state="stopped")[1] == [("qm", "start", "133")]
assert simulate(power.turn_on)[1] == []
print("acacia-power: OK")
