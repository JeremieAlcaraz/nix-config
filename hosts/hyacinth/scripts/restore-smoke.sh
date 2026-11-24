#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "usage: $0 [dry-run|apply] [hyacinth]" >&2; exit 2 ;;
esac

cat <<'EOF'
Hyacinth isolated restore-smoke plan
  repository: rclone:gdrive_crocus:hyacinth-hermes-runtime
  snapshot:   latest host=hyacinth tags=hyacinth,hermes-gateway
  target:     a new temporary directory inside Hyacinth
  checks:     manifest hashes, SQLite integrity for all four databases, sessions/auth/config/env presence
  cleanup:    remove the temporary restore directory on exit
  production: the live gateway and /root/.hermes remain untouched;
              the restored copy is never loaded by a running Hermes process
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH connection, repository read or temporary restore was performed."
  exit 0
fi

[[ "$CONFIRMATION" == hyacinth ]] || {
  echo "apply requires exact confirmation: $0 apply hyacinth" >&2
  exit 2
}

tailscale ssh root@hyacinth 'bash -s' <<'REMOTE'
set -euo pipefail
ENV_FILE=/etc/hyacinth/hermes-runtime-restic-backup.env
[[ -r "$ENV_FILE" ]] || { echo "missing backup environment" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"
[[ "$RESTIC_REPOSITORY" == "rclone:gdrive_crocus:hyacinth-hermes-runtime" ]] || {
  echo "refusing unexpected repository" >&2
  exit 2
}
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
RESTORE_DIR="$(mktemp -d /var/tmp/hyacinth-restore-smoke.XXXXXX)"
cleanup() { rm -rf "$RESTORE_DIR"; }
trap cleanup EXIT

restic restore latest \
  --host hyacinth \
  --tag hyacinth,hermes-gateway \
  --target "$RESTORE_DIR"

ROOT="$(find "$RESTORE_DIR" -type d -path '*/var/lib/hyacinth-backup/hermes-runtime' -print -quit)"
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
assert manifest["consistency"] == "sqlite-online-backup; no-gateway-pause"
assert manifest["file_count"] == len(manifest["entries"])

def digest(path: Path) -> str:
    value = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            value.update(chunk)
    return value.hexdigest()

for entry in manifest["entries"]:
    path = root / entry["path"]
    assert path.is_file(), f"missing restored file: {entry['path']}"
    assert path.stat().st_size == entry["size_bytes"], f"size mismatch: {entry['path']}"
    assert digest(path) == entry["sha256"], f"checksum mismatch: {entry['path']}"

sqlite_tables = {}
for name in ("state.db", "kanban.db", "verification_evidence.db", "response_store.db"):
    database = root / name
    assert database.is_file(), f"missing restored database: {name}"
    connection = sqlite3.connect(f"file:{database}?mode=ro&immutable=1", uri=True)
    try:
        integrity = connection.execute("PRAGMA integrity_check").fetchone()[0]
        assert integrity == "ok", f"{name} failed integrity check: {integrity}"
        sqlite_tables[name] = connection.execute(
            "SELECT count(*) FROM sqlite_master WHERE type = 'table'"
        ).fetchone()[0]
    finally:
        connection.close()

assert (root / "auth.json").is_file()
json.load((root / "auth.json").open())
assert (root / ".env").is_file()
assert (root / "config.yaml").is_file()
assert (root / "SOUL.md").is_file()
sessions_dir = root / "sessions"
assert sessions_dir.is_dir() and any(sessions_dir.iterdir())
memories_dir = root / "memories"
assert memories_dir.is_dir() and any(memories_dir.iterdir())

# Plugins and hooks are optional (infra#917): report what the snapshot holds.
extensions = {name: sum(1 for e in manifest["entries"] if e["path"].startswith(name + "/"))
              for name in ("plugins", "hooks")}
print(
    f"restore smoke OK: files={manifest['file_count']} bytes={manifest['total_bytes']} "
    f"duration_seconds={manifest['duration_seconds']} sqlite_tables={sqlite_tables} "
    f"plugin_files={extensions['plugins']} hook_files={extensions['hooks']}"
)
PY
REMOTE
