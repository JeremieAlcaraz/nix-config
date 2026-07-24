#!/usr/bin/env python3
"""Create a crash-consistent Larkspur Matrix core staging tree."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import time


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--core", default="/opt/matrix/matrix-core")
    parser.add_argument("--destination", default="/var/lib/larkspur-backup/matrix-core")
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


def run_nerdctl(binary: str, action: str, timeout: float) -> None:
    subprocess.run(
        [binary, action, "matrix-core-tuwunel"],
        check=True,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.PIPE,
        text=True,
        timeout=timeout,
    )


def main() -> int:
    args = parse_args()
    core = Path(args.core)
    tuwunel_data = core / "data" / "tuwunel"
    appservices = core / "appservices"
    required_files = [
        core / ".env",
        core / "data" / "admin-session.json",
        core / "tls-proxy" / "nginx.conf",
        core / "tls-proxy" / "cert.pem",
        core / "tls-proxy" / "key.pem",
    ]
    for source in (tuwunel_data, appservices, core / "element-web"):
        if not source.is_dir():
            raise SystemExit("one or more required Matrix core directories are missing")
    for source in required_files:
        if not source.is_file():
            raise SystemExit(f"required Matrix core file is missing: {source.name}")
    if not list(appservices.glob("*.yaml")):
        raise SystemExit("no appservice registrations found")

    destination = Path(args.destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(destination.parent, 0o700)
    temporary = Path(tempfile.mkdtemp(prefix=".matrix-core.", dir=destination.parent))
    os.chmod(temporary, 0o700)
    entries: list[dict[str, object]] = []
    paused = False
    pause_started = time.monotonic()

    try:
        run_nerdctl(args.nerdctl, "pause", args.pause_timeout)
        paused = True

        copy_tree(tuwunel_data, temporary / "tuwunel-data", entries, temporary)
        copy_tree(appservices, temporary / "appservices", entries, temporary)
        copy_file(core / ".env", temporary / "core" / ".env", entries, temporary)
        copy_file(
            core / "data" / "admin-session.json",
            temporary / "core" / "data" / "admin-session.json",
            entries,
            temporary,
        )
        copy_tree(core / "tls-proxy", temporary / "tls-proxy", entries, temporary)
        copy_tree(core / "element-web", temporary / "element-web", entries, temporary)
    except Exception:
        if temporary.exists():
            shutil.rmtree(temporary)
        raise
    finally:
        if paused:
            try:
                run_nerdctl(args.nerdctl, "unpause", args.pause_timeout)
            except Exception:
                if temporary.exists():
                    shutil.rmtree(temporary)
                print("CRITICAL: failed to unpause matrix-core-tuwunel", file=os.sys.stderr)
                raise

    try:
        manifest = {
            "format": 1,
            "consistency": "homeserver-paused; rocksdb-quiesced-copy",
            "paused_seconds": round(time.monotonic() - pause_started, 3),
            "file_count": len(entries),
            "total_bytes": sum(int(entry["size_bytes"]) for entry in entries),
            "entries": entries,
            "excluded": ["container images", "static web assets inside images", "caches"],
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
            f"prepared Matrix core backup: files={manifest['file_count']} "
            f"bytes={manifest['total_bytes']} paused_seconds={manifest['paused_seconds']}"
        )
    finally:
        if temporary.exists():
            shutil.rmtree(temporary)

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
