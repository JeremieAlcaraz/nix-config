#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage:
  stage-anemone-oom-kernel.sh dry-run
  stage-anemone-oom-kernel.sh apply DAISY-ANEMONE-OOM-KERNEL-STAGE
  stage-anemone-oom-kernel.sh rollback DAISY-ANEMONE-OOM-KERNEL-ROLLBACK

Apply installs the reviewed signed kernel and selects it for the next boot only.
It never reboots Daisy. Rollback only clears that one-shot boot selection.
EOF
}

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in dry-run|apply|rollback) ;; *) usage; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CONFIG="$ROOT/hosts/daisy/config/anemone-oom-kernel.conf"
TARGET="${DAISY_SSH_TARGET:-root@daisy}"
[[ -s "$CONFIG" ]] || { echo "missing kernel target config: $CONFIG" >&2; exit 1; }
# shellcheck source=/dev/null
source "$CONFIG"
for variable in TARGET_KERNEL_RELEASE TARGET_KERNEL_PACKAGE TARGET_KERNEL_PACKAGE_VERSION UPSTREAM_FIX_COMMIT; do
  [[ -n "${!variable:-}" ]] || { echo "missing $variable in $CONFIG" >&2; exit 1; }
done

cat <<EOF
Daisy kernel remediation plan for Anemone OOM issue
  target host:       $TARGET
  current baseline:  6.17.2-1-pve (observed 2026-09-24)
  package:           $TARGET_KERNEL_PACKAGE=$TARGET_KERNEL_PACKAGE_VERSION
  next boot release: $TARGET_KERNEL_RELEASE
  upstream fix:      $UPSTREAM_FIX_COMMIT
  reboot:            never performed by this command
EOF

if [[ "$MODE" == dry-run ]]; then
  echo 'DRY RUN: no SSH connection, package installation, boot selection or reboot was performed.'
  exit 0
fi

if [[ "$MODE" == rollback ]]; then
  [[ "$CONFIRMATION" == DAISY-ANEMONE-OOM-KERNEL-ROLLBACK ]] || {
    echo 'rollback requires exact confirmation: DAISY-ANEMONE-OOM-KERNEL-ROLLBACK' >&2
    exit 2
  }
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$TARGET" 'set -euo pipefail
    proxmox-boot-tool kernel unpin --next-boot || true
    proxmox-boot-tool refresh
    proxmox-boot-tool kernel list
  '
  echo 'Cleared the one-shot Daisy kernel selection. No package was removed and Daisy was not rebooted.'
  exit 0
fi

[[ "$CONFIRMATION" == DAISY-ANEMONE-OOM-KERNEL-STAGE ]] || {
  echo 'apply requires exact confirmation: DAISY-ANEMONE-OOM-KERNEL-STAGE' >&2
  exit 2
}

ssh -o BatchMode=yes -o ConnectTimeout=10 "$TARGET" \
  "TARGET_KERNEL_RELEASE=$(printf %q "$TARGET_KERNEL_RELEASE") TARGET_KERNEL_PACKAGE=$(printf %q "$TARGET_KERNEL_PACKAGE") TARGET_KERNEL_PACKAGE_VERSION=$(printf %q "$TARGET_KERNEL_PACKAGE_VERSION") bash -s" <<'REMOTE'
set -euo pipefail
[[ "$(uname -r)" != "$TARGET_KERNEL_RELEASE" ]] || { echo "target kernel is already running"; exit 0; }
apt-get update -qq
candidate="$(apt-cache policy "$TARGET_KERNEL_PACKAGE" | awk '/Candidate:/ { print $2; exit }')"
[[ "$candidate" == "$TARGET_KERNEL_PACKAGE_VERSION" ]] || {
  echo "refusing unreviewed kernel candidate: expected $TARGET_KERNEL_PACKAGE_VERSION, got ${candidate:-missing}" >&2
  exit 1
}
DEBIAN_FRONTEND=noninteractive apt-get install -y "$TARGET_KERNEL_PACKAGE=$TARGET_KERNEL_PACKAGE_VERSION"
test -s "/boot/vmlinuz-$TARGET_KERNEL_RELEASE"
proxmox-boot-tool kernel pin "$TARGET_KERNEL_RELEASE" --next-boot
proxmox-boot-tool refresh
proxmox-boot-tool kernel list
printf 'staged=%s running=%s\n' "$TARGET_KERNEL_RELEASE" "$(uname -r)"
REMOTE

echo 'Kernel staged and selected for the next boot. Daisy was not rebooted; use the reviewed maintenance runbook.'
