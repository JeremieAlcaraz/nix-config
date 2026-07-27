#!/usr/bin/env python3
"""Validate a restored MimiFit PocketBase backup source without mutating it."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import sqlite3


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    root = args.root.resolve()
    data = root / "pb_data"
    manifest_path = root / "manifest.json"
    database = data / "data.db"
    if not data.is_dir() or not database.is_file() or not manifest_path.is_file():
        raise SystemExit("restored pb_data, data.db or manifest is missing")

    manifest = json.loads(manifest_path.read_text())
    expected_files = {entry["path"]: entry for entry in manifest["files"]}
    actual_files = {
        path.relative_to(data).as_posix(): path
        for path in data.rglob("*")
        if path.is_file()
    }
    assert set(actual_files) == set(expected_files), "restored file set differs from manifest"
    total_bytes = 0
    for relative, path in actual_files.items():
        expected = expected_files[relative]
        size = path.stat().st_size
        total_bytes += size
        assert size == expected["size_bytes"], f"size mismatch: {relative}"
        assert sha256(path) == expected["sha256"], f"checksum mismatch: {relative}"
    assert len(actual_files) == manifest["file_count"]
    assert total_bytes == manifest["total_bytes"]

    connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
    try:
        integrity = connection.execute("PRAGMA integrity_check").fetchone()[0]
        tables = [
            row[0]
            for row in connection.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name"
            )
        ]
        counts = {}
        for table in ("_collections", "_migrations", "_superusers", "users"):
            if table in tables:
                quoted = '"' + table.replace('"', '""') + '"'
                counts[table] = connection.execute(
                    f"SELECT count(*) FROM {quoted}"
                ).fetchone()[0]
        migrations = []
        if "_migrations" in tables:
            migrations = [
                row[0]
                for row in connection.execute(
                    "SELECT file FROM _migrations ORDER BY file"
                )
            ]
        page_count = connection.execute("PRAGMA page_count").fetchone()[0]
    finally:
        connection.close()

    expected_database = manifest["database"]
    assert integrity == "ok"
    assert expected_database["integrity"] == "ok"
    assert len(tables) == expected_database["table_count"]
    assert page_count == expected_database["page_count"]
    assert counts == expected_database["counts"]
    assert sorted(migrations) == sorted(expected_database["migrations"])
    assert "1785167741_auth_foundation.js" in migrations

    print(
        json.dumps(
            {
                "status": "ok",
                "integrity": integrity,
                "file_count": len(actual_files),
                "total_bytes": total_bytes,
                "table_count": len(tables),
                "counts": counts,
                "migrations": migrations,
                "release_id": manifest["release_id"],
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
