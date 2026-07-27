#!/usr/bin/env python3
"""Validate an isolated Dahlia Imagia restore without starting production state."""

from __future__ import annotations

import argparse
import json
import shutil
import sqlite3
import tempfile
from pathlib import Path

REQUIRED_TABLES = {"images", "models", "ref_images"}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path, help="restored /opt/daisy-apps/imagia/.local root")
    return parser.parse_args()


def main() -> int:
    root = parse_args().root.resolve()
    database = root / "prompt-lib.db"
    comments = root / "comments.json"
    if not database.is_file():
        raise SystemExit(f"missing restored Imagia database: {database}")
    if not comments.is_file():
        raise SystemExit(f"missing restored Imagia comments file: {comments}")

    # Restic captures the live SQLite WAL set. Validate on a private copy so
    # SQLite may replay/checkpoint it without modifying restored evidence.
    with tempfile.TemporaryDirectory(prefix="imagia-restore-validation-") as tmp:
        staging = Path(tmp)
        for source in root.glob("prompt-lib.db*"):
            if source.is_file():
                shutil.copy2(source, staging / source.name)
        connection = sqlite3.connect(staging / "prompt-lib.db")
        try:
            assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
            tables = {
                row[0]
                for row in connection.execute(
                    "SELECT name FROM sqlite_master WHERE type = 'table'"
                )
            }
            missing = sorted(REQUIRED_TABLES - tables)
            assert not missing, f"missing Imagia tables: {', '.join(missing)}"
            counts = {
                table: connection.execute(f'SELECT count(*) FROM "{table}"').fetchone()[0]
                for table in sorted(REQUIRED_TABLES)
            }
        finally:
            connection.close()

    payload = json.loads(comments.read_text())
    assert isinstance(payload, dict), "comments.json must contain an object"
    assert isinstance(payload.get("version"), int), "comments.json version must be an integer"
    assert isinstance(payload.get("items"), list), "comments.json items must be a list"

    print(
        json.dumps(
            {
                "status": "ok",
                "counts": counts,
                "comments": len(payload["items"]),
                "wal_present": (root / "prompt-lib.db-wal").is_file(),
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
