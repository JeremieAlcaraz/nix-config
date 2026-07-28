#!/usr/bin/env python3
"""Validate an isolated Freesia Dashboard (Homarr) appdata restore."""

from __future__ import annotations

import argparse
import json
import shutil
import sqlite3
import tempfile
from pathlib import Path

REQUIRED_TABLES = {"user", "app", "board", "integration"}


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path, help="restored /opt/daisy-apps/dashboard/appdata root")
    return parser.parse_args()


def main() -> int:
    root = parse_args().root.resolve()
    database = root / "db" / "db.sqlite"
    if not database.is_file():
        raise SystemExit(f"missing restored Homarr database: {database}")

    with tempfile.TemporaryDirectory(prefix="dashboard-restore-validation-") as tmp:
        staging = Path(tmp)
        for source in database.parent.glob("db.sqlite*"):
            if source.is_file():
                shutil.copy2(source, staging / source.name)
        connection = sqlite3.connect(staging / "db.sqlite")
        try:
            assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
            tables = {
                row[0]
                for row in connection.execute(
                    "SELECT name FROM sqlite_master WHERE type = 'table'"
                )
            }
            missing = sorted(REQUIRED_TABLES - tables)
            assert not missing, f"missing Homarr tables: {', '.join(missing)}"
            counts = {
                table: connection.execute(f'SELECT count(*) FROM "{table}"').fetchone()[0]
                for table in sorted(REQUIRED_TABLES)
            }
        finally:
            connection.close()

    print(
        json.dumps(
            {
                "status": "ok",
                "counts": counts,
                "wal_present": (root / "db" / "db.sqlite-wal").is_file(),
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
