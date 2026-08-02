#!/usr/bin/env python3
"""Offline tests for the Hyacinth restored-backup validator."""

from __future__ import annotations

import json
import shutil
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/hyacinth/services/hermes-gateway/validate-restored-backup.py"


def build_valid_root(root: Path) -> None:
    snapshot = root / "var/folders/tmp/snapshot"
    (snapshot / "memories").mkdir(parents=True)
    (snapshot / "sessions").mkdir(parents=True)
    (snapshot / "memories" / "USER.md").write_text("# fixture user memory\n")
    (snapshot / "sessions" / "sessions.json").write_text(json.dumps({"s1": {"ok": True}}))
    (snapshot / "auth.json").write_text(json.dumps({"openrouter": "fixture"}))
    (snapshot / ".env").write_text("HERMES_HOME=/fixture\n")
    (snapshot / "config.yaml").write_text("model:\n  default: fixture\n")
    for name in ("state.db", "kanban.db", "verification_evidence.db", "response_store.db"):
        connection = sqlite3.connect(snapshot / name)
        connection.execute("CREATE TABLE fixture (id INTEGER PRIMARY KEY)")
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
        assert payload["state_db_integrity"] == "ok"
        assert payload["sessions_present"] is True
        assert payload["auth_keys"] == 1

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "var/folders/tmp/snapshot" / "memories" / "USER.md").unlink()
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        shutil.rmtree(root / "var/folders/tmp/snapshot" / "sessions")
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "var/folders/tmp/snapshot" / "auth.json").write_text("not json")
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        db_path = root / "var/folders/tmp/snapshot" / "state.db"
        db_path.write_bytes(b"not a sqlite database")
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "var/folders/tmp/snapshot" / "kanban.db").unlink()
        result = run_validator(root)
        assert result.returncode != 0

    print("Hyacinth restored-backup validator tests passed")


if __name__ == "__main__":
    main()
