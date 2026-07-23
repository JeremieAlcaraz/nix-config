#!/usr/bin/env python3
"""Create an application-consistent, secret-free SQLite backup staging tree."""

from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import sqlite3
import tempfile
from datetime import datetime, timezone


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--database", default="/opt/reminderd/reminders.sqlite")
    parser.add_argument("--destination", default="/var/lib/calendula-backup/reminderd")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    source = Path(args.database)
    destination = Path(args.destination)
    if not source.is_file():
        raise SystemExit(f"missing SQLite database: {source}")

    destination.mkdir(parents=True, exist_ok=True)
    os.chmod(destination, 0o700)

    fd, temporary_name = tempfile.mkstemp(prefix=".reminders.sqlite.", dir=destination)
    os.close(fd)
    temporary = Path(temporary_name)
    target = destination / "reminders.sqlite"

    try:
        source_db = sqlite3.connect(f"file:{source}?mode=ro", uri=True)
        destination_db = sqlite3.connect(temporary)
        try:
            with destination_db:
                source_db.backup(destination_db)
            integrity = destination_db.execute("PRAGMA integrity_check").fetchone()[0]
            if integrity != "ok":
                raise RuntimeError(f"SQLite integrity check failed: {integrity}")
            page_count = destination_db.execute("PRAGMA page_count").fetchone()[0]
            table_count = destination_db.execute(
                "SELECT count(*) FROM sqlite_master WHERE type = 'table'"
            ).fetchone()[0]
        finally:
            destination_db.close()
            source_db.close()

        os.chmod(temporary, 0o600)
        os.replace(temporary, target)
        manifest = {
            "created_at": datetime.now(timezone.utc).isoformat(),
            "database": target.name,
            "integrity": "ok",
            "page_count": page_count,
            "table_count": table_count,
            "size_bytes": target.stat().st_size,
        }
        manifest_path = destination / "manifest.json"
        manifest_path.write_text(json.dumps(manifest, sort_keys=True) + "\n")
        os.chmod(manifest_path, 0o600)
        print(
            f"prepared SQLite backup: path={target} size_bytes={manifest['size_bytes']} "
            f"tables={table_count} integrity=ok"
        )
    finally:
        temporary.unlink(missing_ok=True)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
