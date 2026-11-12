#!/usr/bin/env python3
from __future__ import annotations

import importlib.util
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
GENERATOR = ROOT / "scripts/inventory/generate-fleet-index.py"
RECONCILER_PATH = ROOT / "scripts/inventory/reconcile-fleet.py"

spec = importlib.util.spec_from_file_location("fleet_reconcile", RECONCILER_PATH)
assert spec and spec.loader
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)


def lxc_inventory(name: str = "fixture", ctid: int = 101) -> dict:
    return {
        "kind": "proxmox-lxc",
        "metadata": {
            "name": name,
            "lifecycle": "active",
            "environment": "production",
            "description": "fixture",
        },
        "spec": {
            "placement": {"platform": "proxmox", "hypervisor": "node", "ctid": ctid},
            "resources": {"cores": 2, "memory_mb": 2048, "swap_mb": 512, "disk_gb": 8},
            "os": {"family": "linux", "distribution": "debian", "configuration": {"mode": "scripts"}},
            "identity": {"hostname": name, "tailscale_name": name, "tailscale_dns": f"{name}.example.ts.net"},
            "workloads": [{"name": "app", "source": "services/app", "runtime": "native-systemd", "code_source": "unknown"}],
            "lxc": {
                "unprivileged": True,
                "features": {"nesting": True},
                "devices": {"tun": True},
                "network": {"bridge": "vmbr0", "ipv4": "dhcp"},
                "onboot": True,
                "protection": True,
                "expected_state": "running",
            },
        },
    }


def proxmox_fixture() -> dict:
    return {
        "resources": [
            {"type": "node", "node": "node", "status": "online"},
            {"type": "lxc", "node": "node", "vmid": 101, "name": "fixture", "status": "running", "template": 0},
        ],
        "configs": {
            "node/lxc/101": {
                "cores": 2,
                "memory": 2048,
                "swap": 512,
                "rootfs": "local-zfs:subvol-101-disk-0,size=8G",
                "unprivileged": 1,
                "features": "nesting=1",
                "lxc": [["lxc.mount.entry", "/dev/net/tun dev/net/tun none bind,create=file"]],
                "net0": "name=eth0,bridge=vmbr0,ip=dhcp,type=veth",
                "onboot": 1,
                "protection": 1,
                "digest": "abc123",
            }
        },
    }


def tailscale_fixture() -> dict:
    return {
        "Self": {
            "HostName": "fixture",
            "DNSName": "fixture.example.ts.net.",
            "Online": True,
        },
        "Peer": {},
    }


def test_reconcile() -> None:
    report = module.reconcile([lxc_inventory()], proxmox_fixture(), tailscale_fixture(), [], "2026-01-01T00:00:00Z")
    assert report["summary"]["DRIFT"] == 0
    assert report["summary"]["FAIL"] == 0
    assert report["summary"]["OBSERVED"] == 1

    for field, replacement in (
        ("unprivileged", 0),
        ("features", ""),
        ("lxc", []),
        ("onboot", 0),
        ("protection", 0),
    ):
        proxmox = proxmox_fixture()
        proxmox["configs"]["node/lxc/101"][field] = replacement
        report = module.reconcile([lxc_inventory()], proxmox, tailscale_fixture(), [], "2026-01-01T00:00:00Z")
        assert report["summary"]["DRIFT"] >= 1, field

    proxmox = proxmox_fixture()
    proxmox["configs"]["node/lxc/101"]["net0"] = "name=eth0,bridge=vmbr1,ip=static,type=veth"
    report = module.reconcile([lxc_inventory()], proxmox, tailscale_fixture(), [], "2026-01-01T00:00:00Z")
    checks = {item["check"] for item in report["findings"] if item["status"] == "DRIFT"}
    assert {"lxc.network.bridge", "lxc.network.ipv4"} <= checks

    report = module.reconcile([lxc_inventory()], {"resources": [], "configs": {}}, tailscale_fixture(), [], "2026-01-01T00:00:00Z")
    assert any(item["check"] == "proxmox.presence" and item["status"] == "FAIL" for item in report["findings"])

    proxmox = proxmox_fixture()
    proxmox["resources"].append({"type": "qemu", "node": "node", "vmid": 999, "name": "unknown", "status": "running"})
    report = module.reconcile([lxc_inventory()], proxmox, tailscale_fixture(), [], "2026-01-01T00:00:00Z")
    assert any(item["check"] == "proxmox.unknown_guest" and item["status"] == "FAIL" for item in report["findings"])

    proxmox = proxmox_fixture()
    proxmox["resources"][1]["name"] = "legacy-name"
    exceptions = [{"host": "fixture", "check": "proxmox.name", "actual": "legacy-name", "reason": "tracked", "issue": "#1"}]
    report = module.reconcile([lxc_inventory()], proxmox, tailscale_fixture(), exceptions, "2026-01-01T00:00:00Z")
    assert any(item["check"] == "proxmox.name" and item["status"] == "ALLOWLISTED" for item in report["findings"])

    report = module.reconcile([lxc_inventory()], proxmox_fixture(), {"Peer": {}}, [], "2026-01-01T00:00:00Z")
    assert any(item["check"] == "tailscale.identity" and item["status"] == "DRIFT" for item in report["findings"])

    template = lxc_inventory(name="seedling")
    template["kind"] = "template"
    template["metadata"]["lifecycle"] = "template"
    template["spec"]["placement"]["guest_type"] = "lxc"
    template["spec"]["workloads"] = []
    template["spec"]["identity"] = {"hostname": "seedling"}
    template["spec"].pop("lxc")
    proxmox = proxmox_fixture()
    proxmox["resources"][1].update({"name": "seedling", "status": "stopped", "template": 1})
    proxmox["configs"]["node/lxc/101"]["hostname"] = "seedling"
    report = module.reconcile([template], proxmox, {"Peer": {}}, [], "2026-01-01T00:00:00Z")
    assert report["summary"]["DRIFT"] == 0
    assert any(item["check"] == "lxc.unprivileged" and item["status"] == "OBSERVED" for item in report["findings"])


def test_qemu_onboot() -> None:
    inventory = lxc_inventory()
    inventory['kind'] = 'proxmox-qemu'
    spec = inventory['spec']
    spec.pop('lxc')
    spec['placement'].pop('ctid')
    spec['placement']['vmid'] = 101
    spec['qemu'] = {'onboot': True}
    proxmox = proxmox_fixture()
    proxmox['resources'][1]['type'] = 'qemu'
    config = proxmox['configs'].pop('node/lxc/101')
    config['scsi0'] = 'local-zfs:vm-101-disk-0,size=8G'
    proxmox['configs']['node/qemu/101'] = config
    for onboot, expected_status in ((1, 'OK'), (0, 'DRIFT')):
        config['onboot'] = onboot
        report = module.reconcile([inventory], proxmox, tailscale_fixture(), [], '2026-01-01T00:00:00Z')
        assert any(item['check'] == 'qemu.onboot' and item['status'] == expected_status
                   for item in report['findings'])
    spec.pop('qemu')
    report = module.reconcile([inventory], proxmox, tailscale_fixture(), [], '2026-01-01T00:00:00Z')
    assert not any(item['check'] == 'qemu.onboot' for item in report['findings'])


def test_generator() -> None:
    kinds = ["physical", "proxmox-node", "proxmox-qemu", "proxmox-lxc", "template", "external-device"]
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        for index, kind in enumerate(kinds):
            name = f"host-{index}"
            host = root / "hosts" / name
            host.mkdir(parents=True)
            placement = {"platform": "external"}
            if kind in {"proxmox-qemu", "proxmox-lxc", "template"}:
                placement = {"platform": "proxmox", "hypervisor": "node"}
                if kind == "proxmox-lxc":
                    placement["ctid"] = 100 + index
                else:
                    placement["vmid"] = 100 + index
            data = {
                "kind": kind,
                "metadata": {
                    "name": name,
                    "lifecycle": "template" if kind == "template" else "active",
                    "environment": "none" if kind == "template" else "lab",
                    "description": f"{kind} fixture",
                },
                "spec": {
                    "placement": placement,
                    "identity": {"hostname": name},
                    "resources": {"architecture": "amd64"},
                    "os": {"family": "linux", "distribution": "debian", "configuration": {"mode": "external"}},
                    "workloads": [] if kind == "template" else [{"name": "app", "source": "services/app", "runtime": "external", "code_source": "unknown"}],
                },
            }
            (host / "inventory.yaml").write_text(json.dumps(data))
        first = subprocess.run([str(GENERATOR), "--root", str(root)], capture_output=True, text=True)
        assert first.returncode == 0, first.stderr
        matrix = (root / "hosts/code-sources.md").read_text()
        lines = matrix.splitlines()
        header_index = next(i for i, line in enumerate(lines) if line.startswith("| Host | Lifecycle | remote |"))
        assert lines[header_index].count("|") == lines[header_index + 1].count("|") == 9
        assert "[host-0](host-0/)" in matrix
        before = (root / "hosts/README.md").read_text(), (root / "hosts/fleet.json").read_text()
        check = subprocess.run([str(GENERATOR), "--root", str(root), "--check"], capture_output=True, text=True)
        assert check.returncode == 0, check.stderr
        second = subprocess.run([str(GENERATOR), "--root", str(root)], capture_output=True, text=True)
        assert second.returncode == 0, second.stderr
        after = (root / "hosts/README.md").read_text(), (root / "hosts/fleet.json").read_text()
        assert before == after
        fleet = json.loads(after[1])
        assert fleet["host_count"] == 6
        assert fleet["workload_count"] == 5


def test_read_only_contract() -> None:
    source = RECONCILER_PATH.read_text()
    forbidden = ["pvesh set", "pvesh create", "pvesh delete", "tailscale up", "tailscale set", "tailscale logout"]
    for command in forbidden:
        assert command not in source
    assert '["tailscale", "status", "--json"]' in source
    assert '"pvesh", "get"' in source


def main() -> None:
    test_reconcile()
    test_qemu_onboot()
    test_generator()
    test_read_only_contract()
    print("fleet index and reconciliation tests passed")


if __name__ == "__main__":
    main()
