#!/usr/bin/env bash
set -euo pipefail

CTID="${LAVENDER_CTID:-135}"
CT_NAME="${LAVENDER_CT_NAME:-lavender}"
PROXMOX_NODE="${LAVENDER_PROXMOX_NODE:-daisy}"
TARGET="${LAVENDER_TARGET:-root@lavender}"

log() { printf '[lavender-check] %s\n' "$*"; }

log "checking Proxmox placement and resource boundary"
ssh -o BatchMode=yes "root@$PROXMOX_NODE" "pct status '$CTID' | grep -q 'status: running'"
config="$(ssh -o BatchMode=yes "root@$PROXMOX_NODE" "pct config '$CTID'")"
grep -qx "hostname: $CT_NAME" <<<"$config"
grep -qx 'cores: 8' <<<"$config"
grep -qx 'memory: 12288' <<<"$config"
grep -qx 'swap: 2048' <<<"$config"
grep -qx 'onboot: 1' <<<"$config"
grep -Eq '^rootfs: local-zfs:.*size=160G(,|$)' <<<"$config"
for tag in android-builder daisy lavender; do
  grep -Eq "^tags: .*($tag)(;|$)" <<<"$config"
done

log "checking native Android builder boundary"
# The single-quoted script expands only on Lavender.
# shellcheck disable=SC2016
tailscale ssh "$TARGET" 'set -euo pipefail
  test "$(hostname)" = lavender
  systemctl is-active --quiet ssh tailscaled android-builder-runner.service
  test "$(systemctl --failed --no-legend | wc -l)" -eq 0
  test -x /opt/android-builder/run-profile.sh
  test -x /opt/android-builder/run-locked.sh
  test -x /opt/android-builder/run-managed.sh
  test -x /opt/android-builder/cancel-build.sh
  test -s /opt/android-builder/data/.runner
  test "$(stat -c %a /opt/android-builder/runner.env)" = 400
  /opt/android-builder/check-capacity.sh
  for command in curl git jq nix node npm python3 rsync shellcheck; do
    command -v "$command" >/dev/null
  done
  nix_version="$(nix --extra-experimental-features "nix-command flakes" --version | awk "{print \$3}")"
  dpkg --compare-versions "$nix_version" ge 2.18
  jq -e '\''(.labels | sort) == (["android-builder:host","android:host","expo-android:host","flutter-android:host","gradle:host","kotlin:host"] | sort)'\'' /opt/android-builder/data/.runner >/dev/null
  ! command -v docker >/dev/null 2>&1
  ! command -v podman >/dev/null 2>&1
'

log "OK"
