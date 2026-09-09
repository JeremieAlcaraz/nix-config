#!/usr/bin/env python3
"""Validate an isolated Mimibook Review Core restore."""
import argparse
import json
from pathlib import Path
import sqlite3

parser = argparse.ArgumentParser()
parser.add_argument("root", type=Path)
args = parser.parse_args()
root = args.root.resolve()
manifest = root / "manifest.json"
if not manifest.is_file():
    raise SystemExit("missing restore manifest")
document = json.loads(manifest.read_text())
assert document["format"] in (1, 2)
assert document["service"] == "mimibook.service"
databases = document["databases"]
assert isinstance(databases, list) and databases
for name in databases:
    path = root / name
    assert path.is_file() and path.suffix == ".sqlite"
    connection = sqlite3.connect(f"file:{path}?mode=ro&immutable=1", uri=True)
    try:
        assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
        tables = connection.execute("SELECT count(*) FROM sqlite_master WHERE type='table'").fetchone()[0]
        assert tables >= 1
    finally:
        connection.close()
workspace_system = bool(document.get("workspace_system", False))
if workspace_system:
    workspace_root = root / "workspace-system"
    git_root = workspace_root / "git" / "mimibook.git"
    proposals_root = workspace_root / "workspaces"
    state_root = workspace_root / "controller-state"
    assert (git_root / "HEAD").is_file()
    assert (git_root / "config").is_file()
    assert proposals_root.is_dir()
    assert state_root.is_dir()
    for metadata in state_root.glob("prp_*.json"):
        payload = json.loads(metadata.read_text())
        assert payload["proposal_id"] == metadata.stem
        assert payload["branch"] == f"copilot/review-{metadata.stem[4:].lower()}"
print(json.dumps({"status": "ok", "databases": databases, "workspace_system": workspace_system}, sort_keys=True))
