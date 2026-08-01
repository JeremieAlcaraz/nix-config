#!/usr/bin/env python3
"""Validate an isolated Gardenia Twenty backup without importing or starting it."""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import subprocess


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path, help="restored Twenty backup-source root")
    parser.add_argument("--pg-restore", default="pg_restore")
    return parser.parse_args()


def parse_manifest(path: Path) -> dict[str, str]:
    values: dict[str, str] = {}
    for raw in path.read_text().splitlines():
        if not raw or "=" not in raw:
            continue
        key, value = raw.split("=", 1)
        values[key] = value
    return values


def main() -> int:
    args = parse_args()
    root = args.root.resolve()
    manifest_path = root / "metadata" / "backup-manifest.txt"
    dump = root / "db" / "default.dump"
    schema = root / "db" / "default-schema.sql"
    storage = root / "server-local-storage"

    for required in (manifest_path, dump, schema):
        if not required.is_file():
            raise SystemExit(f"missing restored file: {required}")
    if not storage.is_dir():
        raise SystemExit(f"missing restored directory: {storage}")
    if dump.stat().st_size == 0 or schema.stat().st_size == 0:
        raise SystemExit("empty PostgreSQL dump or schema")

    manifest = parse_manifest(manifest_path)
    assert manifest.get("app") == "twenty"
    assert manifest.get("host") == "gardenia"
    assert manifest.get("db_name") == "default"
    assert manifest.get("source") == "transaction-safe-pg-dump-plus-server-local-storage"
    assert re.fullmatch(r"\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z", manifest.get("created_at", ""))

    listing = subprocess.run(
        [args.pg_restore, "--list", str(dump)],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    assert "TABLE" in listing
    assert "TABLE DATA" in listing
    assert "CREATE TABLE" in schema.read_text()

    forbidden = list(root.rglob(".env")) + list(root.rglob("*.env"))
    assert not forbidden, f"environment files reached backup: {forbidden}"

    storage_files = sum(1 for path in storage.rglob("*") if path.is_file())
    print(
        "{"
        f'"status":"ok","dump_bytes":{dump.stat().st_size},'
        f'"schema_bytes":{schema.stat().st_size},"storage_files":{storage_files}'
        "}"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
