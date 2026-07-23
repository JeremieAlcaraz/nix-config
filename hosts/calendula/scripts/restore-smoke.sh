#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in
  dry-run|apply) ;;
  *) echo "usage: $0 [dry-run|apply] [calendula]" >&2; exit 2 ;;
esac

cat <<'EOF'
Calendula isolated restore-smoke plan
  repository: rclone:gdrive_crocus:calendula-reminderd
  snapshot:   latest host=calendula tags=calendula,reminderd
  target:     a new temporary directory inside Calendula
  checks:     SQLite integrity, schema presence and backup manifest
  cleanup:    remove the temporary restore directory on exit
  production: reminderd and /opt/reminderd/reminders.sqlite remain untouched
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH connection, repository read or temporary restore was performed."
  exit 0
fi

[[ "$CONFIRMATION" == calendula ]] || {
  echo "apply requires exact confirmation: $0 apply calendula" >&2
  exit 2
}

tailscale ssh root@calendula 'bash -s' <<'REMOTE'
set -euo pipefail
ENV_FILE=/etc/calendula/reminderd-restic-backup.env
[[ -r "$ENV_FILE" ]] || { echo "missing backup environment" >&2; exit 1; }
# shellcheck disable=SC1090
source "$ENV_FILE"
[[ "$RESTIC_REPOSITORY" == "rclone:gdrive_crocus:calendula-reminderd" ]] || {
  echo "refusing unexpected repository" >&2
  exit 2
}
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG
RESTORE_DIR="$(mktemp -d /var/tmp/calendula-restore-smoke.XXXXXX)"
cleanup() { rm -rf "$RESTORE_DIR"; }
trap cleanup EXIT

restic restore latest \
  --host calendula \
  --tag calendula \
  --tag reminderd \
  --target "$RESTORE_DIR"

DATABASE="$(find "$RESTORE_DIR" -type f -path '*/var/lib/calendula-backup/reminderd/reminders.sqlite' -print -quit)"
MANIFEST="$(find "$RESTORE_DIR" -type f -path '*/var/lib/calendula-backup/reminderd/manifest.json' -print -quit)"
[[ -n "$DATABASE" && -n "$MANIFEST" ]] || { echo "restored database or manifest missing" >&2; exit 1; }

python3 - "$DATABASE" "$MANIFEST" <<'PY'
import json
import sqlite3
import sys

database, manifest_path = sys.argv[1:]
connection = sqlite3.connect(f"file:{database}?mode=ro", uri=True)
integrity = connection.execute("PRAGMA integrity_check").fetchone()[0]
table_count = connection.execute(
    "SELECT count(*) FROM sqlite_master WHERE type = 'table'"
).fetchone()[0]
connection.close()
manifest = json.load(open(manifest_path))
assert integrity == "ok", integrity
assert table_count >= 1, "restored database has no tables"
assert manifest["integrity"] == "ok"
assert manifest["table_count"] == table_count
print(f"restore smoke OK: integrity=ok tables={table_count} size_bytes={manifest['size_bytes']}")
PY
REMOTE
