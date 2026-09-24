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

log "checking declared backup contract"
[[ "$(yq -r '.spec.backup.required' "$ROOT/hosts/anemone/inventory.yaml")" == "true" ]]
[[ "$(yq -r '.spec.backup.configured' "$ROOT/hosts/anemone/inventory.yaml")" == "true" ]]
[[ "$(yq -r '.spec.backup.strategy' "$ROOT/hosts/anemone/inventory.yaml")" == "restic" ]]

"$ROOT/hosts/anemone/services/mimifit/check.sh"
"$ROOT/hosts/anemone/services/mimifit/assistant-check.sh"
"$ROOT/hosts/anemone/services/pi-telegram-channel/check.sh"
"$ROOT/hosts/anemone/services/mimifit/web-check.sh"
"$ROOT/hosts/anemone/services/mimifit/backup/check.sh"

log "OK"
