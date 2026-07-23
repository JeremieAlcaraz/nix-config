#!/usr/bin/env python3
"""Create a crash-consistent Bellflower bridge/homeserver staging tree."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import stat
import subprocess
import tempfile
import time


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--tuwunel-data", default="/opt/matrix/runtime/tuwunel-data")
    parser.add_argument("--appservices", default="/opt/matrix/runtime/appservices")
    parser.add_argument("--bridge", default="/opt/matrix/bridges/gmessages")
    parser.add_argument("--login", default="/opt/matrix/runtime/gmessages-login")
    parser.add_argument("--tls-proxy", default="/opt/matrix/runtime/tls-proxy")
    parser.add_argument("--destination", default="/var/lib/bellflower-backup/matrix-gmessages")
    parser.add_argument("--nerdctl", default="nerdctl")
    parser.add_argument("--pause-timeout", type=float, default=30.0)
    return parser.parse_args()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def ensure_regular_tree(root: Path) -> None:
    if not root.is_dir():
        raise RuntimeError(f"missing source directory: {root}")
    for path in root.rglob("*"):
        mode = path.lstat().st_mode
        if stat.S_ISLNK(mode) or not (stat.S_ISDIR(mode) or stat.S_ISREG(mode)):
            raise RuntimeError(f"unsupported file type under {root}")


def copy_file(source: Path, target: Path, entries: list[dict[str, object]], staging: Path) -> None:
    source_stat = source.stat()
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)
    os.chmod(target, 0o600)
    entries.append(
        {
            "path": str(target.relative_to(staging)),
            "size_bytes": target.stat().st_size,
            "sha256": sha256(target),
            "source_mode": stat.S_IMODE(source_stat.st_mode),
            "source_uid": source_stat.st_uid,
            "source_gid": source_stat.st_gid,
        }
    )


def copy_tree(source: Path, target: Path, entries: list[dict[str, object]], staging: Path) -> None:
    ensure_regular_tree(source)
    for path in sorted(source.rglob("*")):
        relative = path.relative_to(source)
        destination = target / relative
        if path.is_dir():
            destination.mkdir(parents=True, exist_ok=True)
            os.chmod(destination, 0o700)
        else:
            copy_file(path, destination, entries, staging)


def run_nerdctl(binary: str, action: str, container: str, timeout: float) -> None:
    subprocess.run(
        [binary, action, container],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
    )


def main() -> int:
    args = parse_args()
    sources = {
        "tuwunel-data": Path(args.tuwunel_data),
        "appservices": Path(args.appservices),
        "bridge": Path(args.bridge),
        "login": Path(args.login),
        "tls-proxy": Path(args.tls_proxy),
    }
    for source in sources.values():
        if not source.exists():
            raise SystemExit("one or more required Matrix sources are missing")

    destination = Path(args.destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(destination.parent, 0o700)
    temporary = Path(tempfile.mkdtemp(prefix=".matrix-gmessages.", dir=destination.parent))
    os.chmod(temporary, 0o700)
    entries: list[dict[str, object]] = []
    paused: list[str] = []
    pause_started = time.monotonic()

    try:
        for container in ("matrix-gmessages", "matrix-tuwunel"):
            run_nerdctl(args.nerdctl, "pause", container, args.pause_timeout)
            paused.append(container)

        copy_tree(sources["tuwunel-data"], temporary / "tuwunel-data", entries, temporary)
        copy_tree(sources["appservices"], temporary / "appservices", entries, temporary)
        copy_tree(sources["login"], temporary / "gmessages-login", entries, temporary)
        copy_tree(sources["tls-proxy"], temporary / "tls-proxy", entries, temporary)

        bridge = sources["bridge"]
        for relative in (Path(".env"),):
            source = bridge / relative
            if source.is_file():
                copy_file(source, temporary / "bridge" / relative, entries, temporary)
        for relative in (Path("config"), Path("registration")):
            copy_tree(bridge / relative, temporary / "bridge" / relative, entries, temporary)
        for relative in (Path("data/config.yaml"), Path("data/registration.yaml")):
            source = bridge / relative
            if not source.is_file():
                raise RuntimeError("missing active bridge config or registration")
            copy_file(source, temporary / "bridge" / relative, entries, temporary)

        live_db = bridge / "data" / "gmessages.db"
        if not live_db.is_file():
            raise RuntimeError("missing gmessages SQLite database")
        staged_db = temporary / "bridge" / "data" / "gmessages.db"
        staged_db.parent.mkdir(parents=True, exist_ok=True)
        source_db = sqlite3.connect(f"file:{live_db}?mode=ro", uri=True)
        target_db = sqlite3.connect(staged_db)
        try:
            with target_db:
                source_db.backup(target_db)
            integrity = target_db.execute("PRAGMA integrity_check").fetchone()[0]
            if integrity != "ok":
                raise RuntimeError(f"SQLite integrity check failed: {integrity}")
        finally:
            target_db.close()
            source_db.close()
        copy_stat = live_db.stat()
        os.chmod(staged_db, 0o600)
        entries.append(
            {
                "path": str(staged_db.relative_to(temporary)),
                "size_bytes": staged_db.stat().st_size,
                "sha256": sha256(staged_db),
                "source_mode": stat.S_IMODE(copy_stat.st_mode),
                "source_uid": copy_stat.st_uid,
                "source_gid": copy_stat.st_gid,
            }
        )
    except Exception:
        if temporary.exists():
            shutil.rmtree(temporary)
        raise
    finally:
        for container in reversed(paused):
            try:
                run_nerdctl(args.nerdctl, "unpause", container, args.pause_timeout)
            except Exception:
                if temporary.exists():
                    shutil.rmtree(temporary)
                print("CRITICAL: failed to unpause a Matrix container", file=os.sys.stderr)
                raise

    try:
        manifest = {
            "format": 1,
            "consistency": "containers-paused; sqlite-online-backup",
            "paused_seconds": round(time.monotonic() - pause_started, 3),
            "file_count": len(entries),
            "total_bytes": sum(int(entry["size_bytes"]) for entry in entries),
            "entries": entries,
            "excluded": ["bridge/data/logs", "bridge/data/*.log", "bridge/data/*.db-wal", "bridge/data/*.db-shm"],
        }
        if not entries:
            raise RuntimeError("empty backup staging tree")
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
            f"prepared Matrix backup: files={manifest['file_count']} "
            f"bytes={manifest['total_bytes']} paused_seconds={manifest['paused_seconds']}"
        )
    finally:
        if temporary.exists():
            shutil.rmtree(temporary)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
