#!/usr/bin/env python3
"""Build a deterministic, offline, strictly serial fleet certification plan."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


def load_yaml(path: Path) -> dict[str, Any]:
    result = subprocess.run(["yq", "-o=json", str(path)], check=True, capture_output=True, text=True)
    value = json.loads(result.stdout)
    if not isinstance(value, dict):
        raise ValueError(f"inventory is not a mapping: {path}")
    return value


def object_id(data: dict[str, Any]) -> int | None:
    placement = (data.get("spec") or {}).get("placement") or {}
    value = placement.get("vmid", placement.get("ctid"))
    return int(value) if value is not None else None


def certification_mode(data: dict[str, Any], policy: dict[str, Any]) -> str:
    lifecycle = str((data.get("metadata") or {}).get("lifecycle"))
    if lifecycle in {"retired", "missing"}:
        return "negative-contract"
    kind = str(data.get("kind"))
    try:
        return str(policy["kind_modes"][kind])
    except KeyError as error:
        raise ValueError(f"unsupported certification kind: {kind}") from error


def secret_providers(secrets: dict[str, Any]) -> list[dict[str, Any]]:
    """Every declared secret source, historical single form or providers list."""
    entries = secrets.get("providers")
    if not isinstance(entries, list):
        entries = [] if secrets.get("provider") in (None, "none") else [secrets]
    return [{"provider": entry.get("provider"), "manifest": entry.get("manifest")} for entry in entries if isinstance(entry, dict)]


def matrix_row(path: Path, data: dict[str, Any], policy: dict[str, Any]) -> dict[str, Any]:
    metadata = data.get("metadata") or {}
    spec = data.get("spec") or {}
    placement = spec.get("placement") or {}
    backup = spec.get("backup") or {}
    secrets = spec.get("secrets") or {}
    mode = certification_mode(data, policy)
    name = str(metadata["name"])
    backup_required = bool(backup.get("required"))
    backup_configured = bool(backup.get("configured"))
    blocker: str | None = None
    result = "PENDING"
    if mode == "negative-contract":
        result = "N/A"
    elif backup_required and not backup_configured:
        blocker = policy.get("blocked_restore_hosts", {}).get(name, "backup-required-unconfigured")
        result = "BLOCKED"
    override = policy.get("result_overrides", {}).get(name, {})
    result = override.get("result", result)
    return {
        "host": name,
        "kind": data["kind"],
        "lifecycle": metadata.get("lifecycle"),
        "environment": metadata.get("environment"),
        "mode": mode,
        "hypervisor": placement.get("hypervisor"),
        "production_object_id": object_id(data),
        "storage": placement.get("storage") or (spec.get("resources") or {}).get("storage"),
        "workloads": [item.get("name") for item in spec.get("workloads") or []],
        "backup": {
            "required": backup_required,
            "configured": backup_configured,
            "strategy": backup.get("strategy"),
        },
        "secrets": {
            "required": bool(secrets.get("required")),
            "providers": secret_providers(secrets),
        },
        "blocker": override.get("blocker", blocker),
        "result": result,
        "evidence": override.get("evidence", []),
        "source": path.as_posix(),
    }


def build_matrix(root: Path, policy: dict[str, Any]) -> dict[str, Any]:
    rows = [matrix_row(path.relative_to(root), load_yaml(path), policy) for path in sorted((root / "hosts").glob("*/inventory.yaml"))]
    order = {name: index for index, name in enumerate(policy["order"])}
    rows.sort(key=lambda item: (order[item["mode"]], item["host"]))
    counts: dict[str, int] = {}
    results: dict[str, int] = {}
    for row in rows:
        counts[row["mode"]] = counts.get(row["mode"], 0) + 1
        results[row["result"]] = results.get(row["result"], 0) + 1
    candidates = [row["host"] for row in rows if row["result"] == "PENDING" and row["mode"] in {"template-clone", "lxc-reconstruction", "qemu-reconstruction"}]
    return {
        "api_version": policy["api_version"],
        "generated_from": "hosts/*/inventory.yaml",
        "serial_only": True,
        "host_count": len(rows),
        "mode_counts": counts,
        "result_counts": results,
        "recommended_first_pilot": candidates[0] if candidates else None,
        "rows": rows,
    }


def state_directory(policy: dict[str, Any]) -> Path:
    base = Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state"))
    return base / policy["state_directory"]


def active_ledger(policy: dict[str, Any]) -> dict[str, Any] | None:
    path = state_directory(policy) / "active-ledger.json"
    if not path.exists():
        return None
    value = json.loads(path.read_text())
    return value if value.get("status") not in {"CLEAN", "CLOSED"} else None


def host_plan(matrix: dict[str, Any], host: str, policy: dict[str, Any], commit: str) -> dict[str, Any]:
    matches = [row for row in matrix["rows"] if row["host"] == host]
    if not matches:
        raise ValueError(f"unknown host: {host}")
    row = matches[0]
    ledger = active_ledger(policy)
    blocked_by_ledger = ledger is not None and ledger.get("host") != host
    core = {
        "host": host,
        "commit": commit,
        "row": row,
        "test_name": f"{host}{policy['test_name_suffix']}",
        "serial_only": True,
        "active_ledger": ledger,
        "blocked_by_open_ledger": blocked_by_ledger,
        "cleanup_categories": policy["cleanup_categories"],
        "forbidden": policy["forbidden"],
        "adapter": policy.get("host_adapters", {}).get(host),
    }
    digest = hashlib.sha256(json.dumps(core, sort_keys=True, separators=(",", ":")).encode()).hexdigest()[:16]
    return {**core, "plan_hash": digest, "confirmation": f"certify:{host}:{digest}"}


def git_commit(root: Path) -> str:
    result = subprocess.run(["git", "-C", str(root), "rev-parse", "HEAD"], check=True, capture_output=True, text=True)
    return result.stdout.strip()


def render_summary(matrix: dict[str, Any]) -> str:
    lines = [
        "Fleet reconstruction certification plan",
        f"hosts={matrix['host_count']} serial_only={str(matrix['serial_only']).lower()}",
        "modes=" + " ".join(f"{key}:{value}" for key, value in sorted(matrix["mode_counts"].items())),
        "results=" + " ".join(f"{key}:{value}" for key, value in sorted(matrix["result_counts"].items())),
        f"recommended_first_pilot={matrix['recommended_first_pilot']}",
    ]
    return "\n".join(lines)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--policy", type=Path)
    parser.add_argument("--host")
    parser.add_argument("--write-matrix", action="store_true")
    parser.add_argument("--check-matrix", action="store_true")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    try:
        root = args.root.resolve()
        policy_path = args.policy or root / "scripts/inventory/fleet-certification-policy.json"
        policy = json.loads(policy_path.read_text())
        if not policy.get("serial_only") or not policy.get("forbidden", {}).get("parallel"):
            raise ValueError("certification policy must fail closed on parallel execution")
        matrix = build_matrix(root, policy)
        output: dict[str, Any] = matrix
        if args.host:
            output = host_plan(matrix, args.host, policy, git_commit(root))
            print(json.dumps(output, indent=2, sort_keys=True))
            print("DRY RUN: no SSH, Proxmox, Tailscale, Notion, secret, restore, data or Nix mutation was performed.")
        else:
            print(render_summary(matrix))
        rendered_matrix = json.dumps(matrix, indent=2, sort_keys=True) + "\n"
        matrix_path = root / policy["matrix_path"]
        if args.write_matrix:
            matrix_path.parent.mkdir(parents=True, exist_ok=True)
            matrix_path.write_text(rendered_matrix)
            print(f"matrix written: {matrix_path.relative_to(root)}")
        if args.check_matrix:
            if not matrix_path.exists() or matrix_path.read_text() != rendered_matrix:
                raise ValueError(f"generated certification matrix is stale: {matrix_path.relative_to(root)}")
            print(f"certification matrix verified: {matrix_path.relative_to(root)}")
        if args.output:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text(json.dumps(output, indent=2, sort_keys=True) + "\n")
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print(f"fleet certification plan failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
