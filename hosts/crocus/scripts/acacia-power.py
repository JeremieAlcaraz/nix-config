#!/usr/bin/env python3
"""Start, stop and automatically stop the Acacia development VM from Crocus.

  acacia-power on            start the VM and the j12z dev site, wait until ready
  acacia-power off [--force] stop it, unless files changed in the last 20 minutes
  acacia-power auto          stop it when unused (run by acacia-autostop.timer)
  acacia-power status        show the state, change nothing

Activity means a file of the mirrored repository changed, or the VM just booted.
SSH sessions and dev servers do not count: Mutagen and process-compose keep some
open all the time.
"""
import json
import subprocess
import sys
import time
from datetime import datetime

VMID = "133"
REPO = "/srv/j12zdotcom/repo"
URL = "https://host.tailnet.example"
DAY_IDLE = 3 * 3600
NIGHT_IDLE = 3600
NIGHT_START, NIGHT_END = 22, 7
OFF_GUARD = 20 * 60
IGNORED = ("node_modules", ".git", ".astro", "dist", ".turbo", ".cache")


def run(*command, timeout=180):
    return subprocess.run(command, check=True, capture_output=True, text=True, timeout=timeout).stdout


def running():
    return "status: running" in run("qm", "status", VMID)


def guest(script, timeout=60):
    result = json.loads(run("qm", "guest", "exec", VMID, "--timeout", str(timeout), "--", "/bin/sh", "-c", script))
    if result.get("exitcode") != 0:
        raise RuntimeError(f"guest command failed: {result.get('err-data', result)}")
    return result.get("out-data", "")


def idle_seconds():
    prune = " -o ".join(f"-name {name}" for name in IGNORED)
    script = (
        "cut -d. -f1 /proc/uptime; date +%s; "
        f"find {REPO} \\( {prune} \\) -prune -o -type f -printf '%T@\\n' | sort -n | tail -1"
    )
    uptime, now, newest = guest(script).split()
    return max(0, min(int(uptime), int(now) - int(float(newest))))


def idle_limit(hour):
    return NIGHT_IDLE if hour >= NIGHT_START or hour < NIGHT_END else DAY_IDLE


def shutdown():
    run("qm", "shutdown", VMID, "--timeout", "120")
    print("Acacia stopped.")


def wait_for(check, seconds, what):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        try:
            check()
            return
        except (subprocess.SubprocessError, RuntimeError):
            time.sleep(3)
    raise RuntimeError(f"{what} not ready after {seconds}s")


def turn_on():
    if not running():
        run("qm", "start", VMID)
    wait_for(lambda: run("qm", "guest", "cmd", VMID, "ping"), 120, "Acacia")
    guest("systemctl start j12z-dev.target")
    wait_for(lambda: run("curl", "-fsS", "-m", "10", "-o", "/dev/null", URL), 180, URL)
    print(f"Acacia is ready: {URL}")


def turn_off(force):
    if not running():
        print("Acacia is already stopped.")
        return 0
    if not force:
        idle = idle_seconds()
        if idle < OFF_GUARD:
            print(f"Acacia kept on: last activity {idle // 60} min ago, someone may be working. "
                  "The timer stops it later; use --force only if nobody else uses it.")
            return 3
    shutdown()
    return 0


def auto(hour):
    if not running():
        return
    idle, limit = idle_seconds(), idle_limit(hour)
    print(f"Acacia idle for {idle // 60} min, limit {limit // 60} min.")
    if idle >= limit:
        shutdown()


def status():
    if running():
        print(f"Acacia is on, last activity {idle_seconds() // 60} min ago.")
    else:
        print("Acacia is off.")


def main(args):
    if args == ["on"]:
        turn_on()
    elif args in (["off"], ["off", "--force"]):
        return turn_off("--force" in args)
    elif args == ["auto"]:
        auto(datetime.now().hour)
    elif args == ["status"]:
        status()
    else:
        print(__doc__, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main(sys.argv[1:]))
    except subprocess.CalledProcessError as error:
        sys.exit(f"acacia-power: {' '.join(error.cmd[:4])} failed: {error.stderr.strip()}")
    except (RuntimeError, ValueError, subprocess.TimeoutExpired) as error:
        sys.exit(f"acacia-power: {error}")
