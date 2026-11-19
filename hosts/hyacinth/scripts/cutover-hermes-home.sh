#!/usr/bin/env bash
# infra#903: move HERMES_HOME to /root/.hermes (hermes-config checkout) on Hyacinth.
# Usage: cutover-hermes-home.sh preflight
#        cutover-hermes-home.sh prepare|apply|rollback|finalize 903
# apply stages the updated units/scripts first; see cutover-hermes-home.py for the steps.
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
MODE="${1:-preflight}"
CONFIRM="${2:-}"
HERE="$(cd "$(dirname "$0")" && pwd)"
SVC="$HERE/../services"
STAGE=/root/.cache/hermes-903-stage

case "$MODE" in
  preflight) args=(preflight) ;;
  prepare|apply|rollback|finalize) args=("$MODE" --confirm "$CONFIRM") ;;
  *) echo "usage: $0 preflight | prepare|apply|rollback|finalize 903" >&2; exit 2 ;;
esac

if [[ "$MODE" == preflight || "$MODE" == apply ]]; then
  tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
  cp "$SVC/hermes-gateway/systemd/hermes-gateway.service" \
     "$SVC/hermes-gateway/systemd/hermes-desktop-backend.service" \
     "$SVC/hermes-gateway/systemd/ntn-update.service" \
     "$SVC/hermes-gateway/backup/hermes-runtime-restic-backup.env" \
     "$SVC/hermes-gateway/backup/prepare-backup-source.py" \
     "$SVC/hermes-gateway/bin/hermes-plannotator-annotate" \
     "$SVC/hermes-config/hermes-config-sync.sh" \
     "$SVC/hermes-config/hermes-config-sync.service" \
     "$SVC/hermes-config/hermes-config-sync.timer" "$tmp/"
  COPYFILE_DISABLE=1 tar --no-mac-metadata --no-xattrs -C "$tmp" -czf - . | ssh "$PROXMOX_NODE" \
    "pct exec ${CTID} -- sh -c 'umask 077; rm -rf $STAGE; mkdir -p $STAGE; tar -xzf - -C $STAGE'"
fi

ssh "$PROXMOX_NODE" "pct exec ${CTID} -- python3 - ${args[*]}" < "$HERE/cutover-hermes-home.py"
