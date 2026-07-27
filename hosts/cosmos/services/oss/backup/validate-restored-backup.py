#!/usr/bin/env python3
"""Validate an isolated Cosmos OSS Observatory data restore without starting it."""

from __future__ import annotations

import argparse
import json
import sqlite3
from pathlib import Path


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path, help="restored /opt/daisy-apps/oss/data staging root")
    return parser.parse_args()


def main() -> int:
    root = parse_args().root.resolve()
    pb_data = root / "pb_data"
    database = pb_data / "data.db"
    if not database.is_file():
        raise SystemExit(f"missing restored PocketBase database: {database}")

    connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
    try:
        assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
        table_count = connection.execute(
            "SELECT count(*) FROM sqlite_master WHERE type = 'table'"
        ).fetchone()[0]
        collections = connection.execute(
            "SELECT count(*) FROM sqlite_master WHERE type = 'table' AND name = 'items'"
        ).fetchone()[0]
    finally:
        connection.close()
    assert table_count >= 1
    assert collections == 1, "restored PocketBase database is missing the items collection"

    auxiliary = pb_data / "auxiliary.db"
    assert auxiliary.is_file(), "missing restored PocketBase auxiliary database"
    connection = sqlite3.connect(f"file:{auxiliary}?mode=ro&immutable=1", uri=True)
    try:
        assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
    finally:
        connection.close()

    assert not list(pb_data.glob("*.db-wal"))
    assert not list(pb_data.glob("*.db-shm"))

    print(
        json.dumps(
            {
                "status": "ok",
                "table_count": table_count,
                "has_items_collection": bool(collections),
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
