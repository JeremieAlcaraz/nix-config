#!/usr/bin/env python3
"""Validate an isolated Calendula reminderd backup restore."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sqlite3


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    root = args.root.resolve()
    database = root / "reminders.sqlite"
    manifest_path = root / "manifest.json"
    if not database.is_file() or not manifest_path.is_file():
        raise SystemExit("restored database or manifest is missing")

    manifest = json.loads(manifest_path.read_text())
    connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
    try:
        integrity = connection.execute("PRAGMA integrity_check").fetchone()[0]
        tables = [
            row[0]
            for row in connection.execute(
                "SELECT name FROM sqlite_master WHERE type = ? ORDER BY name", ("table",)
            )
        ]
        page_count = connection.execute("PRAGMA page_count").fetchone()[0]
    finally:
        connection.close()

    assert integrity == "ok"
    assert "reminders" in tables
    assert manifest["database"] == "reminders.sqlite"
    assert manifest["integrity"] == "ok"
    assert manifest["table_count"] == len(tables)
    assert manifest["page_count"] == page_count
    assert manifest["size_bytes"] == database.stat().st_size

    print(
        json.dumps(
            {
                "status": "ok",
                "integrity": integrity,
                "tables": tables,
                "table_count": len(tables),
                "page_count": page_count,
                "size_bytes": database.stat().st_size,
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
