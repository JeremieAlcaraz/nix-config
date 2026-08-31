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
assert document["format"] == 1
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
print(json.dumps({"status": "ok", "databases": databases}, sort_keys=True))
