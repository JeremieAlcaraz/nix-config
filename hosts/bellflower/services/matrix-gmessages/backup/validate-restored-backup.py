#!/usr/bin/env python3
"""Validate an isolated Bellflower Matrix backup restore without starting it."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import sqlite3


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path, help="restored matrix-gmessages staging root")
    return parser.parse_args()


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def main() -> int:
    root = parse_args().root.resolve()
    manifest_path = root / "manifest.json"
    if not manifest_path.is_file():
        raise SystemExit(f"missing restore manifest: {manifest_path}")
    manifest = json.loads(manifest_path.read_text())
    assert manifest["format"] == 1
    assert manifest["consistency"] == "containers-paused; sqlite-online-backup"
    assert manifest["file_count"] == len(manifest["entries"])
    assert 0 <= float(manifest["paused_seconds"]) <= 30

    for entry in manifest["entries"]:
        path = root / entry["path"]
        assert path.is_file(), f"missing restored file: {entry['path']}"
        assert path.stat().st_size == entry["size_bytes"], f"size mismatch: {entry['path']}"
        assert digest(path) == entry["sha256"], f"checksum mismatch: {entry['path']}"

    rocks = root / "tuwunel-data"
    assert (rocks / "CURRENT").is_file()
    assert list(rocks.glob("MANIFEST-*"))
    assert list(rocks.glob("*.sst"))

    database = root / "bridge" / "data" / "gmessages.db"
    connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
    try:
        assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
        table_count = connection.execute(
            "SELECT count(*) FROM sqlite_master WHERE type = 'table'"
        ).fetchone()[0]
    finally:
        connection.close()
    assert table_count >= 1

    appservices = list((root / "appservices").glob("*.yaml"))
    assert appservices
    assert (root / "bridge" / "data" / "config.yaml").is_file()
    assert (root / "bridge" / "data" / "registration.yaml").is_file()
    login_json = list((root / "gmessages-login").glob("*.json"))
    assert login_json
    for path in login_json:
        json.loads(path.read_text())

    assert not list((root / "bridge").rglob("*.log"))
    assert not list((root / "bridge").rglob("*.db-wal"))
    assert not list((root / "bridge").rglob("*.db-shm"))

    print(
        json.dumps(
            {
                "status": "ok",
                "file_count": manifest["file_count"],
                "total_bytes": manifest["total_bytes"],
                "paused_seconds": manifest["paused_seconds"],
                "sqlite_tables": table_count,
                "login_json": len(login_json),
                "appservices": len(appservices),
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
