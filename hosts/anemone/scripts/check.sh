#!/usr/bin/env bash
set -euo pipefail

CTID="${ANEMONE_CTID:-132}"
PROXMOX_NODE="${ANEMONE_PROXMOX_NODE:-crocus}"
EXPECTED_HOST="${ANEMONE_HOST:-anemone}"

log() { printf '[anemone-check] %s\n' "$*"; }
pct_sh() {
  local script="$1"
  ssh "$PROXMOX_NODE" "pct exec '$CTID' -- sh -lc $(printf '%q' "$script")"
}

log "checking Proxmox state and declared configuration"
ssh "$PROXMOX_NODE" "pct status '$CTID' | grep -q 'status: running'"
config="$(ssh "$PROXMOX_NODE" "pct config '$CTID'")"
grep -qx "hostname: $EXPECTED_HOST" <<<"$config"
grep -qx 'cores: 2' <<<"$config"
grep -qx 'memory: 2048' <<<"$config"
grep -qx 'swap: 2048' <<<"$config"
grep -qx 'onboot: 1' <<<"$config"
grep -Eq "^rootfs: .*subvol-${CTID}-disk-0" <<<"$config"
! grep -q 'basevol-106-disk-0' <<<"$config"
for tag in crocus ct production anemone pocketbase; do
  grep -Eq "^tags: .*($tag)(;|$)" <<<"$config"
done

log "checking guest and Tailscale identities"
[[ "$(pct_sh 'hostname')" == "$EXPECTED_HOST" ]]
[[ "$(pct_sh "tailscale status --self | awk 'NR == 1 { print \$2 }'")" == "$EXPECTED_HOST" ]]

log "checking base services and failed units"
pct_sh 'systemctl is-active --quiet ssh tailscaled'
pct_sh 'test "$(systemctl --failed --no-legend | wc -l)" -eq 0'

log "checking isolation from application runtime"
pct_sh '! command -v docker >/dev/null 2>&1'
pct_sh '! command -v podman >/dev/null 2>&1'
pct_sh '! command -v containerd >/dev/null 2>&1'
pct_sh "! ss -ltn | grep -Eq '[:.]8090[[:space:]]'"

log "OK"
