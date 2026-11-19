#!/usr/bin/env bash
# Host-scoped Notion CLI operations. Never restart Hermes or reveal credentials.
set -euo pipefail
MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WORKLOAD="$ROOT/hosts/hyacinth/services/hermes-gateway"
CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
[[ "$CTID" =~ ^[0-9]+$ ]] || { echo 'invalid HYACINTH_CTID' >&2; exit 2; }
# #901: any CT other than 136 (production since the cutover) is a recreation rehearsal and must be named as such.
TARGET_NAME=hyacinth; [[ "$CTID" == 136 ]] || TARGET_NAME=hyacinth-rehearsal
# shellcheck disable=SC2029 # Only constant mode-specific commands reach this function.
remote() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" "pct exec ${CTID} -- bash -c $(printf '%q' "set -euo pipefail; $1")"; }
case "$MODE" in
  dry-run) echo "Hyacinth CT${CTID}: official stable ntn, verified isolated candidate, atomic promotion, daily timer; no download/SSH/secret/mutation."; exit 0 ;;
  check) remote '/root/c/hermes-agent/venv/bin/python /usr/local/lib/hyacinth/ntn-updater.py check; systemctl is-enabled ntn-update.timer; systemctl is-active ntn-update.timer'; exit 0 ;;
  update) remote 'systemctl start ntn-update.service; /root/c/hermes-agent/venv/bin/python /usr/local/lib/hyacinth/ntn-updater.py check'; exit 0 ;;
  pause) remote 'systemctl disable --now ntn-update.timer'; exit 0 ;;
  rollback) remote 'systemctl disable --now ntn-update.timer; /root/c/hermes-agent/venv/bin/python /usr/local/lib/hyacinth/ntn-updater.py rollback'; exit 0 ;;
  apply) [[ "${2:-}" == "$TARGET_NAME" ]] || { echo "apply requires exact target: apply $TARGET_NAME" >&2; exit 2; } ;;
  *) echo 'usage: ntn-setup.sh [dry-run|check|apply hyacinth|update|pause|rollback]' >&2; exit 2 ;;
esac
PRIVATE="$(mktemp -d)"; trap 'rm -rf "$PRIVATE"' EXIT
chmod 0700 "$PRIVATE"
cp "$ROOT/hosts/hyacinth/scripts/ntn-updater.py" "$PRIVATE/"
cp "$WORKLOAD/bin/ntn-managed" "$WORKLOAD/systemd/ntn-update.service" "$WORKLOAD/systemd/ntn-update.timer" "$PRIVATE/"
# tar contains only reviewed non-secret source files. Stage before publishing launcher.
# shellcheck disable=SC2016 # These variables belong to the remote shell.
STAGE='set -euo pipefail
[ "$(hostname)" = '"$TARGET_NAME"' ] || { echo "Refusing: CT is not '"$TARGET_NAME"'" >&2; exit 1; }
umask 077
staging=$(mktemp -d)
trap '\''rm -rf "$staging"'\'' EXIT
tar -xf - -C "$staging"
if test -e /usr/local/bin/ntn || test -L /usr/local/bin/ntn; then
  test -f /opt/ntn/.infra-managed || { echo "Unmanaged ntn installation: refusing replacement" >&2; exit 1; }
fi
mkdir -p /usr/local/lib/hyacinth /opt/ntn
install -m 0644 "$staging/ntn-updater.py" /usr/local/lib/hyacinth/.ntn-updater.py.new
mv /usr/local/lib/hyacinth/.ntn-updater.py.new /usr/local/lib/hyacinth/ntn-updater.py
/root/c/hermes-agent/venv/bin/python /usr/local/lib/hyacinth/ntn-updater.py update
install -m 0755 "$staging/ntn-managed" /usr/local/bin/.ntn.new
mv /usr/local/bin/.ntn.new /usr/local/bin/ntn
install -m 0644 "$staging/ntn-update.service" /etc/systemd/system/ntn-update.service
install -m 0644 "$staging/ntn-update.timer" /etc/systemd/system/ntn-update.timer
printf "infra #845\n" >/opt/ntn/.infra-managed
systemctl daemon-reload
systemctl enable --now ntn-update.timer
systemctl is-active --quiet ntn-update.timer
'
# shellcheck disable=SC2029 # Reviewed constant script is quoted for the remote shell.
COPYFILE_DISABLE=1 tar --format ustar -C "$PRIVATE" -cf - ntn-updater.py ntn-managed ntn-update.service ntn-update.timer | \
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" "pct exec ${CTID} -- bash -c $(printf '%q' "$STAGE")"
