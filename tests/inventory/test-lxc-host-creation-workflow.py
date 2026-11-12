#!/usr/bin/env python3
from __future__ import annotations

import argparse
import importlib.util
import json
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PLANNER = ROOT / "ops/proxmox/lxc-app-host/plan-new-host.py"
SCAFFOLD = ROOT / "ops/proxmox/lxc-app-host/scaffold.sh"

spec = importlib.util.spec_from_file_location("lxc_host_planner", PLANNER)
assert spec and spec.loader
planner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(planner)


def args(**overrides: object) -> argparse.Namespace:
    values: dict[str, object] = {
        "host": "amaryllis",
        "workload": "example-api",
        "port": 8080,
        "ctid": None,
        "hypervisor": "daisy",
        "environment": "production",
        "runtime": "native-systemd",
        "code_source": "remote",
        "cores": 2,
        "memory_mb": 2048,
        "swap_mb": 512,
        "disk_gb": 24,
        "onboot": "auto",
        "protection": "false",
        "os_template": planner.DEFAULT_TEMPLATE,
    }
    values.update(overrides)
    return argparse.Namespace(**values)


def proxmox() -> dict:
    return {
        "resources": [
            {"type": "node", "node": "daisy"},
            {"type": "node", "node": "crocus"},
            {"type": "lxc", "node": "daisy", "vmid": 132, "name": "anemone"},
        ],
        "templates": [{"volid": planner.DEFAULT_TEMPLATE}],
    }


def tailscale() -> dict:
    return {"Self": {"HostName": "marigold"}, "Peer": {}}


def write_inventory(root: Path, name: str = "existing", ctid: int = 120) -> None:
    host = root / "hosts" / name
    host.mkdir(parents=True)
    data = {
        "metadata": {"name": name},
        "spec": {"placement": {"ctid": ctid}},
    }
    (host / "inventory.yaml").write_text(json.dumps(data))


def expect_failure(root: Path, namespace: argparse.Namespace, prox: dict, ts: dict, notion: dict | None = None) -> str:
    try:
        planner.build_plan(namespace, root, prox, ts, notion or {})
    except ValueError as error:
        return str(error)
    raise AssertionError("expected planning failure")


def main() -> None:
    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        write_inventory(root)
        plan = planner.build_plan(args(), root, proxmox(), tailscale(), {})
        assert plan["placement"]["hypervisor"] == "daisy"
        assert plan["placement"]["ctid"] == 133
        assert plan["lxc"]["onboot"] is True
        assert plan["lxc"]["protection"] is False
        assert plan["classification"] == "durable"
        assert plan["read_only"] is True
        assert plan["code_source"] == "remote"
        assert "--code-source remote" in plan["commands"]["scaffold_dry_run"]
        deployed = planner.build_plan(args(code_source="deployed"), root, proxmox(), tailscale(), {})
        assert deployed["code_source"] == "deployed"
        assert "--code-source deployed" in deployed["commands"]["scaffold_dry_run"]
        assert "--hypervisor daisy" in plan["commands"]["scaffold_dry_run"]
        assert "--cores 2" in plan["commands"]["scaffold_dry_run"]
        assert "host-provision amaryllis apply" in plan["commands"]["runtime_after_commit_and_approval"]
        assert plan["external_checks"]["notion"].startswith("not-provided")

        override = planner.build_plan(args(hypervisor="crocus", environment="sandbox"), root, proxmox(), tailscale(), {"titles": []})
        assert override["placement"]["hypervisor"] == "crocus"
        assert override["lxc"]["onboot"] is False
        assert override["external_checks"]["notion"] == "checked"

        assert "Git host identity" in expect_failure(root, args(host="existing"), proxmox(), tailscale())
        assert "declared in Git" in expect_failure(root, args(ctid=120), proxmox(), tailscale())
        assert "present in Proxmox" in expect_failure(root, args(ctid=132), proxmox(), tailscale())

        prox = proxmox()
        prox["resources"].append({"type": "lxc", "node": "daisy", "vmid": 140, "name": "amaryllis"})
        assert "Proxmox object name" in expect_failure(root, args(), prox, tailscale())

        ts = tailscale()
        ts["Peer"] = {"id": {"HostName": "amaryllis", "DNSName": "host.tailnet.example."}}
        assert "Tailscale identity" in expect_failure(root, args(), proxmox(), ts)
        assert "Notion Machines title" in expect_failure(root, args(), proxmox(), tailscale(), {"titles": ["Amaryllis"]})

        prox = proxmox()
        prox["templates"] = [{"volid": "local:vztmpl/other.tar.zst"}]
        missing_template = planner.build_plan(args(), root, prox, tailscale(), {})
        assert missing_template["external_checks"]["os_template"] == "download-required"

    with tempfile.TemporaryDirectory() as temp:
        root = Path(temp)
        command = [
            str(SCAFFOLD), "--host", "amaryllis", "--workload", "example-api",
            "--ctid", "140", "--hypervisor", "daisy", "--port", "8080",
            "--service", "minimal", "--environment", "sandbox", "--runtime", "native-systemd",
            "--onboot", "false", "--protection", "true",
            "--cores", "2", "--memory-mb", "2048", "--swap-mb", "512",
            "--disk-gb", "24", "--mode", "apply", "--root", str(root),
        ]
        result = subprocess.run(command, capture_output=True, text=True)
        assert result.returncode == 0, result.stderr
        inventory = root / "hosts/amaryllis/inventory.yaml"
        assert inventory.is_file()
        assert subprocess.run(["yq", "-e", '.spec.placement.hypervisor == "daisy"', str(inventory)], stdout=subprocess.DEVNULL).returncode == 0
        assert subprocess.run(["yq", "-e", '.spec.workloads[0].source == "services/example-api"', str(inventory)], stdout=subprocess.DEVNULL).returncode == 0
        assert subprocess.run(["yq", "-e", '.spec.workloads[0].runtime == "native-systemd"', str(inventory)], stdout=subprocess.DEVNULL).returncode == 0
        assert subprocess.run(["yq", "-e", '.spec.workloads[0].code_source == "remote"', str(inventory)], stdout=subprocess.DEVNULL).returncode == 0
        assert subprocess.run(["yq", "-e", '.metadata.environment == "sandbox"', str(inventory)], stdout=subprocess.DEVNULL).returncode == 0
        assert subprocess.run(["yq", "-e", '.spec.lxc.onboot == false and .spec.lxc.protection == true', str(inventory)], stdout=subprocess.DEVNULL).returncode == 0
        assert subprocess.run(["yq", "-e", '.spec.backup.required == true and .spec.backup.configured == false', str(inventory)], stdout=subprocess.DEVNULL).returncode == 0
        assert (root / "hosts/amaryllis/services/example-api/README.md").is_file()
        assert not (root / "hosts/amaryllis/services/example-api/process-compose.yml").exists()
        assert (root / "hosts/amaryllis/scripts/check.sh").stat().st_mode & 0o111
        schema = ROOT / "schemas/host-inventory/v1.schema.json"
        schema_check = subprocess.run(["uvx", "check-jsonschema", "--schemafile", str(schema), str(inventory)], capture_output=True, text=True)
        assert schema_check.returncode == 0, schema_check.stderr
        skeleton_check = subprocess.run([str(ROOT / "scripts/inventory/check-host-skeleton.py"), "--root", str(root)], capture_output=True, text=True)
        assert skeleton_check.returncode == 0, skeleton_check.stderr

    source = PLANNER.read_text()
    for forbidden in ("pct create", "pct set", "tailscale up", "ntn api", "host-provision", "nixos-rebuild", "nix flake"):
        if forbidden == "host-provision":
            continue
        assert forbidden not in source
    assert '["tailscale", "status", "--json"]' in source
    assert '"pvesh", "get"' in source
    provision_source = (ROOT / "ops/proxmox/lxc-app-host/provision-host.sh").read_text()
    assert "LXC_TAILSCALE_AUTHKEY_FILE" in provision_source
    assert "TAILSCALE_AUTHKEY_FILE=\"$TAILSCALE_AUTHKEY_FILE\"" in provision_source
    assert "--auth-key=" not in provision_source

    print("durable LXC host creation workflow tests passed")


if __name__ == "__main__":
    main()
