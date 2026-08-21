#!/usr/bin/env python3
"""Derive Daisy guest/workload ownership from first-class host inventories."""

from __future__ import annotations

import argparse
import json
import re
import shutil
import subprocess
import sys
from pathlib import Path, PurePosixPath

API_VERSION = "infra.jeremiealcaraz.com/v1"
NAME_RE = re.compile(r"^[a-z][a-z0-9-]*$")
SOURCE_RE = re.compile(r"^[A-Za-z0-9._/-]+$")


def fail(message: str) -> None:
    raise ValueError(message)


def load_yaml(path: Path) -> dict:
    result = subprocess.run(
        ["yq", "-o=json", str(path)],
        check=True,
        capture_output=True,
        text=True,
    )
    value = json.loads(result.stdout)
    if not isinstance(value, dict):
        fail(f"inventory is not a mapping: {path}")
    return value


def validate_source(source: object, inventory: Path) -> str:
    if not isinstance(source, str) or not SOURCE_RE.fullmatch(source):
        fail(f"invalid workload source in {inventory}: {source!r}")
    pure = PurePosixPath(source)
    if pure.is_absolute() or ".." in pure.parts or not pure.parts or pure.parts[0] != "services":
        fail(f"workload source must stay below services/: {inventory}: {source}")
    return source


def derive(root: Path, hypervisor: str) -> list[dict]:
    records: list[dict] = []
    for inventory in sorted((root / "hosts").glob("*/inventory.yaml")):
        data = load_yaml(inventory)
        if data.get("api_version") != API_VERSION or data.get("kind") != "proxmox-lxc":
            continue
        spec = data.get("spec") or {}
        placement = spec.get("placement") or {}
        if placement.get("hypervisor") != hypervisor:
            continue
        metadata = data.get("metadata") or {}
        if metadata.get("lifecycle") != "active":
            continue
        folder = inventory.parent.name
        host = metadata.get("name")
        if host != folder or not isinstance(host, str) or not NAME_RE.fullmatch(host):
            fail(f"active {hypervisor} inventory name/folder mismatch: {inventory}: {host!r}")
        ctid = placement.get("ctid")
        if not isinstance(ctid, int):
            fail(f"missing integer CTID in {inventory}")
        lxc = spec.get("lxc") or {}
        expected_state = lxc.get("expected_state", "running")
        if expected_state not in {"running", "stopped"}:
            fail(f"invalid expected_state in {inventory}: {expected_state!r}")
        workloads = spec.get("workloads") or []
        if not isinstance(workloads, list):
            fail(f"workloads must be an array: {inventory}")
        backup = spec.get("backup") or {}
        for workload in workloads:
            if not isinstance(workload, dict):
                fail(f"workload must be a mapping: {inventory}")
            name = workload.get("name")
            if not isinstance(name, str) or not NAME_RE.fullmatch(name):
                fail(f"invalid workload name in {inventory}: {name!r}")
            source = validate_source(workload.get("source"), inventory)
            relative_path = str(Path("hosts") / host / source)
            absolute_path = root / relative_path
            host_root = (root / "hosts" / host).resolve()
            resolved_path = absolute_path.resolve()
            if not absolute_path.is_dir():
                fail(f"declared workload source is absent: {relative_path}")
            if host_root not in resolved_path.parents:
                fail(f"declared workload source escapes its host: {relative_path}")
            records.append(
                {
                    "workload": name,
                    "host": host,
                    "ctid": ctid,
                    "expected_state": expected_state,
                    "source": source,
                    "path": relative_path,
                    "backup": backup,
                    "_data_paths": workload.get("data_paths") or [],
                }
            )
    return sorted(records, key=lambda row: (row["workload"], row["host"], row["path"]))


def backup_rows(root: Path, records: list[dict], active_only: bool) -> list[dict]:
    rows: list[dict] = []
    for record in records:
        backup = record["backup"]
        if not isinstance(backup, dict) or backup.get("configured") is not True:
            continue
        if active_only and record["expected_state"] != "running":
            continue
        configuration = backup.get("configuration")
        if not isinstance(configuration, str):
            fail(f"configured backup lacks configuration path: {record['host']}")
        same_host = [item for item in records if item["host"] == record["host"]]
        owners = [
            item
            for item in same_host
            if configuration == item["source"] or configuration.startswith(f"{item['source']}/")
        ]
        if len(owners) != 1:
            fail(f"host-level backup owner is ambiguous across workloads: {record['host']}")
        if owners[0] is not record:
            continue
        config_path = root / "hosts" / record["host"] / configuration
        if not config_path.is_file():
            fail(f"backup configuration is absent: {config_path.relative_to(root)}")
        if config_path.suffix == ".nix":
            text = config_path.read_text()
            match = re.search(r'repository\s*=\s*lib\.mkOption\s*\{.*?default\s*=\s*"([^"]+)"', text, re.DOTALL)
            repository = match.group(1) if match else None
            data_paths = record.get("_data_paths") or []
            source = data_paths[0] if data_paths else None
        else:
            config = load_yaml(config_path)
            repository = config.get("repository")
            source = config.get("source")
        if not isinstance(repository, str) or not isinstance(source, str):
            fail(f"invalid backup configuration: {config_path.relative_to(root)}")
        rows.append(
            {
                "workload": record["workload"],
                "host": record["host"],
                "ctid": record["ctid"],
                "expected_state": "active" if record["expected_state"] == "running" else "paused",
                "timer": f"{record['workload']}-restic-backup.timer",
                "service": f"{record['workload']}-restic-backup.service",
                "repository": repository,
                "source": source,
            }
        )
    return sorted(rows, key=lambda row: row["ctid"])


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parents[2])
    parser.add_argument("--hypervisor", default="daisy")
    parser.add_argument("--format", choices=("json", "tsv", "backup-tsv", "active-backup-targets"), default="json")
    args = parser.parse_args()
    if shutil.which("yq") is None:
        print("yq is required", file=sys.stderr)
        return 1
    try:
        records = derive(args.root.resolve(), args.hypervisor)
        if args.format == "json":
            public = [{key: value for key, value in row.items() if key != "backup" and not key.startswith("_")} for row in records]
            print(json.dumps(public, indent=2, sort_keys=True))
        elif args.format == "tsv":
            for row in records:
                print("\t".join(str(row[key]) for key in ("workload", "host", "path", "ctid", "expected_state")))
        elif args.format == "backup-tsv":
            for row in backup_rows(args.root.resolve(), records, active_only=False):
                print("|".join(str(row[key]) for key in ("workload", "ctid", "host", "timer", "service", "repository", "expected_state")))
        else:
            for row in backup_rows(args.root.resolve(), records, active_only=True):
                print(f"{row['host']}:{row['workload']}")
    except (ValueError, subprocess.CalledProcessError, json.JSONDecodeError) as error:
        print(f"Daisy guest index error: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
