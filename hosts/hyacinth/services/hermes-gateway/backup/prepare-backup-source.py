#!/usr/bin/env python3
"""Create an application-consistent Hyacinth Hermes runtime staging tree.

Runs natively on hyacinth (CT113), against the live HERMES_HOME the gateway
actually uses. No consistency pause is required: every SQLite database is
copied through the SQLite online backup API (a live, consistent point-in-time
copy that never requires stopping the gateway), and every other tracked file
is a plain file/directory copy. The gateway process is never paused, stopped
or restarted by this script.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import stat
import tempfile
import time


SQLITE_DATABASES = (
    "state.db",
    "kanban.db",
    "verification_evidence.db",
    "response_store.db",
)

# Hermes 0.21.5 databases created on demand (workspaces/projects, hosted rooms, API run
# idempotency): backed up when present, never required (infra#901). spawn-ledger.json is
# deliberately absent: it only lists live (pid, create_time) pairs of this machine.
OPTIONAL_SQLITE_DATABASES = (
    "projects.db",
    "shared-state.db",
    "runs_idempotency.db",
)

SQLITE_HEADER = b"SQLite format 3\x00"

PLAIN_FILES = (
    "config.yaml",
    "SOUL.md",
    ".env",
    "auth.json",
    "channel_directory.json",
    "gateway_state.json",
    "matrix_threads.json",
    "skill-review-branches.json",
    "plannotator-confirmations.json",
)

PLAIN_DIRECTORIES = (
    "cron",
    "memories",
    "pairing",
    "platforms",
    "sessions",
    "plannotator-sessions",
    # Cron job scripts (HERMES_HOME/scripts is the only place cron may run them from).
    "scripts",
    # Agent-created skills, curator ledger/usage and the bundled-skills manifest that
    # remembers deleted or edited built-ins; bundled copies alone would be re-seeded.
    "skills",
    # File rollback checkpoints of agent edits.
    "checkpoints",
    # User plugins (opt-in through plugins.enabled) and gateway hooks, including plugins
    # installed from Git with their .git and plugins/.install-metadata.json (infra#917).
    "plugins",
    "hooks",
)
# In plugins/ and hooks/ only: bytecode caches are skipped, and symbolic links (node_modules/.bin,
# virtualenvs) are counted in the manifest instead of failing the whole nightly backup.
LENIENT_DIRECTORIES = {"plugins", "hooks"}
SKIPPED_NAMES = {"__pycache__"}
# Not backed up (regenerated or historical): state/, runtime/, gateway/, kanban/ (locks),
# desktop/, sandboxes/, pending_messages/, caches, *.lock/*.pid/*.sock, *.before-* copies,
# state-snapshots/ and plannotator-recovery/ (one-off May/November recovery material).


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser()
    parser.add_argument("--hermes-home", default="/root/.hermes")
    parser.add_argument("--destination", default="/var/lib/hyacinth-backup/hermes-runtime")
    return parser.parse_args()


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def record_entry(target: Path, entries: list[dict[str, object]], staging: Path, source_stat: os.stat_result) -> None:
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


def backup_sqlite(source: Path, target: Path, entries: list[dict[str, object]], staging: Path) -> None:
    source_stat = source.stat()
    target.parent.mkdir(parents=True, exist_ok=True)
    source_db = sqlite3.connect(f"file:{source}?mode=ro", uri=True)
    target_db = sqlite3.connect(target)
    try:
        with target_db:
            source_db.backup(target_db)
        integrity = target_db.execute("PRAGMA integrity_check").fetchone()[0]
        if integrity != "ok":
            raise RuntimeError(f"SQLite integrity check failed for {source.name}: {integrity}")
    finally:
        target_db.close()
        source_db.close()
    os.chmod(target, 0o600)
    record_entry(target, entries, staging, source_stat)


def copy_file(source: Path, target: Path, entries: list[dict[str, object]], staging: Path) -> None:
    source_stat = source.stat()
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, target)
    os.chmod(target, 0o600)
    record_entry(target, entries, staging, source_stat)


def copy_tree(source: Path, target: Path, entries: list[dict[str, object]], staging: Path,
              lenient: bool = False) -> int:
    """Copy a directory; returns the number of skipped symbolic links (lenient mode only)."""
    if not source.is_dir():
        raise RuntimeError(f"missing source directory: {source}")
    files, skipped = [], 0
    for path in source.rglob("*"):
        relative_parts = path.relative_to(source).parts
        if lenient and SKIPPED_NAMES.intersection(relative_parts):
            continue
        mode = path.lstat().st_mode
        if lenient and stat.S_ISLNK(mode):
            skipped += 1
            continue
        if stat.S_ISLNK(mode) or not (stat.S_ISDIR(mode) or stat.S_ISREG(mode)):
            raise RuntimeError(f"unsupported file type under {source}: {path}")
        files.append(path)
    # rglob never descends through symbolic links to directories, so nothing below a link is seen.
    files.sort()
    databases = {path for path in files if path.is_file() and is_sqlite(path)}
    for path in files:
        relative = path.relative_to(source)
        destination = target / relative
        if path.is_dir():
            destination.mkdir(parents=True, exist_ok=True)
            os.chmod(destination, 0o700)
        elif path in databases:
            # Live SQLite (e.g. cron/executions.db): consistent online copy, not raw bytes.
            backup_sqlite(path, destination, entries, staging)
        elif path.name.endswith(("-wal", "-shm", "-journal")) and path.with_name(path.name.rsplit("-", 1)[0]) in databases:
            continue  # folded into the online copy of its database
        else:
            copy_file(path, destination, entries, staging)
    return skipped


def is_sqlite(path: Path) -> bool:
    with path.open("rb") as stream:
        return stream.read(len(SQLITE_HEADER)) == SQLITE_HEADER


def main() -> int:
    args = parse_args()
    hermes_home = Path(args.hermes_home)
    if not hermes_home.is_dir():
        raise SystemExit(f"missing Hermes runtime directory: {hermes_home}")

    for name in SQLITE_DATABASES:
        if not (hermes_home / name).is_file():
            raise SystemExit(f"missing required Hermes database: {name}")
    for name in PLAIN_FILES:
        if not (hermes_home / name).is_file():
            raise SystemExit(f"missing required Hermes runtime file: {name}")

    destination = Path(args.destination)
    destination.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(destination.parent, 0o700)
    temporary = Path(tempfile.mkdtemp(prefix=".hermes-runtime.", dir=destination.parent))
    os.chmod(temporary, 0o700)
    entries: list[dict[str, object]] = []
    skipped_symlinks = 0
    started = time.monotonic()

    try:
        for name in SQLITE_DATABASES:
            backup_sqlite(hermes_home / name, temporary / name, entries, temporary)
        for name in OPTIONAL_SQLITE_DATABASES:
            if (hermes_home / name).is_file():
                backup_sqlite(hermes_home / name, temporary / name, entries, temporary)
        for name in PLAIN_FILES:
            copy_file(hermes_home / name, temporary / name, entries, temporary)
        for name in PLAIN_DIRECTORIES:
            source = hermes_home / name
            if source.is_dir():
                skipped_symlinks += copy_tree(source, temporary / name, entries, temporary,
                                              lenient=name in LENIENT_DIRECTORIES)

        manifest = {
            "format": 1,
            "consistency": "sqlite-online-backup; no-gateway-pause",
            "duration_seconds": round(time.monotonic() - started, 3),
            "file_count": len(entries),
            "total_bytes": sum(int(entry["size_bytes"]) for entry in entries),
            "skipped_symlinks": skipped_symlinks,
            "entries": entries,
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
            f"prepared Hermes runtime backup: files={manifest['file_count']} "
            f"bytes={manifest['total_bytes']} duration_seconds={manifest['duration_seconds']}"
        )
    except Exception:
        if temporary.exists():
            shutil.rmtree(temporary)
        raise

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
