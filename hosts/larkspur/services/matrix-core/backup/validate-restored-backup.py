#!/usr/bin/env python3
"""Validate an isolated Larkspur Matrix core backup restore without starting it."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path, help="restored matrix-core staging root")
    return parser.parse_args()


def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()


def main() -> int:
    root = parse_args().root.resolve()
    manifest_path = root / "manifest.json"
    if not manifest_path.is_file():
        raise SystemExit(f"missing restore manifest: {manifest_path}")
    manifest = json.loads(manifest_path.read_text())
    assert manifest["format"] == 1
    assert manifest["consistency"] == "homeserver-paused; rocksdb-quiesced-copy"
    assert manifest["file_count"] == len(manifest["entries"])
    assert 0 <= float(manifest["paused_seconds"]) <= 30

    for entry in manifest["entries"]:
        path = root / entry["path"]
        assert path.is_file(), f"missing restored file: {entry['path']}"
        assert path.stat().st_size == entry["size_bytes"], f"size mismatch: {entry['path']}"
        assert digest(path) == entry["sha256"], f"checksum mismatch: {entry['path']}"

    rocks = root / "tuwunel-data"
    assert (rocks / "CURRENT").is_file()
    assert list(rocks.glob("MANIFEST-*"))
    assert list(rocks.glob("*.sst"))

    appservice_names = {path.name for path in (root / "appservices").glob("*.yaml")}
    assert {"gmessages.yaml", "meta-instagram.yaml", "meta.yaml"} <= appservice_names

    assert (root / "core" / ".env").is_file()
    admin_session_path = root / "core" / "data" / "admin-session.json"
    assert admin_session_path.is_file()
    admin_session = json.loads(admin_session_path.read_text())
    assert isinstance(admin_session, dict)

    assert (root / "tls-proxy" / "nginx.conf").is_file()
    assert (root / "tls-proxy" / "cert.pem").is_file()
    assert (root / "tls-proxy" / "key.pem").is_file()

    element_files = list((root / "element-web").rglob("*"))
    assert any(path.is_file() for path in element_files)

    print(
        json.dumps(
            {
                "status": "ok",
                "file_count": manifest["file_count"],
                "total_bytes": manifest["total_bytes"],
                "paused_seconds": manifest["paused_seconds"],
                "appservice_count": len(appservice_names),
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
