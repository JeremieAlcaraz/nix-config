#!/usr/bin/env bash
set -euo pipefail

CTID="${MIMIFIT_CTID:-132}"
CT_NAME="${MIMIFIT_CT_NAME:-anemone}"
PROXMOX_NODE="${MIMIFIT_PROXMOX_NODE:-daisy}"
TAILSCALE_TARGET="${MIMIFIT_TAILSCALE_TARGET:-$CT_NAME}"
EXPECTED_TAILSCALE_IP="${MIMIFIT_TAILSCALE_IP:-192.0.2.20}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"

log() { printf '[anemone-check] %s\n' "$*"; }
guest_sh() { tailscale ssh "root@$TAILSCALE_TARGET" "sh -lc $(printf '%q' "$1")"; }

log "checking CT placement on Daisy for first-class host Anemone"
ssh "root@$PROXMOX_NODE" "pct status '$CTID' | grep -q 'status: running'"
config="$(ssh "root@$PROXMOX_NODE" "pct config '$CTID'")"
grep -qx "hostname: $CT_NAME" <<<"$config"
grep -qx 'cores: 2' <<<"$config"
grep -qx 'memory: 2048' <<<"$config"
grep -qx 'swap: 2048' <<<"$config"
grep -qx 'onboot: 1' <<<"$config"
grep -Eq "^rootfs: .*subvol-${CTID}-disk-0" <<<"$config"
! grep -q 'basevol-106-disk-0' <<<"$config"
for tag in daisy ct production anemone pocketbase assistant web; do
  grep -Eq "^tags: .*($tag)(;|$)" <<<"$config"
done
! grep -Eq '^tags: .*crocus(;|$)' <<<"$config"

log "checking guest and Tailscale identities"
[[ "$(guest_sh hostname)" == "$CT_NAME" ]]
[[ "$(guest_sh "tailscale status --self | awk 'NR == 1 { print \$2 }'")" == "$CT_NAME" ]]
[[ "$(guest_sh 'tailscale ip -4')" == "$EXPECTED_TAILSCALE_IP" ]]

log "checking base services"
guest_sh 'systemctl is-active --quiet ssh tailscaled'
guest_sh 'test "$(systemctl --failed --no-legend | wc -l)" -eq 0'

log "checking persistent Tailscale service-host reconciliation"
service_host_check="$(cat <<'REMOTE'
set -eu
systemctl is-enabled --quiet anemone-tailscale-service-host.service
systemctl is-active --quiet anemone-tailscale-service-host.service
config="$(tailscale serve get-config --all)"
tab="$(printf '\t')"
while IFS="$tab" read -r service port mode; do
  [ "$mode" = http ]
  printf '%s\n' "$config" | jq -e --arg service "svc:$service" --arg endpoint "http://127.0.0.1:$port" \
    '.services[$service].endpoints["tcp:443"] == $endpoint and .services[$service].advertised != false' \
    >/dev/null
done </etc/anemone-tailscale-service-host/services.tsv
REMOTE
)"
guest_sh "$service_host_check"

log "checking declared backup contract"
# Keep this production check independent from Homebrew/Nix PATH initialization:
# the canonical inventory uses simple scalar fields in a bounded backup block.
backup_contract="$(awk '
  /^  backup:$/ { in_backup=1; next }
  in_backup && /^  [a-z_]+:$/ { exit }
  in_backup { print }
' "$ROOT/hosts/anemone/inventory.yaml")"
grep -Eq '^    required: true$' <<<"$backup_contract"
grep -Eq '^    configured: true$' <<<"$backup_contract"
grep -Eq '^    strategy: restic$' <<<"$backup_contract"

"$ROOT/hosts/anemone/services/mimifit/check.sh"
"$ROOT/hosts/anemone/services/mimifit/assistant-check.sh"
"$ROOT/hosts/anemone/services/pi-telegram-channel/check.sh"
"$ROOT/hosts/anemone/services/mimifit/web-check.sh"
"$ROOT/hosts/anemone/services/mimifit/backup/check.sh"

log "OK"
