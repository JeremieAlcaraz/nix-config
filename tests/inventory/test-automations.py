#!/usr/bin/env python3
"""Offline tests for scripts/inventory/generate-automations.py."""

from __future__ import annotations

import contextlib
import copy
import importlib.util
import io
import json
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("automations", ROOT / "scripts/inventory/generate-automations.py")
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

GOOD = {
    "project": "demo", "platform": "systemd", "unit": "demo.service",
    "automations": [{
        "id": "tidy", "name": "Tidy", "description": "Tidies.", "kind": "Workflows", "path": "/opt/demo",
        "schedule": {"text": "every day", "daily": "08:00", "tz": "Europe/Paris"}, "steps": [["Timer", "08:00"]],
        "control": "infra", "beat": {"from": "runs", "max_age_s": 90000}, "runs": {"journal": "^done"},
    }],
}


def run(root: Path, *extra: str) -> tuple[int, str]:
    sys.argv = ["generate-automations.py", "--root", str(root), *extra]
    output = io.StringIO()
    with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
        code = module.main()
    return code, output.getvalue()


def write(root: Path, data, host: str = "fern", service: str = "demo") -> Path:
    path = root / "hosts" / host / "services" / service / "automations.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    (root / "hosts" / host / "inventory.yaml").write_text("{}\n")
    path.write_text(data if isinstance(data, str) else json.dumps(data))
    return path


def expect(result: tuple[int, str], code: int, marker: str) -> None:
    if result[0] != code or marker not in result[1]:
        raise AssertionError(f"expected rc={code} marker={marker!r}, got {result}")


def change(function):
    data = copy.deepcopy(GOOD)
    function(data, data["automations"][0])
    return data


with tempfile.TemporaryDirectory() as directory:
    root = Path(directory)
    write(root, GOOD)
    expect(run(root, "--check"), 1, "out of date")
    expect(run(root), 0, "1 service(s), 1 automation(s)")
    expect(run(root, "--check"), 0, "OK")
    service = json.loads((root / "hosts/automations.json").read_text())["services"][0]
    assert (service["id"], service["host"]) == ("demo", "fern"), service

    for marker, data in {
        "unreadable JSON": "{",
        "unknown key(s): autmations": change(lambda s, a: s.update(autmations=[])),
        "unknown key(s): shedule": change(lambda s, a: a.update(shedule={})),
        "no automation": change(lambda s, a: s.update(automations=[])),
        "duplicated": change(lambda s, a: s["automations"].append(a)),
        "kind must be": change(lambda s, a: a.update(kind="Autre")),
        "max_age_s": change(lambda s, a: a["beat"].update(max_age_s=0)),
        "tz is unknown": change(lambda s, a: a["schedule"].update(tz="Mars/One")),
        "HH:MM": change(lambda s, a: a["schedule"].update(daily="25:00")),
        "not a valid pattern": change(lambda s, a: a["runs"].update(journal="(")),
        "nothing proves a run": change(lambda s, a: a.pop("runs")),
        "single select": change(lambda s, a: a.update(runs={"sqlite": "/a", "sql": "delete from x"})),
        "timer needs its own unit": change(lambda s, a: a.update(timer="demo.timer")),
        "singular, plural": change(lambda s, a: a.update(say=[["sent", "sent"]])),
        "runs.expect needs": change(lambda s, a: a["runs"].update(expect="month=%Y-%m")),
        "must be a variable name": change(lambda s, a: a.update(enabled={"env": "a b"})),
    }.items():
        write(root, data)
        expect(run(root, "--check"), 1, marker)

    write(root, GOOD)
    twin = write(root, GOOD, host="moss")
    expect(run(root), 1, "already used by")
    twin.unlink()

    ignored = root / "ops/mimiflow/ignored-timers.json"
    ignored.parent.mkdir(parents=True)
    ignored.write_text(json.dumps([{"unit": "x.timer", "reason": "upkeep", "host": "nowhere"}]))
    expect(run(root), 1, "unknown host")
    ignored.write_text(json.dumps([{"unit": "x.timer"}]))
    expect(run(root), 1, "reason is required")
    ignored.write_text(json.dumps([{"unit": "x.timer", "reason": "upkeep", "host": "fern"}]))
    expect(run(root), 0, "OK")

print("automations tests: OK")
