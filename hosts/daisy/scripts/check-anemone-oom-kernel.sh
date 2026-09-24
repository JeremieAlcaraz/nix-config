#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
CONFIG="$ROOT/hosts/daisy/config/anemone-oom-kernel.conf"
TARGET="${DAISY_SSH_TARGET:-root@daisy}"
[[ -s "$CONFIG" ]] || { echo "missing kernel target config: $CONFIG" >&2; exit 1; }
# shellcheck source=/dev/null
source "$CONFIG"

ssh -o BatchMode=yes -o ConnectTimeout=10 "$TARGET" \
  "TARGET_KERNEL_RELEASE=$(printf %q "$TARGET_KERNEL_RELEASE") TARGET_KERNEL_PACKAGE=$(printf %q "$TARGET_KERNEL_PACKAGE") bash -s" <<'REMOTE'
set -euo pipefail
running="$(uname -r)"
[[ "$running" == "$TARGET_KERNEL_RELEASE" ]] || {
  echo "Daisy is running $running; expected reviewed fixed kernel $TARGET_KERNEL_RELEASE" >&2
  exit 1
}
dpkg-query -W -f='${db:Status-Status}\n' "$TARGET_KERNEL_PACKAGE" | grep -qx installed
test -s "/boot/vmlinuz-$TARGET_KERNEL_RELEASE"
printf 'Daisy fixed kernel check OK: %s\n' "$running"
REMOTE
