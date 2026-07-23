#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "usage: $0 [dry-run|apply] [bellflower]" >&2; exit 2 ;;
esac

cat <<'EOF'
Bellflower isolated restore-smoke plan
  repository: rclone:gdrive_crocus:bellflower-matrix-gmessages
  snapshot:   latest host=bellflower tags=bellflower,matrix-gmessages
  target:     a new temporary directory inside Bellflower
  checks:     manifest hashes, RocksDB shape, SQLite integrity, JSON/config/registration presence
  cleanup:    remove the temporary restore directory on exit
  production: containers and /opt/matrix remain untouched
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH connection, repository read or temporary restore was performed."
  exit 0
fi

[[ "$CONFIRMATION" == bellflower ]] || {
  echo "apply requires exact confirmation: $0 apply bellflower" >&2
  exit 2
}

tailscale ssh root@bellflower 'bash -s' <<'REMOTE'
set -euo pipefail
ENV_FILE=/etc/bellflower/matrix-gmessages-restic-backup.env
[[ -r "$ENV_FILE" ]] || { echo "missing backup environment" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"
[[ "$RESTIC_REPOSITORY" == "rclone:gdrive_crocus:bellflower-matrix-gmessages" ]] || {
  echo "refusing unexpected repository" >&2
  exit 2
}
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
RESTORE_DIR="$(mktemp -d /var/tmp/bellflower-restore-smoke.XXXXXX)"
cleanup() { rm -rf "$RESTORE_DIR"; }
trap cleanup EXIT

restic restore latest \
  --host bellflower \
  --tag bellflower \
  --tag matrix-gmessages \
  --target "$RESTORE_DIR"

ROOT="$(find "$RESTORE_DIR" -type d -path '*/var/lib/bellflower-backup/matrix-gmessages' -print -quit)"
[[ -n "$ROOT" ]] || { echo "restored staging root missing" >&2; exit 1; }

python3 - "$ROOT" <<'PY'
import hashlib
import json
from pathlib import Path
import sqlite3
import sys

root = Path(sys.argv[1])
manifest = json.load((root / "manifest.json").open())
assert manifest["format"] == 1
assert manifest["consistency"] == "containers-paused; sqlite-online-backup"
assert manifest["file_count"] == len(manifest["entries"])
assert manifest["paused_seconds"] <= 30

def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()

for entry in manifest["entries"]:
    path = root / entry["path"]
    assert path.is_file()
    assert path.stat().st_size == entry["size_bytes"]
    assert digest(path) == entry["sha256"]

rocks = root / "tuwunel-data"
assert (rocks / "CURRENT").is_file()
assert list(rocks.glob("MANIFEST-*"))
assert list(rocks.glob("*.sst"))

database = root / "bridge" / "data" / "gmessages.db"
connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
assert connection.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
table_count = connection.execute("SELECT count(*) FROM sqlite_master WHERE type = 'table'").fetchone()[0]
connection.close()
assert table_count >= 1

assert list((root / "appservices").glob("*.yaml"))
assert (root / "bridge" / "data" / "config.yaml").is_file()
assert (root / "bridge" / "data" / "registration.yaml").is_file()
login_json = list((root / "gmessages-login").glob("*.json"))
assert login_json
for path in login_json:
    json.load(path.open())
assert not list((root / "bridge").rglob("*.log"))
assert not list((root / "bridge").rglob("*.db-wal"))
assert not list((root / "bridge").rglob("*.db-shm"))
print(
    f"restore smoke OK: files={manifest['file_count']} bytes={manifest['total_bytes']} "
    f"paused_seconds={manifest['paused_seconds']} sqlite_tables={table_count} "
    f"login_json={len(login_json)}"
)
PY
REMOTE
