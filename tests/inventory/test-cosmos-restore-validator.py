#!/usr/bin/env python3
"""Offline tests for the Cosmos restored-backup validator."""

from __future__ import annotations

import json
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/cosmos/services/oss/backup/validate-restored-backup.py"


def build_valid_root(root: Path) -> None:
    pb_data = root / "pb_data"
    pb_data.mkdir(parents=True)
    database = pb_data / "data.db"
    connection = sqlite3.connect(database)
    connection.execute("CREATE TABLE items (id INTEGER PRIMARY KEY)")
    connection.commit()
    connection.close()
    auxiliary = pb_data / "auxiliary.db"
    connection = sqlite3.connect(auxiliary)
    connection.execute("CREATE TABLE _params (id INTEGER PRIMARY KEY)")
    connection.commit()
    connection.close()


def run_validator(root: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(VALIDATOR), str(root)],
        capture_output=True,
        text=True,
    )


def main() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        result = run_validator(root)
        assert result.returncode == 0, result.stderr
        payload = json.loads(result.stdout)
        assert payload["status"] == "ok"
        assert payload["has_items_collection"] is True

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "pb_data" / "data.db").unlink()
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        pb_data = root / "pb_data"
        pb_data.mkdir(parents=True)
        connection = sqlite3.connect(pb_data / "data.db")
        connection.execute("CREATE TABLE users (id INTEGER PRIMARY KEY)")
        connection.commit()
        connection.close()
        connection = sqlite3.connect(pb_data / "auxiliary.db")
        connection.execute("CREATE TABLE _params (id INTEGER PRIMARY KEY)")
        connection.commit()
        connection.close()
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "pb_data" / "data.db-wal").write_text("stale-wal")
        result = run_validator(root)
        assert result.returncode != 0

    print("Cosmos restored-backup validator tests passed")


if __name__ == "__main__":
    main()
