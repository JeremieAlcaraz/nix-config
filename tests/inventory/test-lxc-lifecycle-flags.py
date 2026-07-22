#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / "ops/proxmox/lxc-app-host/lifecycle-flags.py"

spec = importlib.util.spec_from_file_location("lifecycle_flags", HELPER)
assert spec and spec.loader
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def run(host: str, mode: str, fixture: Path | None = None, evidence_dir: Path | None = None, confirm: str | None = None, evidence: Path | None = None) -> subprocess.CompletedProcess[str]:
    command = [str(HELPER), "--host", host, mode, "--root", str(ROOT)]
    if fixture:
        command.extend(["--fixture-state", str(fixture)])
    if evidence_dir:
        command.extend(["--evidence-dir", str(evidence_dir)])
    if confirm:
        command.extend(["--confirm", confirm])
    if evidence:
        command.extend(["--evidence", str(evidence)])
    return subprocess.run(command, capture_output=True, text=True)


def main() -> None:
    with tempfile.TemporaryDirectory() as temp:
        temp_path = Path(temp)
        fixture = temp_path / "state.json"
        fixture.write_text(
            json.dumps(
                {
                    "config": {
                        "hostname": "calendula",
                        "cores": 1,
                        "memory": 1024,
                        "onboot": 0,
                        "protection": 0,
                        "digest": "fixture-before",
                    },
                    "status": {"status": "running", "uptime": 1000},
                    "set_calls": 0,
                },
                indent=2,
            )
            + "\n"
        )
        evidence_dir = temp_path / "evidence"

        dry = run("calendula", "dry-run")
        assert dry.returncode == 0, dry.stderr
        assert "no SSH" in dry.stdout

        check = run("calendula", "check", fixture)
        assert check.returncode == 1
        assert "lifecycle drift" in check.stderr

        refused = run("calendula", "apply", fixture, evidence_dir)
        assert refused.returncode == 1
        assert "--confirm calendula" in refused.stderr
        assert json.loads(fixture.read_text())["set_calls"] == 0

        applied = run("calendula", "apply", fixture, evidence_dir, confirm="calendula")
        assert applied.returncode == 0, applied.stderr
        state = json.loads(fixture.read_text())
        assert state["config"]["onboot"] == 1
        assert state["config"]["protection"] == 1
        assert state["set_calls"] == 1
        evidence_files = list(evidence_dir.glob("*-calendula-ct110-before.json"))
        assert len(evidence_files) == 1
        evidence = json.loads(evidence_files[0].read_text())
        assert evidence["before"]["onboot"] is False
        assert evidence["before"]["protection"] is False

        second = run("calendula", "apply", fixture, evidence_dir, confirm="calendula")
        assert second.returncode == 0, second.stderr
        assert "already converged" in second.stdout
        assert json.loads(fixture.read_text())["set_calls"] == 1

        checked = run("calendula", "check", fixture)
        assert checked.returncode == 0, checked.stderr

        rollback = run(
            "calendula",
            "rollback",
            fixture,
            evidence_dir,
            confirm="rollback:calendula",
            evidence=evidence_files[0],
        )
        assert rollback.returncode == 0, rollback.stderr
        state = json.loads(fixture.read_text())
        assert state["config"]["onboot"] == 0
        assert state["config"]["protection"] == 0
        assert state["set_calls"] == 2

        outside = run("aster", "dry-run")
        assert outside.returncode == 1
        assert "outside the reviewed" in outside.stderr

    before = {"digest": "a", "onboot": 0, "protection": 0, "memory": 1024}
    after = {"digest": "b", "onboot": 1, "protection": 1, "memory": 1024}
    assert module.normalized_config(before) == module.normalized_config(after)
    after["memory"] = 2048
    assert module.normalized_config(before) != module.normalized_config(after)

    source = HELPER.read_text()
    assert '"pct",\n                "set"' in source
    for forbidden in ('"pct",\n                "start"', '"pct",\n                "stop"', '"pct",\n                "shutdown"', '"pct",\n                "destroy"'):
        assert forbidden not in source

    print("LXC lifecycle flag tests passed")


if __name__ == "__main__":
    main()
