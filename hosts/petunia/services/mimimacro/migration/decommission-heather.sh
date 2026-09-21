#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM=MIMIMACRO-DECOMMISSION-HEATHER
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../../.." && pwd)"
case "$MODE" in
  dry-run)
    cat <<'EOF'
DRY RUN: after validating Petunia publication, backup and replay, remove the drained temporary MimiMacro service, unit, token, binary, state and dedicated Unix user from Heather. MimiHome is preserved.
EOF
    exit 0 ;;
  apply) [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; } ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

"$ROOT/hosts/petunia/scripts/check.sh"
"$ROOT/hosts/petunia/services/mimimacro/check-publication.sh"
"$ROOT/hosts/petunia/services/mimimacro/run-continuity-check.sh" apply MIMIMACRO-CONTINUITY-PETUNIA

# shellcheck disable=SC2016 # Variables and checks are evaluated on Heather.
tailscale ssh root@heather 'set -euo pipefail
config=$(tailscale serve get-config --all)
if jq -e '\''.services["svc:mimimacro"] // empty'\'' <<<"$config" >/dev/null; then
  echo "Heather still advertises svc:mimimacro" >&2
  exit 1
fi
systemctl disable --now mimimacro.service >/dev/null 2>&1 || true
rm -f /etc/systemd/system/mimimacro.service
systemctl daemon-reload
rm -rf /etc/mimimacro /opt/mimimacro /var/lib/mimimacro
if id -u mimimacro >/dev/null 2>&1; then userdel mimimacro; fi
! ss -ltnH '\''( sport = :7331 )'\'' | grep -q .
for path in /etc/mimimacro /opt/mimimacro /var/lib/mimimacro /etc/systemd/system/mimimacro.service; do test ! -e "$path"; done
! id -u mimimacro >/dev/null 2>&1
systemctl is-active --quiet mimihome.service
'
printf '%s\n' 'Heather temporary MimiMacro runtime removed; MimiHome remains active and Petunia remains authoritative.'
