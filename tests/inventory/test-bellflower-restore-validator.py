#!/usr/bin/env python3
from __future__ import annotations

import hashlib
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
VALIDATOR = ROOT / "hosts/bellflower/services/matrix-gmessages/backup/validate-restored-backup.py"


def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def build_fixture(root: Path) -> None:
    files: list[Path] = []

    def write(relative: str, content: bytes) -> Path:
        path = root / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
        files.append(path)
        return path

    write("tuwunel-data/CURRENT", b"MANIFEST-000001\n")
    write("tuwunel-data/MANIFEST-000001", b"fixture-manifest")
    write("tuwunel-data/000001.sst", b"fixture-sst")
    write("appservices/gmessages.yaml", b"id: fixture\n")
    write("bridge/data/config.yaml", b"homeserver:\n  address: http://localhost:8008\n")
    write("bridge/data/registration.yaml", b"id: fixture\n")
    write("gmessages-login/session.json", b'{"session":"fixture"}\n')
    write("tls-proxy/cert.pem", b"fixture-cert")

    database = root / "bridge/data/gmessages.db"
    database.parent.mkdir(parents=True, exist_ok=True)
    connection = sqlite3.connect(database)
    connection.execute("create table fixture(id integer primary key, value text)")
    connection.execute("insert into fixture(value) values ('ok')")
    connection.commit()
    connection.close()
    files.append(database)

    entries = [
        {
            "path": str(path.relative_to(root)),
            "size_bytes": path.stat().st_size,
            "sha256": sha(path),
            "source_mode": 0o600,
            "source_uid": 0,
            "source_gid": 0,
        }
        for path in sorted(files)
    ]
    manifest = {
        "format": 1,
        "consistency": "containers-paused; sqlite-online-backup",
        "paused_seconds": 0.25,
        "file_count": len(entries),
        "total_bytes": sum(entry["size_bytes"] for entry in entries),
        "entries": entries,
        "excluded": ["bridge/data/*.log", "bridge/data/*.db-wal", "bridge/data/*.db-shm"],
    }
    (root / "manifest.json").write_text(json.dumps(manifest) + "\n")


def run(root: Path) -> subprocess.CompletedProcess[str]:
    return subprocess.run([str(VALIDATOR), str(root)], capture_output=True, text=True)


def main() -> None:
    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary) / "matrix-gmessages"
        root.mkdir()
        build_fixture(root)
        result = run(root)
        assert result.returncode == 0, result.stderr
        payload = json.loads(result.stdout)
        assert payload["status"] == "ok"
        assert payload["file_count"] >= 8
        assert payload["sqlite_tables"] == 1
        assert payload["login_json"] == 1

        (root / "tuwunel-data/000001.sst").write_bytes(b"tampered")
        result = run(root)
        assert result.returncode != 0

    with tempfile.TemporaryDirectory() as temporary:
        root = Path(temporary) / "matrix-gmessages"
        root.mkdir()
        build_fixture(root)
        (root / "bridge/data/gmessages.db-wal").write_bytes(b"forbidden")
        result = run(root)
        assert result.returncode != 0

    print("Bellflower restored-backup validator tests passed")


if __name__ == "__main__":
    main()
