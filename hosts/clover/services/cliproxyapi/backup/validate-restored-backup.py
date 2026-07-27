#!/usr/bin/env python3
"""Validate an isolated Clover CLIProxyAPI backup restore without starting it."""

from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("root", type=Path, help="restored clover-backup/cliproxyapi staging root")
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
    assert manifest["excluded"] == ["auth/logs"]
    assert manifest["file_count"] == len(manifest["entries"])

    json_auth = 0
    for entry in manifest["entries"]:
        path = root / entry["path"]
        assert path.is_file(), f"missing restored file: {entry['path']}"
        assert path.stat().st_size == entry["size_bytes"], f"size mismatch: {entry['path']}"
        assert digest(path) == entry["sha256"], f"checksum mismatch: {entry['path']}"
        if entry["kind"] == "json-auth":
            json.loads(path.read_text())
            json_auth += 1

    assert json_auth >= 1
    assert not (root / "auth" / "logs").exists()

    config_path = root / "config.yaml"
    config_text = config_path.read_text()
    assert config_text.strip(), "restored config.yaml is empty"
    assert 'auth-dir: "/var/lib/cliproxyapi/auth"' in config_text
    assert "api-keys:" in config_text
    api_keys_section = config_text.split("api-keys:", 1)[1]
    first_line = next(
        (line for line in api_keys_section.splitlines()[1:] if line.strip()), ""
    )
    assert first_line.strip().startswith("-"), "restored config.yaml has no api-keys entries"

    print(
        json.dumps(
            {
                "status": "ok",
                "file_count": manifest["file_count"],
                "total_bytes": manifest["total_bytes"],
                "json_auth": json_auth,
            },
            sort_keys=True,
        )
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
