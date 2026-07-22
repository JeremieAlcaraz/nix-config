#!/usr/bin/env python3
"""Converge reviewed LXC onboot/protection flags without restarting containers."""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

ALLOWED_HOSTS = {
    "calendula",
    "camellia",
    "clover",
    "bellflower",
    "fuchsia",
    "larkspur",
    "carnation",
}


def load_yaml(path: Path) -> dict[str, Any]:
    result = subprocess.run(["yq", "-o=json", str(path)], check=True, capture_output=True, text=True)
    value = json.loads(result.stdout)
    if not isinstance(value, dict):
        raise ValueError(f"inventory is not a mapping: {path}")
    return value


def as_bool(value: object) -> bool:
    return str(value or "0").lower() in {"1", "true", "yes", "on"}


def flag(value: bool) -> int:
    return 1 if value else 0


def normalized_config(config: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in config.items() if key not in {"digest", "onboot", "protection"}}


class LiveBackend:
    def __init__(self, node: str, ctid: int):
        self.node = node
        self.ctid = ctid

    def _json(self, endpoint: str) -> dict[str, Any]:
        result = subprocess.run(
            [
                "ssh",
                "-o",
                "BatchMode=yes",
                f"root@{self.node}",
                "pvesh",
                "get",
                endpoint,
                "--output-format=json",
            ],
            check=True,
            capture_output=True,
            text=True,
        )
        return json.loads(result.stdout)

    def config(self) -> dict[str, Any]:
        return self._json(f"/nodes/{self.node}/lxc/{self.ctid}/config")

    def status(self) -> dict[str, Any]:
        return self._json(f"/nodes/{self.node}/lxc/{self.ctid}/status/current")

    def set_flags(self, onboot: bool, protection: bool) -> None:
        subprocess.run(
            [
                "ssh",
                "-o",
                "BatchMode=yes",
                f"root@{self.node}",
                "pct",
                "set",
                str(self.ctid),
                "--onboot",
                str(flag(onboot)),
                "--protection",
                str(flag(protection)),
            ],
            check=True,
        )


class FixtureBackend:
    def __init__(self, path: Path):
        self.path = path
        self.data = json.loads(path.read_text())

    def config(self) -> dict[str, Any]:
        return dict(self.data["config"])

    def status(self) -> dict[str, Any]:
        return dict(self.data["status"])

    def set_flags(self, onboot: bool, protection: bool) -> None:
        self.data["config"]["onboot"] = flag(onboot)
        self.data["config"]["protection"] = flag(protection)
        self.data["config"]["digest"] = "fixture-after"
        self.data["set_calls"] = int(self.data.get("set_calls", 0)) + 1
        self.path.write_text(json.dumps(self.data, indent=2, sort_keys=True) + "\n")


def evidence_document(host: str, node: str, ctid: int, desired: dict[str, bool], config: dict[str, Any], status: dict[str, Any]) -> dict[str, Any]:
    return {
        "api_version": "infra.jeremiealcaraz.com/lxc-lifecycle-evidence/v1",
        "host": host,
        "node": node,
        "ctid": ctid,
        "captured_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
        "desired": desired,
        "before": {
            "config": config,
            "status": status,
            "onboot": as_bool(config.get("onboot")),
            "protection": as_bool(config.get("protection")),
        },
    }


def write_evidence(directory: Path, document: dict[str, Any]) -> Path:
    directory.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%SZ")
    path = directory / f"{stamp}-{document['host']}-ct{document['ctid']}-before.json"
    counter = 1
    while path.exists():
        path = directory / f"{stamp}-{document['host']}-ct{document['ctid']}-before-{counter}.json"
        counter += 1
    path.write_text(json.dumps(document, indent=2, sort_keys=True) + "\n")
    return path


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", required=True)
    parser.add_argument("mode", choices=("dry-run", "check", "apply", "rollback"), nargs="?", default="dry-run")
    parser.add_argument("--confirm")
    parser.add_argument("--evidence", type=Path)
    parser.add_argument("--evidence-dir", type=Path)
    parser.add_argument("--fixture-state", type=Path)
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[3])
    args = parser.parse_args()

    try:
        if args.host not in ALLOWED_HOSTS:
            raise ValueError(f"host is outside the reviewed Crocus production scope: {args.host}")
        root = args.root.resolve()
        inventory_path = root / "hosts" / args.host / "inventory.yaml"
        inventory = load_yaml(inventory_path)
        metadata = inventory.get("metadata") or {}
        spec = inventory.get("spec") or {}
        placement = spec.get("placement") or {}
        lxc = spec.get("lxc") or {}
        if inventory.get("kind") != "proxmox-lxc" or metadata.get("environment") != "production":
            raise ValueError("inventory is not a production proxmox-lxc")
        if placement.get("hypervisor") != "crocus":
            raise ValueError(f"unexpected hypervisor: {placement.get('hypervisor')}")
        node = "crocus"
        ctid = int(placement["ctid"])
        if not isinstance(lxc.get("onboot"), bool) or not isinstance(lxc.get("protection"), bool):
            raise ValueError("inventory lifecycle flags must be booleans")
        desired = {
            "onboot": lxc["onboot"],
            "protection": lxc["protection"],
        }
        expected_state = lxc.get("expected_state", "running")

        print(f"LXC lifecycle flag plan: {args.host} (Crocus CT {ctid})")
        print(f"  desired onboot={flag(desired['onboot'])} protection={flag(desired['protection'])}")
        print("  mutation scope: onboot and protection only; no restart/start/stop")
        if args.mode == "dry-run":
            print("DRY RUN: no SSH, Proxmox, service, Tailscale or data mutation was performed.")
            return 0

        backend: LiveBackend | FixtureBackend
        backend = FixtureBackend(args.fixture_state) if args.fixture_state else LiveBackend(node, ctid)
        before_config = backend.config()
        before_status = backend.status()
        if str(before_status.get("status")) != expected_state:
            raise ValueError(f"power-state drift: actual={before_status.get('status')} expected={expected_state}")

        actual = {
            "onboot": as_bool(before_config.get("onboot")),
            "protection": as_bool(before_config.get("protection")),
        }
        if args.mode == "check":
            if actual != desired:
                print(f"lifecycle drift: actual={actual} expected={desired}", file=sys.stderr)
                return 1
            print(f"LXC lifecycle flags OK: {args.host}")
            return 0

        if args.mode == "rollback":
            if args.confirm != f"rollback:{args.host}":
                raise ValueError(f"rollback requires --confirm rollback:{args.host}")
            if not args.evidence:
                raise ValueError("rollback requires --evidence FILE")
            evidence = json.loads(args.evidence.read_text())
            if evidence.get("host") != args.host or int(evidence.get("ctid")) != ctid or evidence.get("node") != node:
                raise ValueError("rollback evidence identity does not match the target")
            desired = {
                "onboot": bool(evidence["before"]["onboot"]),
                "protection": bool(evidence["before"]["protection"]),
            }
        elif args.confirm != args.host:
            raise ValueError(f"apply requires --confirm {args.host}")

        evidence_dir = args.evidence_dir or Path.home() / ".local/state/infra/lxc-lifecycle-flags"
        document = evidence_document(args.host, node, ctid, desired, before_config, before_status)
        evidence_path = write_evidence(evidence_dir, document)
        digest = hashlib.sha256(evidence_path.read_bytes()).hexdigest()
        print(f"  evidence: {evidence_path}")
        print(f"  evidence sha256: {digest}")

        if actual != desired:
            backend.set_flags(desired["onboot"], desired["protection"])
        else:
            print("  already converged; no pct set call required")

        after_config = backend.config()
        after_status = backend.status()
        after = {
            "onboot": as_bool(after_config.get("onboot")),
            "protection": as_bool(after_config.get("protection")),
        }
        if after != desired:
            raise ValueError(f"post-apply drift: actual={after} expected={desired}")
        if normalized_config(before_config) != normalized_config(after_config):
            raise ValueError("configuration outside onboot/protection changed")
        if str(after_status.get("status")) != str(before_status.get("status")):
            raise ValueError("container power state changed")
        if int(after_status.get("uptime", 0)) < int(before_status.get("uptime", 0)):
            raise ValueError("container uptime reset; an implicit restart may have occurred")

        rollback = f"{Path(__file__).name} --host {args.host} rollback --evidence {evidence_path} --confirm rollback:{args.host}"
        print(f"LXC lifecycle flags converged: {args.host} onboot={flag(after['onboot'])} protection={flag(after['protection'])}")
        print(f"Rollback command: {rollback}")
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print(f"LXC lifecycle flags failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
