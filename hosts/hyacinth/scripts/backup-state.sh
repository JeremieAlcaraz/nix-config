#!/usr/bin/env bash
set -euo pipefail

CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
HERMES_DIR="${HYACINTH_HERMES_DIR:-/root/c/agents/harness/hermes-runtime}"
RESTIC_REPOSITORY="${HYACINTH_RESTIC_REPOSITORY:-rclone:gdrive_backup:hermes-hyacinth-runtime}"
RESTIC_PASSWORD_FILE="${HYACINTH_RESTIC_PASSWORD_FILE:-~/code/agents/harness/hermes-runtime/.restic-password}"
BACKUP_WORK_DIR="${HYACINTH_BACKUP_WORK_DIR:-}"
APPLY_FORGET="${HYACINTH_RESTIC_FORGET:-0}"
DRY_RUN=0

usage() {
  cat <<'EOF'
Usage: hosts/hyacinth/scripts/backup-state.sh [--dry-run]

Back up the live Hermes runtime state from CT113/hyacinth to Restic.
The source of truth is the CT, not marigold's local Hermes checkout.

Backed up from /root/c/agents/harness/hermes-runtime by default:
  - state.db, using a consistent SQLite backup made on the CT
  - memories/
  - sessions/
  - cron/
  - auth.json, .env, config.yaml, SOUL.md
  - gateway/channel/platform runtime metadata when present

Required local tools on marigold: restic, rclone, ssh, tar.
Required CT tool: python3 with sqlite3 module.

Environment:
  HYACINTH_RESTIC_REPOSITORY      default: rclone:gdrive_backup:hermes-hyacinth-runtime
  HYACINTH_RESTIC_PASSWORD_FILE   default: ~/code/agents/harness/hermes-runtime/.restic-password
  HYACINTH_RESTIC_FORGET=1        apply retention after backup (off by default)
EOF
}

log() { printf '[hyacinth-backup] %s\n' "$*"; }
fail() { printf '[hyacinth-backup] ERROR: %s\n' "$*" >&2; exit 1; }

while (($#)); do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
  shift
done

command -v ssh >/dev/null || fail "ssh is required"
command -v tar >/dev/null || fail "tar is required"
if [[ "$DRY_RUN" -eq 0 ]]; then
  command -v restic >/dev/null || fail "restic is required"
  command -v rclone >/dev/null || fail "rclone is required for rclone: repositories"
  [[ -f "$RESTIC_PASSWORD_FILE" ]] || fail "missing Restic password file: $RESTIC_PASSWORD_FILE"
fi

REMOTE_LIST_SCRIPT=$(cat <<EOF
set -euo pipefail
HERMES_DIR='$HERMES_DIR'
[ -d "\$HERMES_DIR" ] || { echo "missing Hermes dir: \$HERMES_DIR" >&2; exit 2; }
cd "\$HERMES_DIR"
for p in \
  config.yaml SOUL.md .env auth.json channel_directory.json gateway_state.json matrix_threads.json .hermes_history \
  cron memories pairing platforms sessions; do
  if [ -e "\$p" ]; then
    if [ -d "\$p" ]; then
      count=\$(find "\$p" -type f 2>/dev/null | wc -l | tr -d ' ')
      printf 'dir  %s (%s files)\\n' "\$p" "\$count"
    else
      size=\$(wc -c < "\$p" | tr -d ' ')
      printf 'file %s (%s bytes)\\n' "\$p" "\$size"
    fi
  fi
done
if [ -f state.db ]; then
  size=\$(wc -c < state.db | tr -d ' ')
  printf 'file state.db (sqlite snapshot, live size %s bytes)\\n' "\$size"
fi
EOF
)

log "checking CT $CTID on $PROXMOX_NODE"
ssh "$PROXMOX_NODE" "pct status '$CTID' | grep -q 'status: running'"

log "runtime sources on CT"
ssh "$PROXMOX_NODE" "pct exec $CTID -- bash -lc $(printf '%q' "$REMOTE_LIST_SCRIPT")"

if [[ "$DRY_RUN" -eq 1 ]]; then
  log "dry-run complete; no Restic snapshot created"
  exit 0
fi

WORK_DIR="${BACKUP_WORK_DIR:-$(mktemp -d)}"
cleanup() {
  if [[ -z "$BACKUP_WORK_DIR" ]]; then
    rm -rf "$WORK_DIR"
  fi
}
trap cleanup EXIT
SNAPSHOT_DIR="$WORK_DIR/snapshot"
ARCHIVE="$WORK_DIR/hyacinth-hermes-runtime.tar.gz"
mkdir -p "$SNAPSHOT_DIR"

REMOTE_TAR_SCRIPT=$(cat <<EOF
set -euo pipefail
HERMES_DIR='$HERMES_DIR'
TMP=\$(mktemp -d)
cleanup() { rm -rf "\$TMP"; }
trap cleanup EXIT
[ -d "\$HERMES_DIR" ] || { echo "missing Hermes dir: \$HERMES_DIR" >&2; exit 2; }
cd "\$HERMES_DIR"
: > "\$TMP/sources.txt"
for p in \
  config.yaml SOUL.md .env auth.json channel_directory.json gateway_state.json matrix_threads.json .hermes_history \
  cron memories pairing platforms sessions; do
  [ -e "\$p" ] && printf '%s\\n' "\$p" >> "\$TMP/sources.txt"
done
if [ -f state.db ]; then
  python3 - "\$HERMES_DIR/state.db" "\$TMP/state.db" <<'PY'
import sqlite3, sys
src, dst = sys.argv[1], sys.argv[2]
source = sqlite3.connect(src)
target = sqlite3.connect(dst)
with target:
    source.backup(target)
target.close()
source.close()
PY
else
  : > "\$TMP/state.db"
fi
tar -czf - \
  -C "\$HERMES_DIR" \
  --exclude='./state.db' --exclude='./state.db-*' \
  --exclude='./logs' --exclude='./logs/*' \
  --exclude='./backups' --exclude='./backups/*' \
  -T "\$TMP/sources.txt" \
  -C "\$TMP" state.db
EOF
)

log "collecting consistent runtime archive from CT"
ssh "$PROXMOX_NODE" "pct exec $CTID -- bash -lc $(printf '%q' "$REMOTE_TAR_SCRIPT")" > "$ARCHIVE"

tar -xzf "$ARCHIVE" -C "$SNAPSHOT_DIR"

export RESTIC_REPOSITORY
export RESTIC_PASSWORD_FILE

repo_config_exists() {
  case "$RESTIC_REPOSITORY" in
    rclone:*)
      local remote_path="${RESTIC_REPOSITORY#rclone:}"
      rclone lsf "$remote_path/config" >/dev/null 2>&1
      ;;
    *)
      [[ -e "$RESTIC_REPOSITORY/config" ]]
      ;;
  esac
}

log "checking Restic repository: $RESTIC_REPOSITORY"
if ! restic snapshots --tag hermes --tag hyacinth --tag runtime >/dev/null 2>&1; then
  if repo_config_exists; then
    fail "Restic repository exists but cannot be opened; check password/backend"
  fi
  log "Restic repository not initialized; initializing"
  restic init
fi

log "creating Restic snapshot from CT runtime staging dir"
restic backup "$SNAPSHOT_DIR" \
  --host hyacinth \
  --tag hermes \
  --tag hyacinth \
  --tag runtime \
  --exclude-if-present .nobackup

if [[ "$APPLY_FORGET" = "1" ]]; then
  log "applying retention policy"
  restic forget \
    --tag hermes --tag hyacinth --tag runtime \
    --keep-daily 7 \
    --keep-weekly 8 \
    --keep-monthly 12 \
    --prune
else
  log "retention not applied (set HYACINTH_RESTIC_FORGET=1 to enable)"
fi

log "backup complete"
