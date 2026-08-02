#!/usr/bin/env python3
"""Offline tests for the Larkspur restored-backup validator."""

from __future__ import annotations

import hashlib
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/larkspur/services/matrix-core/backup/validate-restored-backup.py"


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
    for name in ("gmessages.yaml", "meta-instagram.yaml", "meta.yaml"):
        (appservices / name).write_text(f"id: {name}\n")

    core = root / "core"
    (core).mkdir(parents=True)
    (core / ".env").write_text("SERVER_NAME=fixture\n")
    (core / "data").mkdir(parents=True)
    (core / "data" / "admin-session.json").write_text(json.dumps({"access_token": "fixture"}))

    tls = root / "tls-proxy"
    tls.mkdir(parents=True)
    (tls / "nginx.conf").write_text("server {}\n")
    (tls / "cert.pem").write_bytes(b"fixture-cert")
    (tls / "key.pem").write_bytes(b"fixture-key")

    element = root / "element-web"
    element.mkdir(parents=True)
    (element / "config.json").write_text("{}")

    entries = []
    for path in (
        rocks / "CURRENT",
        rocks / "MANIFEST-000001",
        rocks / "000001.sst",
        appservices / "gmessages.yaml",
        appservices / "meta-instagram.yaml",
        appservices / "meta.yaml",
        core / ".env",
        core / "data" / "admin-session.json",
        tls / "nginx.conf",
        tls / "cert.pem",
        tls / "key.pem",
        element / "config.json",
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
        "consistency": "homeserver-paused; rocksdb-quiesced-copy",
        "paused_seconds": 0.978,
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
        assert payload["file_count"] == 12
        assert payload["appservice_count"] == 3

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
        (root / "core" / "data" / "admin-session.json").unlink()
        result = run_validator(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "restored"
        build_valid_root(root)
        (root / "appservices" / "meta.yaml").unlink()
        manifest_path = root / "manifest.json"
        manifest = json.loads(manifest_path.read_text())
        manifest["entries"] = [e for e in manifest["entries"] if e["path"] != "appservices/meta.yaml"]
        manifest["file_count"] = len(manifest["entries"])
        manifest_path.write_text(json.dumps(manifest))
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
        (root / "tls-proxy" / "key.pem").unlink()
        result = run_validator(root)
        assert result.returncode != 0

    print("Larkspur restored-backup validator tests passed")


if __name__ == "__main__":
    main()
