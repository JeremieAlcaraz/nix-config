#!/usr/bin/env bash
# shellcheck disable=SC2016 # Single-quoted program is evaluated intentionally on Jonquil.
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
SNAPSHOT="${3:-$HOME/.local/state/mimijob/pocketbase-snapshots/mimijob-pocketbase-20260917T164906Z.tar.gz}"
CONFIRM=MIMIJOB-INITIAL-DATA-JONQUIL
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REMOTE_HOST="${JONQUIL_TAILSCALE_TARGET:-root@jonquil}"
# shellcheck disable=SC1091
source "$ROOT/initial-data.conf"

case "$MODE" in
  dry-run) ;;
  apply) [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 1; } ;;
  *) echo "Usage: import-initial-data.sh [dry-run|apply] [confirmation] [snapshot.tar.gz]" >&2; exit 2 ;;
esac

"$ROOT/validate-initial-data.sh" "$SNAPSHOT"
cat <<EOF
Jonquil Mimijob initial-data plan
  mode:          $MODE
  snapshot:      $(basename "$SNAPSHOT")
  archive SHA:   $MIMIJOB_INITIAL_ARCHIVE_SHA256
  target:        $REMOTE_HOST:/var/lib/mimijob/pocketbase
  expected:      $MIMIJOB_EXPECTED_USERS user, $MIMIJOB_EXPECTED_JOB_POSTS jobs, $MIMIJOB_EXPECTED_PROFILE_SETTINGS foundation, $MIMIJOB_EXPECTED_APPLICATION_PROFILES profile, $MIMIJOB_EXPECTED_JOB_FIT_ASSESSMENTS assessment
  transaction:   validate -> stop writer -> retain rollback -> atomic promote -> restart twice -> validate

Excluded: migrations, new superusers, Restic, Tailscale Serve/Funnel, Proxmox, Notion and mirror writes.
EOF
if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: snapshot was validated locally; no SSH, transfer, service stop or remote data mutation was performed."
  exit 0
fi

command -v tailscale >/dev/null 2>&1 || { echo "tailscale CLI is required" >&2; exit 127; }
LOCAL_STAGE="$(mktemp -d)"
trap 'rm -rf "$LOCAL_STAGE"' EXIT
chmod 700 "$LOCAL_STAGE"
install -d -m 0700 "$LOCAL_STAGE/artifacts"
for file in initial-data.conf validate-initial-data.sh check-initial-data.sh apply-initial-data.sh; do
  install -m 0600 "$ROOT/$file" "$LOCAL_STAGE/$file"
done
for file in "$SNAPSHOT" "$SNAPSHOT.manifest.json" "$SNAPSHOT.sha256"; do
  install -m 0600 "$file" "$LOCAL_STAGE/artifacts/$(basename "$file")"
done

COPYFILE_DISABLE=1 tar -C "$LOCAL_STAGE" -czf - . | \
  tailscale ssh "$REMOTE_HOST" \
  'set -euo pipefail; stage=$(mktemp -d /var/lib/mimijob/.initial-upload.XXXXXX); trap '\''rm -rf "$stage"'\'' EXIT; chmod 0700 "$stage"; tar --no-same-owner -xzf - -C "$stage"; chmod 0700 "$stage/apply-initial-data.sh" "$stage/validate-initial-data.sh" "$stage/check-initial-data.sh"; "$stage/apply-initial-data.sh" "$stage"'
