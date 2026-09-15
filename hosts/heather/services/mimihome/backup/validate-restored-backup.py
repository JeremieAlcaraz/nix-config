#!/usr/bin/env python3
"""Validate a restored Mimihome PocketBase backup without mutating it."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path
import sqlite3

EXPECTED_APP_MIGRATIONS = {
    "1725800000_create_items.js",
    "1725800100_create_assistant_proposals.js",
    "1725800200_create_search_profiles.js",
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def database_facts(database: Path) -> dict[str, object]:
    connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
    try:
        integrity = connection.execute("PRAGMA integrity_check").fetchone()[0]
        tables = [
            row[0]
            for row in connection.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name"
            )
        ]
        counts: dict[str, int] = {}
        for table in (
            "_collections",
            "_migrations",
            "_superusers",
            "users",
            "housing_listings",
            "listing_comments",
            "search_profiles",
            "assistant_proposals",
        ):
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
                    "SELECT file FROM _migrations ORDER BY applied"
                )
            ]
        return {
            "integrity": integrity,
            "page_count": connection.execute("PRAGMA page_count").fetchone()[0],
            "table_count": len(tables),
            "counts": counts,
            "migrations": migrations,
        }
    finally:
        connection.close()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    root = args.root.resolve()
    data = root / "pocketbase"
    manifest_path = root / "manifest.json"
    database = data / "data.db"
    if not data.is_dir() or not database.is_file() or not manifest_path.is_file():
        raise SystemExit("restored pocketbase, data.db or manifest is missing")
    if any(path.is_symlink() for path in data.rglob("*")):
        raise SystemExit("restored PocketBase data contains symlinks")

    manifest = json.loads(manifest_path.read_text())
    if manifest.get("schema") != 1:
        raise SystemExit("unsupported manifest schema")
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

    facts = database_facts(database)
    expected_database = manifest["database"]
    assert facts["integrity"] == "ok"
    assert facts["page_count"] == expected_database["page_count"]
    assert facts["table_count"] == expected_database["table_count"]
    assert facts["counts"] == expected_database["counts"]
    assert sorted(facts["migrations"]) == sorted(expected_database["migrations"])
    assert EXPECTED_APP_MIGRATIONS.issubset(facts["migrations"])

    print(json.dumps({
        "status": "ok",
        "integrity": facts["integrity"],
        "file_count": len(actual_files),
        "total_bytes": total_bytes,
        "table_count": facts["table_count"],
        "counts": facts["counts"],
        "migrations": facts["migrations"],
        "source_ref": manifest["source_ref"],
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
