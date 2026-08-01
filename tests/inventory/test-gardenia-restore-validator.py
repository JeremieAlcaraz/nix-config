#!/usr/bin/env python3
"""Offline tests for the Gardenia restored-backup validator."""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/gardenia/services/twenty/backup/validate-restored-backup.py"


def build_fixture(root: Path, fake_pg_restore: Path) -> None:
    (root / "db").mkdir(parents=True)
    (root / "metadata").mkdir()
    (root / "server-local-storage").mkdir()
    (root / "server-local-storage" / "fixture.txt").write_text("fixture")
    (root / "db" / "default.dump").write_bytes(b"PGDMP-fixture")
    (root / "db" / "default-schema.sql").write_text("CREATE TABLE public.workspace (id uuid);\n")
    (root / "metadata" / "backup-manifest.txt").write_text(
        "app=twenty\n"
        "created_at=2026-08-01T03:33:35Z\n"
        "host=gardenia\n"
        "db_container=twenty-db\n"
        "db_name=default\n"
        "db_user=postgres\n"
        "server_volume=twenty_twenty-server-data\n"
        "source=transaction-safe-pg-dump-plus-server-local-storage\n"
    )
    fake_pg_restore.write_text("#!/usr/bin/env bash\nprintf '%s\\n' '1; 1259 TABLE public workspace postgres' '2; 0 TABLE DATA public workspace postgres'\n")
    fake_pg_restore.chmod(0o755)


def run(root: Path, fake: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(VALIDATOR), str(root), "--pg-restore", str(fake)],
        capture_output=True,
        text=True,
    )


def main() -> None:
    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        root = base / "restore"
        fake = base / "pg_restore"
        build_fixture(root, fake)
        result = run(root, fake)
        assert result.returncode == 0, result.stderr
        payload = json.loads(result.stdout)
        assert payload["status"] == "ok"
        assert payload["storage_files"] == 1

        (root / ".env").write_text("SECRET=nope\n")
        assert run(root, fake).returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        root = base / "restore"
        fake = base / "pg_restore"
        build_fixture(root, fake)
        (root / "db" / "default.dump").unlink()
        assert run(root, fake).returncode != 0

    with tempfile.TemporaryDirectory() as tmp:
        base = Path(tmp)
        root = base / "restore"
        fake = base / "pg_restore"
        build_fixture(root, fake)
        manifest = root / "metadata" / "backup-manifest.txt"
        manifest.write_text(manifest.read_text().replace("host=gardenia", "host=wrong"))
        assert run(root, fake).returncode != 0

    print("Gardenia restored-backup validator tests passed")


if __name__ == "__main__":
    main()
