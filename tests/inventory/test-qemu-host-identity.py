#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / "ops/proxmox/qemu-host/reconcile-identity.py"

spec = importlib.util.spec_from_file_location("qemu_identity", HELPER)
assert spec and spec.loader
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def run(mode: str, fixture: Path | None = None, evidence_dir: Path | None = None, confirm: str | None = None, evidence: Path | None = None, host: str = "snowdrop") -> subprocess.CompletedProcess[str]:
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


def fixture_document() -> dict:
    return {
        "config": {
            "name": "ubuntu-vm-config",
            "tags": "config;crocus;sandbox;ubuntu;vm",
            "digest": "before",
            "scsi0": "local-zfs:vm-111-disk-0,size=40G",
            "ide2": "local-zfs:vm-111-cloudinit,media=cdrom",
            "net0": "virtio=BC:24:11:22:B6:AB,bridge=vmbr0",
            "smbios1": "uuid=0077121e-6a4c-4219-b5b9-5a95d4a82e97",
            "vmgenid": "8e548db1-5cc4-4fc7-a5ac-e1921654334c",
            "sshkeys": "public-test-key",
            "cores": 2,
            "memory": 4096,
        },
        "status": {"status": "stopped", "qmpstatus": "stopped", "uptime": 0},
        "cloudinit": {
            "user": "hostname: ubuntu-vm-config\nfqdn: ubuntu-vm-config\n",
            "network": "version: 1\nconfig: []\n",
            "meta": "instance-id: fixture\n",
        },
        "guest_hostname": "snowdrop",
        "set_calls": 0,
        "guest_set_calls": 0,
        "start_calls": 0,
        "shutdown_calls": 0,
    }


def main() -> None:
    with tempfile.TemporaryDirectory() as temp:
        temp_path = Path(temp)
        fixture = temp_path / "state.json"
        fixture.write_text(json.dumps(fixture_document(), indent=2) + "\n")
        evidence_dir = temp_path / "evidence"

        dry = run("dry-run")
        assert dry.returncode == 0, dry.stderr
        assert "no SSH" in dry.stdout

        drift = run("check", fixture)
        assert drift.returncode == 1
        assert "identity drift" in drift.stderr

        refused = run("apply", fixture, evidence_dir)
        assert refused.returncode == 1
        assert "--confirm snowdrop:111" in refused.stderr
        assert json.loads(fixture.read_text())["set_calls"] == 0

        applied = run("apply", fixture, evidence_dir, confirm="snowdrop:111")
        assert applied.returncode == 0, applied.stderr
        state = json.loads(fixture.read_text())
        assert state["config"]["name"] == "snowdrop"
        assert state["config"]["tags"] == "crocus;sandbox;snowdrop;ubuntu;vm"
        assert state["config"]["scsi0"] == "local-zfs:vm-111-disk-0,size=40G"
        assert state["config"]["net0"] == "virtio=BC:24:11:22:B6:AB,bridge=vmbr0"
        assert state["set_calls"] == 1
        evidence_files = list(evidence_dir.glob("*-snowdrop-vm111-before.json"))
        assert len(evidence_files) == 1
        evidence = json.loads(evidence_files[0].read_text())
        assert evidence["before"]["name"] == "ubuntu-vm-config"
        assert evidence["before"]["config"]["sshkeys"]["sha256"]
        assert evidence_files[0].stat().st_mode & 0o777 == 0o600

        second = run("apply", fixture, evidence_dir, confirm="snowdrop:111")
        assert second.returncode == 0, second.stderr
        assert "already converged" in second.stdout
        assert json.loads(fixture.read_text())["set_calls"] == 1

        checked = run("check", fixture)
        assert checked.returncode == 0, checked.stderr

        state = json.loads(fixture.read_text())
        state["guest_hostname"] = "ubuntu"
        fixture.write_text(json.dumps(state, indent=2, sort_keys=True) + "\n")
        guest_apply = run("apply-guest", fixture, evidence_dir, confirm="guest:snowdrop:111")
        assert guest_apply.returncode == 0, guest_apply.stderr
        state = json.loads(fixture.read_text())
        assert state["guest_hostname"] == "snowdrop"
        assert state["guest_set_calls"] == 1
        assert state["status"]["status"] == "stopped"

        boot = run("verify-boot", fixture, evidence_dir, confirm="boot:snowdrop:111")
        assert boot.returncode == 0, boot.stderr
        state = json.loads(fixture.read_text())
        assert state["status"]["status"] == "stopped"
        assert state["start_calls"] == 2
        assert state["shutdown_calls"] == 2

        rollback = run(
            "rollback",
            fixture,
            evidence_dir,
            confirm="rollback:snowdrop:111",
            evidence=evidence_files[0],
        )
        assert rollback.returncode == 0, rollback.stderr
        state = json.loads(fixture.read_text())
        assert state["config"]["name"] == "ubuntu-vm-config"
        assert state["config"]["tags"] == "config;crocus;sandbox;ubuntu;vm"
        assert state["set_calls"] == 2

        running_state = fixture_document()
        running_state["status"] = {"status": "running", "qmpstatus": "running", "uptime": 20}
        fixture.write_text(json.dumps(running_state, indent=2) + "\n")
        running = run("apply", fixture, evidence_dir, confirm="snowdrop:111")
        assert running.returncode == 1
        assert "must be stopped" in running.stderr

        outside = run("dry-run", host="whitelily")
        assert outside.returncode == 1
        assert "outside the reviewed" in outside.stderr

    before = {"digest": "a", "name": "old", "tags": "old", "scsi0": "disk", "net0": "mac"}
    after = {"digest": "b", "name": "snowdrop", "tags": "new", "scsi0": "disk", "net0": "mac"}
    assert module.normalize_config(before) == module.normalize_config(after)
    after["scsi0"] = "other"
    assert module.normalize_config(before) != module.normalize_config(after)
    assert module.cloud_hostname("hostname: snowdrop\nfqdn: snowdrop\n") == "snowdrop"
    assert module.guest_hostname({"result": {"host-name": "snowdrop"}}) == "snowdrop"

    captured: list[list[str]] = []
    original_run = module.run
    try:
        module.run = lambda command, check=True: captured.append(command) or subprocess.CompletedProcess(command, 0, "", "")
        module.LiveBackend("crocus", 111)._ssh("qm", "set", "111", "--tags", "crocus;sandbox;snowdrop")
    finally:
        module.run = original_run
    assert captured[0][-1] == "qm set 111 --tags 'crocus;sandbox;snowdrop'"

    source = HELPER.read_text()
    assert '"qm", "set"' in source
    assert '"hostnamectl", "set-hostname"' in source
    for forbidden in ('"qm", "destroy"', '"qm", "migrate"', '"qm", "move_disk"'):
        assert forbidden not in source

    print("QEMU identity reconciliation tests passed")


if __name__ == "__main__":
    main()
