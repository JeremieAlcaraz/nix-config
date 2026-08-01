#!/usr/bin/env python3
"""Offline tests for the Fuchsia restored-backup validator."""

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
VALIDATOR = ROOT / "hosts/fuchsia/services/matrix-meta/backup/validate-restored-backup.py"


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def build_valid_root(root: Path) -> None:
    rocks = root / "tuwunel-data"
    rocks.mkdir(parents=True)
    (rocks / "CURRENT").write_text("MANIFEST-000001\n")
    (rocks / "MANIFEST-000001").write_bytes(b"fixture-manifest")
    (rocks / "000001.sst").write_bytes(b"fixture-sst")

    appservices = root / "appservices"
    appservices.mkdir(parents=True)
    (appservices / "meta.yaml").write_text("id: meta\n")

    bridge = root / "bridge" / "data"
    bridge.mkdir(parents=True)
    config = bridge / "config.yaml"
    config.write_text("bridge: {}\n")
    registration = bridge / "registration.yaml"
    registration.write_text("id: meta\n")
    database = bridge / "meta.db"
    connection = sqlite3.connect(database)
    connection.execute("CREATE TABLE portal (id INTEGER PRIMARY KEY)")
    connection.commit()
    connection.close()

    login = root / "meta-login"
    login.mkdir(parents=True)
    (login / "session.json").write_text(json.dumps({"ok": True}))
    (login / "account.json").write_text(json.dumps({"account": "fixture"}))

    entries = []
    for path in (
        rocks / "CURRENT",
        rocks / "MANIFEST-000001",
        rocks / "000001.sst",
        appservices / "meta.yaml",
        config,
        registration,
        database,
        login / "session.json",
        login / "account.json",
    ):
        entries.append(
            {
                "path": str(path.relative_to(root)),
                "size_bytes": path.stat().st_size,
                "sha256": digest(path),
            }
        )
    manifest = {
        "format": 1,
        "consistency": "containers-paused; sqlite-online-backup",
        "paused_seconds": 0.762,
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
        assert payload["file_count"] == 9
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
        shutil.rmtree(root / "tuwunel-data")
        (root / "tuwunel-data").mkdir()
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        shutil.rmtree(root / "meta-login")
        (root / "meta-login").mkdir()
        manifest_path = root / "manifest.json"
        manifest = json.loads(manifest_path.read_text())
        manifest["entries"] = [e for e in manifest["entries"] if "meta-login" not in e["path"]]
        manifest["file_count"] = len(manifest["entries"])
        manifest_path.write_text(json.dumps(manifest))
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "bridge" / "data" / "meta.db-wal").write_text("stale-wal")
        result = run_validator(root)
        assert result.returncode != 0

    print("Fuchsia restored-backup validator tests passed")


if __name__ == "__main__":
    main()
