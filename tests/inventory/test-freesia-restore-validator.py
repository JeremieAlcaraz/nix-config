#!/usr/bin/env python3
"""Offline tests for the Freesia restored-backup validator."""

from __future__ import annotations

import json
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/freesia/services/dashboard/backup/validate-restored-backup.py"


def build_valid_root(root: Path) -> None:
    db_dir = root / "db"
    db_dir.mkdir(parents=True)
    connection = sqlite3.connect(db_dir / "db.sqlite")
    for table in ("user", "app", "board", "integration"):
        connection.execute(f"CREATE TABLE {table} (id TEXT PRIMARY KEY)")
    connection.commit()
    connection.close()


def run(root: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run([sys.executable, str(VALIDATOR), str(root)], capture_output=True, text=True)


def main() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "appdata"
        build_valid_root(root)
        result = run(root)
        assert result.returncode == 0, result.stderr
        payload = json.loads(result.stdout)
        assert payload["status"] == "ok"
        assert payload["counts"]["board"] == 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "appdata"
        build_valid_root(root)
        (root / "db" / "db.sqlite").unlink()
        assert run(root).returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "appdata"
        db_dir = root / "db"
        db_dir.mkdir(parents=True)
        connection = sqlite3.connect(db_dir / "db.sqlite")
        connection.execute("CREATE TABLE user (id TEXT PRIMARY KEY)")
        connection.commit()
        connection.close()
        assert run(root).returncode != 0

    print("Freesia restored-backup validator tests passed")


if __name__ == "__main__":
    main()
