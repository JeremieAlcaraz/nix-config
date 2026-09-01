#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRM="${2:-}"
[[ "$MODE" == dry-run || "$MODE" == apply ]] || { echo "usage: $0 [dry-run|apply] [azalea]" >&2; exit 2; }

cat <<EOF
Azalea Content Restic recovery proof
  mode:       $MODE
  repository: rclone:gdrive_capsule:content
  backup:     writers stopped during snapshot preparation
  restore:    isolated under /var/tmp
  active data: never replaced
EOF
if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no service, timer, backup, restore or active data mutation."
  exit 0
fi
[[ "$CONFIRM" == azalea ]] || { echo "apply requires exact confirmation: azalea" >&2; exit 2; }

# The remote script owns bounded writer downtime and always attempts recovery.
# shellcheck disable=SC2016
tailscale ssh root@azalea 'bash -s' <<'REMOTE'
set -euo pipefail
service_was_active=0
timer_was_active=0
restore=""
recover() {
  [[ -z "$restore" ]] || rm -rf "$restore"
  if [[ "$timer_was_active" == 1 ]]; then systemctl start content-publish.timer 2>/dev/null || true; fi
  if [[ "$service_was_active" == 1 ]]; then systemctl start content.service 2>/dev/null || true; fi
}
trap recover EXIT

systemctl is-active --quiet content.service && service_was_active=1 || true
systemctl is-active --quiet content-publish.timer && timer_was_active=1 || true
systemctl stop content-publish.timer content-publish.service content.service 2>/dev/null || true
/opt/daisy-apps/_shared/restic-trigger.sh content 1800 5

tree_digest() {
  python3 - "$1" <<'PY'
import hashlib
import sys
from pathlib import Path
root = Path(sys.argv[1])
digest = hashlib.sha256()
for path in sorted(item for item in root.rglob('*') if item.is_file()):
    digest.update(path.relative_to(root).as_posix().encode())
    digest.update(b'\0')
    digest.update(hashlib.sha256(path.read_bytes()).digest())
print(digest.hexdigest())
PY
}

export RESTIC_PASSWORD_FILE=/root/.config/restic/password
repo=rclone:gdrive_capsule:content
live=/opt/daisy-apps/content/backup-source
[[ -d "$live/serve-root" && -d "$live/kiwi-state" && -d "$live/surreal" && -f "$live/metadata/prepared-at.txt" ]]
live_digest=$(tree_digest "$live")
live_count=$(find "$live" -type f | wc -l | tr -d ' ')
restore=$(mktemp -d /var/tmp/content-restic-restore.XXXXXX)
snapshot=$(restic snapshots --no-lock --repo "$repo" --host azalea --tag content --latest 1 --json | jq -er '.[0].id')
restic restore "$snapshot" --repo "$repo" --target "$restore"
restored="$restore/opt/daisy-apps/content/backup-source"
[[ -d "$restored/serve-root" && -d "$restored/kiwi-state" && -d "$restored/surreal" ]]
[[ -f "$restored/serve-root/index.md" && -f "$restored/metadata/prepared-at.txt" ]]
[[ -z "$(find "$restored" -type l -print -quit)" ]]
restored_digest=$(tree_digest "$restored")
restored_count=$(find "$restored" -type f | wc -l | tr -d ' ')
[[ "$restored_digest" == "$live_digest" && "$restored_count" == "$live_count" ]]
[[ "$(tree_digest "$live")" == "$live_digest" ]]
printf 'Content isolated Restic restore passed snapshot=%s files=%s\n' "${snapshot:0:12}" "$restored_count"
recover
trap - EXIT
for _ in $(seq 1 60); do
  if curl -fsS --max-time 2 http://127.0.0.1:3011/api/kiwi/tree >/dev/null 2>&1; then exit 0; fi
  sleep 1
done
exit 1
REMOTE
