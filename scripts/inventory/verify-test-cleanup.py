#!/usr/bin/env python3
"""Verify that a serial certification row owns no remaining temporary resource."""

from __future__ import annotations

import argparse
import json
import os
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


def default_state_dir() -> Path:
    return Path(os.environ.get("XDG_STATE_HOME", Path.home() / ".local/state")) / "infra/fleet-certification"


def identifiers(values: list[Any]) -> set[str]:
    result: set[str] = set()
    for value in values:
        if isinstance(value, dict):
            identifier = value.get("id") or value.get("device_id") or value.get("name") or value.get("path")
            if identifier is not None:
                result.add(str(identifier))
        elif value is not None:
            result.add(str(value))
    return result


def remaining_resources(ledger: dict[str, Any], observed: dict[str, Any]) -> dict[str, list[str]]:
    remaining: dict[str, list[str]] = {}
    owned = ledger.get("owned_resources") or {}
    for category, resources in owned.items():
        expected_absent = identifiers(resources or [])
        currently_present = identifiers((observed.get("resources") or {}).get(category) or [])
        found = sorted(expected_absent.intersection(currently_present))
        if found:
            remaining[category] = found
    return remaining


def mark_clean(path: Path, ledger: dict[str, Any], state_dir: Path) -> Path:
    ledger["status"] = "CLEAN"
    ledger["cleaned_at"] = datetime.now(timezone.utc).replace(microsecond=0).isoformat()
    history = state_dir / "history"
    history.mkdir(parents=True, exist_ok=True)
    destination = history / f"{ledger['cleaned_at'].replace(':', '').replace('+00:00', 'Z')}-{ledger['host']}.json"
    temporary = history / f".{destination.name}.tmp-{os.getpid()}"
    temporary.write_text(json.dumps(ledger, indent=2, sort_keys=True) + "\n")
    temporary.chmod(0o600)
    os.replace(temporary, destination)
    path.unlink(missing_ok=True)
    return destination


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--host")
    parser.add_argument("--ledger", type=Path)
    parser.add_argument("--observed-file", type=Path)
    parser.add_argument("--mark-clean", action="store_true")
    parser.add_argument("--state-dir", type=Path, default=default_state_dir())
    args = parser.parse_args()
    try:
        ledger_path = args.ledger or args.state_dir / "active-ledger.json"
        if not ledger_path.exists():
            print("cleanup gate passed: no active certification ledger")
            return 0
        ledger = json.loads(ledger_path.read_text())
        if args.host and ledger.get("host") != args.host:
            raise ValueError(f"active ledger belongs to {ledger.get('host')}, not {args.host}")
        if ledger.get("status") == "CLEAN":
            print(f"cleanup gate passed: {ledger.get('host')} already clean")
            return 0
        if not args.observed_file:
            raise ValueError("active cleanup verification requires --observed-file from the reviewed collector")
        observed = json.loads(args.observed_file.read_text())
        if observed.get("host") not in {None, ledger.get("host")}:
            raise ValueError("observed cleanup document belongs to another host")
        remaining = remaining_resources(ledger, observed)
        if remaining:
            print(json.dumps({"status": "CLEANUP-BLOCKED", "host": ledger.get("host"), "remaining": remaining}, indent=2), file=sys.stderr)
            return 1
        if args.mark_clean:
            destination = mark_clean(ledger_path, ledger, args.state_dir)
            print(f"cleanup gate passed and ledger archived: {destination}")
        else:
            print(f"cleanup gate passed: no owned resource remains for {ledger.get('host')}")
    except (OSError, ValueError, KeyError, json.JSONDecodeError) as error:
        print(f"cleanup gate failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
