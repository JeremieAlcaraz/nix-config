#!/usr/bin/env python3
"""Validate an isolated Hyacinth Hermes runtime restore without starting it."""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import sqlite3


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path, help="restored hermes-runtime snapshot root")
    return parser.parse_args()


def main() -> int:
    root = parse_args().root.resolve()

    state_db = next(root.rglob("state.db"), None)
    if state_db is None:
        raise SystemExit("missing restored state.db")
    user_md = next(root.rglob("memories/USER.md"), None)
    if user_md is None:
        raise SystemExit("missing restored memories/USER.md")
    sessions_json = next(root.rglob("sessions/sessions.json"), None)
    if sessions_json is None:
        raise SystemExit("missing restored sessions/sessions.json")
    auth_json = next(root.rglob("auth.json"), None)
    if auth_json is None:
        raise SystemExit("missing restored auth.json")
    env_file = next(root.rglob(".env"), None)
    if env_file is None:
        raise SystemExit("missing restored .env")
    config_yaml = next(root.rglob("config.yaml"), None)
    if config_yaml is None:
        raise SystemExit("missing restored config.yaml")

    connection = sqlite3.connect(f"file:{state_db}?mode=ro&immutable=1", uri=True)
    try:
        integrity = connection.execute("PRAGMA integrity_check").fetchone()[0]
    finally:
        connection.close()
    if integrity != "ok":
        raise SystemExit(f"restored state.db failed integrity check: {integrity}")

    for extra_db in ("kanban.db", "verification_evidence.db", "response_store.db"):
        found = next(root.rglob(extra_db), None)
        if found is None:
            raise SystemExit(f"missing restored {extra_db}")
        conn = sqlite3.connect(f"file:{found}?mode=ro&immutable=1", uri=True)
        try:
            result = conn.execute("PRAGMA integrity_check").fetchone()[0]
        finally:
            conn.close()
        if result != "ok":
            raise SystemExit(f"restored {extra_db} failed integrity check: {result}")

    sessions = json.loads(sessions_json.read_text())
    auth = json.loads(auth_json.read_text())
    if not isinstance(sessions, (dict, list)):
        raise SystemExit("restored sessions.json has unexpected shape")
    if not isinstance(auth, dict):
        raise SystemExit("restored auth.json has unexpected shape")

    print(
        json.dumps(
            {
                "status": "ok",
                "state_db_integrity": integrity,
                "user_memory_bytes": user_md.stat().st_size,
                "sessions_present": True,
                "auth_keys": len(auth) if isinstance(auth, dict) else None,
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
