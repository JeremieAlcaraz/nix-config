#!/usr/bin/env python3
from __future__ import annotations

import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/calendula/services/mimiremind/backup/validate-restored-backup.py"


def fixture(root: Path) -> None:
    database = root / "reminders.sqlite"
    connection = sqlite3.connect(database)
    connection.execute("create table reminders(id text primary key, at text, text text, channels text, status text)")
    connection.execute("insert into reminders values ('fixture','2099-01-01T00:00:00Z','fixture','[]','scheduled')")
    connection.commit()
    page_count = connection.execute("PRAGMA page_count").fetchone()[0]
    table_count = connection.execute("select count(*) from sqlite_master where type='table'").fetchone()[0]
    connection.close()
    (root / "manifest.json").write_text(json.dumps({
        "created_at": "2026-07-26T00:00:00Z",
        "database": "reminders.sqlite",
        "integrity": "ok",
        "page_count": page_count,
        "table_count": table_count,
        "size_bytes": database.stat().st_size,
    }) + "\n")


def run(root: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run([str(VALIDATOR), str(root)], capture_output=True, text=True)


def main() -> None:
    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary)
        fixture(root)
        result = run(root)
        assert result.returncode == 0, result.stderr
        payload = json.loads(result.stdout)
        assert payload["status"] == "ok"
        assert payload["tables"] == ["reminders"]

        manifest = json.loads((root / "manifest.json").read_text())
        manifest["size_bytes"] += 1
        (root / "manifest.json").write_text(json.dumps(manifest))
        assert run(root).returncode != 0

    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary)
        root.mkdir(exist_ok=True)
        assert run(root).returncode != 0

    print("Calendula restored-backup validator tests passed")


if __name__ == "__main__":
    main()
