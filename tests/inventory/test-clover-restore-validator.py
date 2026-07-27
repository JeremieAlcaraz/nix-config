#!/usr/bin/env python3
"""Offline tests for the Clover restored-backup validator."""

from __future__ import annotations

import hashlib
import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/clover/services/cliproxyapi/backup/validate-restored-backup.py"


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def build_valid_root(root: Path) -> None:
    auth = root / "auth"
    auth.mkdir(parents=True)
    config = root / "config.yaml"
    config.write_text(
        'host: "0.0.0.0"\n'
        "port: 9768\n"
        'auth-dir: "/var/lib/cliproxyapi/auth"\n'
        "api-keys:\n"
        '  - "cpa_fixture"\n'
    )
    auth_file = auth / "codex-fixture.json"
    auth_file.write_text(json.dumps({"ok": True}))

    entries = [
        {
            "path": "config.yaml",
            "size_bytes": config.stat().st_size,
            "sha256": digest(config),
            "kind": "yaml-config",
        },
        {
            "path": "auth/codex-fixture.json",
            "size_bytes": auth_file.stat().st_size,
            "sha256": digest(auth_file),
            "kind": "json-auth",
        },
    ]
    manifest = {
        "format": 1,
        "entries": entries,
        "file_count": len(entries),
        "total_bytes": sum(entry["size_bytes"] for entry in entries),
        "excluded": ["auth/logs"],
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
        assert payload["file_count"] == 2
        assert payload["json_auth"] == 1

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
        (root / "auth" / "codex-fixture.json").write_text("not-json")
        manifest_path = root / "manifest.json"
        manifest = json.loads(manifest_path.read_text())
        manifest["entries"][1]["sha256"] = digest(root / "auth" / "codex-fixture.json")
        manifest["entries"][1]["size_bytes"] = (root / "auth" / "codex-fixture.json").stat().st_size
        manifest_path.write_text(json.dumps(manifest))
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "config.yaml").write_text('host: "0.0.0.0"\nport: 9768\n')
        manifest_path = root / "manifest.json"
        manifest = json.loads(manifest_path.read_text())
        manifest["entries"][0]["sha256"] = digest(root / "config.yaml")
        manifest["entries"][0]["size_bytes"] = (root / "config.yaml").stat().st_size
        manifest_path.write_text(json.dumps(manifest))
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "auth" / "logs").mkdir()
        (root / "auth" / "logs" / "main.log").write_text("stale-log")
        result = run_validator(root)
        assert result.returncode != 0

    print("Clover restored-backup validator tests passed")


if __name__ == "__main__":
    main()
