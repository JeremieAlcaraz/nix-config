#!/usr/bin/env bash
# restic-prune.sh — prune all repos (keep 7 days)
set -euo pipefail

export RESTIC_PASSWORD
RESTIC_PASSWORD="$(grep '^RESTIC_PASSWORD=' /root/.config/restic/env | tr -d "'" | cut -d= -f2)"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-/root/.cache}"
mkdir -p "${XDG_CACHE_HOME}"

REPOS=(
  "rclone:gdrive_capsule:garage"
  "rclone:gdrive_capsule:twenty"
  "rclone:gdrive_capsule:memos"
  "rclone:gdrive_capsule:vikunja"
  "rclone:gdrive_capsule:moodboard"
  # Keep inspiration out of central prune until backup cutover: it is a cold copy of moodboard for rollback.
  "rclone:gdrive_capsule:prompt-lib-img"
)
KEEP_DAYS=7
LOG="/var/log/restic-prune.log"

log() { echo "[$(date '+%Y-%m-%d %H:%M:%S')] $*" | tee -a "${LOG}"; }

log "=== Restic prune started ==="

for repo in "${REPOS[@]}"; do
  repo_name="${repo##*:}"
  log "Pruning ${repo_name}..."
  # Clear stale locks before pruning. This is safe for old abandoned locks and
  # prevents one stuck repo (notably twenty) from accumulating snapshots.
  restic unlock --repo "${repo}" 2>&1 | tee -a "${LOG}" || log "[WARN] ${repo_name} unlock failed"

  if restic forget \
    --repo "${repo}" \
    --keep-daily "${KEEP_DAYS}" \
    --prune \
    2>&1 | tee -a "${LOG}"; then
    log "[OK] ${repo_name} pruned"
  else
    log "[WARN] ${repo_name} prune failed"
  fi
done

log "=== Restic prune done ==="