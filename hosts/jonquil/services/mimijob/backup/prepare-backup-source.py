#!/usr/bin/env python3
"""Create an atomic, checksummed Mimijob PocketBase backup source."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import sqlite3
import tempfile
from datetime import datetime, timezone

EXCLUDED_TOP_LEVEL = {"backups", ".backups", "tmp", ".serve-migrations", ".mimijob-pocketbase.pid"}
EXPECTED_APP_MIGRATIONS = {
    "1725800000_create_items.js",
    "1725800100_create_assistant_proposals.js",
    "1725800200_create_job_posts.js",
    "1725800300_create_profile_settings.js",
    "1725800400_add_job_post_source_text.js",
    "1725800500_create_application_profiles.js",
    "1725800600_create_job_fit_assessments.js",
}


def sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def database_facts(database: Path) -> dict[str, object]:
    connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
    try:
        integrity = connection.execute("PRAGMA integrity_check").fetchone()[0]
        tables = [
            row[0]
            for row in connection.execute(
                "SELECT name FROM sqlite_master WHERE type = 'table' ORDER BY name"
            )
        ]
        counts: dict[str, int] = {}
        for table in (
            "_collections",
            "_migrations",
            "_superusers",
            "users",
            "job_posts",
            "profile_settings",
            "application_profiles",
            "job_fit_assessments",
            "assistant_proposals",
        ):
            if table in tables:
                quoted = '"' + table.replace('"', '""') + '"'
                counts[table] = connection.execute(
                    f"SELECT count(*) FROM {quoted}"
                ).fetchone()[0]
        migrations = []
        if "_migrations" in tables:
            migrations = [
                row[0]
                for row in connection.execute(
                    "SELECT file FROM _migrations ORDER BY applied"
                )
            ]
        return {
            "integrity": integrity,
            "page_count": connection.execute("PRAGMA page_count").fetchone()[0],
            "table_count": len(tables),
            "counts": counts,
            "migrations": migrations,
        }
    finally:
        connection.close()


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", required=True, type=Path)
    parser.add_argument("--destination", required=True, type=Path)
    parser.add_argument("--source-ref", required=True)
    parser.add_argument("--pocketbase-version", required=True)
    args = parser.parse_args()

    source = args.source.resolve()
    destination = args.destination.resolve()
    database = source / "data.db"
    if not source.is_dir() or not database.is_file():
        raise SystemExit("PocketBase source data or data.db is missing")
    if any(path.is_symlink() for path in source.rglob("*")):
        raise SystemExit("refusing PocketBase data containing symlinks")

    destination.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    work = Path(tempfile.mkdtemp(prefix=".source.", dir=destination.parent))
    old = destination.parent / ".source.previous"
    try:
        copied = work / "pocketbase"
        shutil.copytree(
            source,
            copied,
            ignore=lambda directory, names: (
                sorted(EXCLUDED_TOP_LEVEL.intersection(names))
                if Path(directory).resolve() == source
                else []
            ),
        )
        files = []
        total_bytes = 0
        for path in sorted(p for p in copied.rglob("*") if p.is_file()):
            relative = path.relative_to(copied).as_posix()
            size = path.stat().st_size
            total_bytes += size
            files.append({"path": relative, "size_bytes": size, "sha256": sha256(path)})

        facts = database_facts(copied / "data.db")
        if facts["integrity"] != "ok":
            raise SystemExit("copied PocketBase database failed integrity_check")
        missing = EXPECTED_APP_MIGRATIONS.difference(facts["migrations"])
        if missing:
            raise SystemExit(f"copied database is missing application migrations: {sorted(missing)}")

        manifest = {
            "schema": 1,
            "created_at": datetime.now(timezone.utc).isoformat(),
            "source": source.name,
            "source_ref": args.source_ref,
            "pocketbase_version": args.pocketbase_version,
            "file_count": len(files),
            "total_bytes": total_bytes,
            "files": files,
            "database": facts,
        }
        (work / "manifest.json").write_text(
            json.dumps(manifest, indent=2, sort_keys=True) + "\n"
        )
        os.chmod(work, 0o700)

        if old.exists():
            shutil.rmtree(old)
        if destination.exists():
            destination.rename(old)
        work.rename(destination)
        if old.exists():
            shutil.rmtree(old)
    except BaseException:
        shutil.rmtree(work, ignore_errors=True)
        if not destination.exists() and old.exists():
            old.rename(destination)
        raise

    print(json.dumps({
        "status": "ok",
        "destination": str(destination),
        "file_count": manifest["file_count"],
        "total_bytes": manifest["total_bytes"],
        "database": manifest["database"],
    }, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
