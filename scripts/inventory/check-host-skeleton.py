#!/usr/bin/env python3
"""Validate the canonical kind-aware layout of every first-class host."""

from __future__ import annotations

import argparse
import json
import re
import subprocess
import sys
from pathlib import Path
from typing import Any

ACTIVE_LIFECYCLES = {"active", "template"}
NIX_MODES = {"nixos-flake", "nix-darwin-flake"}
OPERABLE_KINDS = {"physical", "proxmox-node", "proxmox-qemu", "proxmox-lxc", "template"}
CHECK_MUTATION = re.compile(
    r"\b(?:mkdir|touch|install|cp|mv|rm\s+-[a-zA-Z]*r|"
    r"systemctl\s+(?:start|restart|enable|disable)|"
    r"pct\s+(?:set|start|stop|destroy)|qm\s+(?:set|start|stop|destroy))\b"
)
# An installer script called only to verify is read-only; any other mode stays refused.
VERIFY_ONLY_CALL = re.compile(r"\binstall[\w-]*\.sh[\"']?\s+--verify(?=\s*(?:$|[;&|]))")


def load_yaml(path: Path) -> dict[str, Any]:
    result = subprocess.run(
        ["yq", "-o=json", str(path)], check=True, capture_output=True, text=True
    )
    value = json.loads(result.stdout)
    if not isinstance(value, dict):
        raise ValueError(f"inventory is not a mapping: {path}")
    return value


def relative_entrypoint(value: object) -> str | None:
    if not isinstance(value, str) or value.startswith("repo://"):
        return None
    return value


def check_host(host_dir: Path, inventory: dict[str, Any]) -> list[str]:
    errors: list[str] = []
    host = host_dir.name
    kind = str(inventory.get("kind", ""))
    metadata = inventory.get("metadata") or {}
    spec = inventory.get("spec") or {}
    lifecycle = str(metadata.get("lifecycle", ""))
    os_config = ((spec.get("os") or {}).get("configuration") or {})
    mode = str(os_config.get("mode", ""))
    workloads = spec.get("workloads") or []
    management = spec.get("management") or {}

    for required in ("inventory.yaml", "README.md"):
        if not (host_dir / required).is_file():
            errors.append(f"MISSING_REQUIRED {host}/{required}")

    if lifecycle in ACTIVE_LIFECYCLES and not (host_dir / "runbook.md").is_file():
        errors.append(f"MISSING_RUNBOOK {host}/runbook.md lifecycle={lifecycle}")

    configuration = host_dir / "configuration.nix"
    hardware = host_dir / "hardware-configuration.nix"
    if configuration.exists() and mode not in NIX_MODES:
        errors.append(f"FORBIDDEN_NIX_CONFIG {configuration} mode={mode}")
    if mode in NIX_MODES and not configuration.is_file():
        errors.append(f"MISSING_NIX_CONFIG {configuration} mode={mode}")
    if hardware.exists() and mode != "nixos-flake":
        errors.append(f"FORBIDDEN_HARDWARE_CONFIG {hardware} mode={mode}")
    if mode == "nixos-flake" and not hardware.is_file():
        errors.append(f"MISSING_HARDWARE_CONFIG {hardware}")

    declared_services: set[str] = set()
    for workload in workloads:
        if not isinstance(workload, dict):
            continue
        name = workload.get("name")
        source = workload.get("source")
        expected = f"services/{name}"
        if source != expected:
            errors.append(
                f"WORKLOAD_SOURCE {host}:{name} actual={source!r} expected={expected!r}"
            )
            continue
        declared_services.add(str(name))
        if not (host_dir / expected).is_dir():
            errors.append(f"MISSING_SERVICE_DIR {host}/{expected}")

    services_dir = host_dir / "services"
    if services_dir.exists():
        actual_services = {
            path.name for path in services_dir.iterdir() if path.is_dir() and not path.name.startswith(".")
        }
        for undeclared in sorted(actual_services - declared_services):
            errors.append(f"UNDECLARED_SERVICE_DIR {host}/services/{undeclared}")
        if not declared_services and not actual_services:
            errors.append(f"EMPTY_CAPABILITY_DIR {host}/services")

    for operation in ("provisioning", "apply", "check"):
        contract = management.get(operation)
        if not isinstance(contract, dict):
            continue
        entrypoint = relative_entrypoint(contract.get("entrypoint"))
        if entrypoint and entrypoint.startswith("scripts/"):
            target = host_dir / entrypoint
            if not target.is_file():
                errors.append(f"MISSING_ENTRYPOINT {host}/{entrypoint}")
            elif not target.stat().st_mode & 0o111:
                errors.append(f"NON_EXECUTABLE_ENTRYPOINT {host}/{entrypoint}")

    check = management.get("check") or {}
    check_entrypoint = relative_entrypoint(check.get("entrypoint"))
    if check_entrypoint:
        check_path = host_dir / check_entrypoint
        if check_path.is_file():
            for number, line in enumerate(check_path.read_text().splitlines(), start=1):
                stripped = line.strip()
                if stripped.startswith(("#", "echo ", "printf ", "log ")):
                    continue
                if CHECK_MUTATION.search(VERIFY_ONLY_CALL.sub("", stripped)):
                    errors.append(
                        f"MUTATING_CHECK {host}/{check_entrypoint}:{number} {stripped!r}"
                    )
    if lifecycle in ACTIVE_LIFECYCLES and kind in OPERABLE_KINDS:
        command = check.get("command")
        entrypoint = check.get("entrypoint")
        if command == "just inventory-validate" or entrypoint == "repo://scripts/inventory/validate-host-inventory.py":
            errors.append(f"STATIC_ONLY_CHECK {host} kind={kind} lifecycle={lifecycle}")

    return errors


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    args = parser.parse_args()
    root = args.root.resolve()
    failures: list[str] = []
    try:
        inventories = sorted((root / "hosts").glob("*/inventory.yaml"))
        if not inventories:
            raise ValueError("no first-class host inventories found")
        for path in inventories:
            inventory = load_yaml(path)
            host_errors = check_host(path.parent, inventory)
            failures.extend(host_errors)
            if not host_errors:
                print(f"OK {path.parent.name}: canonical {inventory.get('kind')} skeleton")
    except (OSError, ValueError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print(f"host skeleton check failed: {error}", file=sys.stderr)
        return 1
    if failures:
        for failure in failures:
            print(f"FAIL {failure}", file=sys.stderr)
        print(f"SUMMARY ok={len(inventories) - len({line.split()[1].split('/')[0].split(':')[0] for line in failures})} fail={len(failures)}", file=sys.stderr)
        return 1
    print(f"SUMMARY ok={len(inventories)} fail=0")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
