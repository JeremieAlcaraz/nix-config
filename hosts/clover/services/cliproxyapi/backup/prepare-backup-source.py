#!/usr/bin/env python3
"""Stage Clover CLIProxyAPI config/auth without logging secret names or values."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import tempfile
import time


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--config", default="/etc/cliproxyapi/config.yaml")
    parser.add_argument("--auth", default="/var/lib/cliproxyapi/auth")
    parser.add_argument("--destination", default="/var/lib/clover-backup/cliproxyapi")
    parser.add_argument("--retries", type=int, default=3)
    return parser.parse_args()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def stable_copy(source: Path, destination: Path, retries: int) -> None:
    for attempt in range(retries):
        before = source.stat()
        shutil.copyfile(source, destination)
        after = source.stat()
        if (before.st_ino, before.st_size, before.st_mtime_ns) == (
            after.st_ino,
            after.st_size,
            after.st_mtime_ns,
        ):
            os.chmod(destination, 0o600)
            return
        destination.unlink(missing_ok=True)
        time.sleep(0.2 * (attempt + 1))
    raise RuntimeError("source changed during all copy attempts")


def main() -> int:
    args = parse_args()
    config = Path(args.config)
    auth = Path(args.auth)
    destination = Path(args.destination)
    if not config.is_file():
        raise SystemExit("missing CLIProxyAPI configuration")
    if not auth.is_dir():
        raise SystemExit("missing CLIProxyAPI auth directory")

    destination.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(destination.parent, 0o700)
    temporary = Path(tempfile.mkdtemp(prefix=".cliproxyapi.", dir=destination.parent))
    os.chmod(temporary, 0o700)
    entries: list[dict[str, object]] = []

    try:
        staged_config = temporary / "config.yaml"
        stable_copy(config, staged_config, args.retries)
        entries.append(
            {
                "path": "config.yaml",
                "size_bytes": staged_config.stat().st_size,
                "sha256": sha256(staged_config),
                "kind": "yaml-config",
            }
        )

        staged_auth = temporary / "auth"
        staged_auth.mkdir(mode=0o700)
        for source in sorted(auth.rglob("*")):
            relative = source.relative_to(auth)
            if relative.parts and relative.parts[0] == "logs":
                continue
            source_stat = source.lstat()
            if stat.S_ISLNK(source_stat.st_mode):
                raise RuntimeError("auth state contains an unsupported symlink")
            if source.is_dir():
                target_dir = staged_auth / relative
                target_dir.mkdir(parents=True, exist_ok=True)
                os.chmod(target_dir, 0o700)
                continue
            if not source.is_file():
                raise RuntimeError("auth state contains an unsupported file type")
            target = staged_auth / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            stable_copy(source, target, args.retries)
            kind = "json-auth" if source.suffix.lower() == ".json" else "auth-state"
            if kind == "json-auth":
                with target.open() as stream:
                    json.load(stream)
            entries.append(
                {
                    "path": str(Path("auth") / relative),
                    "size_bytes": target.stat().st_size,
                    "sha256": sha256(target),
                    "kind": kind,
                }
            )

        auth_files = [entry for entry in entries if str(entry["path"]).startswith("auth/")]
        if not auth_files:
            raise RuntimeError("no non-log auth state was staged")

        manifest = {
            "format": 1,
            "entries": entries,
            "file_count": len(entries),
            "total_bytes": sum(int(entry["size_bytes"]) for entry in entries),
            "excluded": ["auth/logs"],
        }
        manifest_path = temporary / "manifest.json"
        manifest_path.write_text(json.dumps(manifest, sort_keys=True) + "\n")
        os.chmod(manifest_path, 0o600)

        previous = destination.with_name(destination.name + ".previous")
        if previous.exists():
            shutil.rmtree(previous)
        if destination.exists():
            os.replace(destination, previous)
        os.replace(temporary, destination)
        if previous.exists():
            shutil.rmtree(previous)
        print(
            f"prepared CLIProxyAPI backup: files={manifest['file_count']} "
            f"bytes={manifest['total_bytes']} json_auth="
            f"{sum(1 for entry in entries if entry['kind'] == 'json-auth')}"
        )
    finally:
        if temporary.exists():
            shutil.rmtree(temporary)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
