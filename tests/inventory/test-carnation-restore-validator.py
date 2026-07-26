#!/usr/bin/env python3
"""Offline tests for the Carnation restored-backup validator."""

from __future__ import annotations

import hashlib
import json
import shutil
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/carnation/services/matrix-instagram/backup/validate-restored-backup.py"


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def build_valid_root(root: Path) -> None:
    bridge = root / "bridge" / "data"
    bridge.mkdir(parents=True)
    login = root / "meta-instagram-login"
    login.mkdir(parents=True)

    config = bridge / "config.yaml"
    config.write_text("bridge: {}\n")
    registration = bridge / "registration.yaml"
    registration.write_text("id: meta-instagram\n")
    database = bridge / "meta-instagram.db"
    connection = sqlite3.connect(database)
    connection.execute("CREATE TABLE portal (id INTEGER PRIMARY KEY)")
    connection.commit()
    connection.close()
    (login / "session.json").write_text(json.dumps({"ok": True}))
    (login / "room.json").write_text(json.dumps({"room": "!x:example"}))

    entries = []
    for path in (config, registration, database, login / "session.json", login / "room.json"):
        entries.append(
            {
                "path": str(path.relative_to(root)),
                "size_bytes": path.stat().st_size,
                "sha256": digest(path),
            }
        )
    manifest = {
        "format": 1,
        "consistency": "container-paused; sqlite-online-backup",
        "paused_seconds": 0.143,
        "file_count": len(entries),
        "total_bytes": sum(entry["size_bytes"] for entry in entries),
        "entries": entries,
    }
    (root / "manifest.json").write_text(json.dumps(manifest))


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
        assert payload["file_count"] == 5
        assert payload["sqlite_tables"] >= 1
        assert payload["login_json"] == 2

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        manifest_path = root / "manifest.json"
        manifest = json.loads(manifest_path.read_text())
        manifest["entries"][0]["sha256"] = "0" * 64
        manifest_path.write_text(json.dumps(manifest))
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "bridge" / "data" / "registration.yaml").unlink()
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        shutil.rmtree(root / "meta-instagram-login")
        (root / "meta-instagram-login").mkdir()
        manifest_path = root / "manifest.json"
        manifest = json.loads(manifest_path.read_text())
        manifest["entries"] = [e for e in manifest["entries"] if "meta-instagram-login" not in e["path"]]
        manifest["file_count"] = len(manifest["entries"])
        manifest_path.write_text(json.dumps(manifest))
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "bridge" / "data" / "meta-instagram.db-wal").write_text("stale-wal")
        result = run_validator(root)
        assert result.returncode != 0

    print("Carnation restored-backup validator tests passed")


if __name__ == "__main__":
    main()
