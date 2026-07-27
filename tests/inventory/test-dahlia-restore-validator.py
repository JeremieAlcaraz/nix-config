#!/usr/bin/env python3
"""Offline tests for the Dahlia restored-backup validator."""

from __future__ import annotations

import json
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/dahlia/services/imagia/backup/validate-restored-backup.py"


def build_valid_root(root: Path) -> None:
    root.mkdir(parents=True)
    connection = sqlite3.connect(root / "prompt-lib.db")
    connection.execute("PRAGMA journal_mode=WAL")
    connection.execute("CREATE TABLE images (id TEXT PRIMARY KEY)")
    connection.execute("CREATE TABLE models (id INTEGER PRIMARY KEY)")
    connection.execute("CREATE TABLE ref_images (id TEXT PRIMARY KEY)")
    connection.commit()
    connection.close()
    (root / "comments.json").write_text(json.dumps({"version": 1, "items": []}))


def run(root: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run([sys.executable, str(VALIDATOR), str(root)], capture_output=True, text=True)


def main() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / ".local"
        build_valid_root(root)
        result = run(root)
        assert result.returncode == 0, result.stderr
        assert json.loads(result.stdout)["status"] == "ok"

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / ".local"
        build_valid_root(root)
        (root / "prompt-lib.db").unlink()
        assert run(root).returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / ".local"
        build_valid_root(root)
        (root / "comments.json").write_text("[]")
        assert run(root).returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / ".local"
        root.mkdir(parents=True)
        connection = sqlite3.connect(root / "prompt-lib.db")
        connection.execute("CREATE TABLE images (id TEXT PRIMARY KEY)")
        connection.commit()
        connection.close()
        (root / "comments.json").write_text(json.dumps({"version": 1, "items": []}))
        assert run(root).returncode != 0

    print("Dahlia restored-backup validator tests passed")


if __name__ == "__main__":
    main()
