#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TARGET="${BROWALLIA_TARGET:-jeremie@browallia}"
CONFIRMATION="apply-browallia-base"

case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

cat <<EOF
Browallia base convergence plan
  mode:        $MODE
  target:      $TARGET (Tailscale SSH)
  packages:    base administration and QEMU guest integration
  accounts:    locked browser-broker system account
  data paths:  /var/lib/browser-broker and /var/lib/browser-platform/profiles/scraping
  Tailscale:   canonical name browallia, tag:newmachine, key expiry disabled
  excluded:    Chrome, Xfce, KasmVNC, publication and backup
EOF

[[ "$MODE" == apply ]] || exit 0
[[ "${BROWALLIA_CONFIRM:-}" == "$CONFIRMATION" ]] || {
  echo "Refusing apply: set BROWALLIA_CONFIRM=$CONFIRMATION after reviewing the plan." >&2
  exit 1
}
command -v tailscale >/dev/null || { echo "tailscale CLI is required" >&2; exit 127; }

# This remote block is idempotent and contains no credentials.
tailscale ssh "$TARGET" 'sudo bash -se' <<'REMOTE'
set -euo pipefail
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl dbus gnupg openssh-server qemu-guest-agent sudo
systemctl enable --now ssh qemu-guest-agent tailscaled
if ! getent passwd browser-broker >/dev/null; then
  useradd --system --home-dir /var/lib/browser-broker --create-home --shell /usr/sbin/nologin browser-broker
fi
install -d -o browser-broker -g browser-broker -m 0750 /var/lib/browser-broker
if getent passwd browser >/dev/null && getent group browser-platform >/dev/null; then
  usermod -a -G browser-platform browser-broker
  install -d -o browser -g browser-platform -m 0750 /var/lib/browser-platform
  install -d -o browser -g browser-platform -m 0750 /var/lib/browser-platform/profiles
  install -d -o browser -g browser-platform -m 0700 /var/lib/browser-platform/profiles/scraping
else
  install -d -o browser-broker -g browser-broker -m 0750 /var/lib/browser-platform
  install -d -o browser-broker -g browser-broker -m 0750 /var/lib/browser-platform/profiles
  install -d -o browser-broker -g browser-broker -m 0750 /var/lib/browser-platform/profiles/scraping
fi
REMOTE

device_json="$(python3 "$ROOT/scripts/tailscale/ts-device-find.py" --hostname browallia)"
device_id="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' <<<"$device_json")"
python3 "$ROOT/scripts/tailscale/ts-device-configure.py" \
  --device-id "$device_id" \
  --expect-hostname browallia \
  --name browallia \
  --tag tag:newmachine \
  --disable-key-expiry \
  --apply

printf '%s\n' 'Browallia base convergence complete.'
