#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

SECRETS_FILE="${ORCHID_SOPS_SECRETS_FILE:-$ORCHID_DIR/../../hosts/orchid/secrets/orchid.yaml}"
ENV_FILE="${ORCHID_ANDROID_ENV_FILE:-$ORCHID_DIR/.secrets/android.env}"

usage() {
  cat <<USAGE
Usage: $0

Render Orchid's local runtime .env from the encrypted sops secret:

  source: $SECRETS_FILE
  target: $ENV_FILE

The target file is local, chmod 600, and intentionally ignored by Git.
USAGE
}

case "${1:-}" in
  -h|--help|help)
    usage
    exit 0
    ;;
  '')
    ;;
  *)
    echo "Unknown argument: $1" >&2
    usage >&2
    exit 2
    ;;
esac

command -v sops >/dev/null 2>&1 || {
  echo "sops is required to render Orchid secrets." >&2
  exit 1
}

[[ -f "$SECRETS_FILE" ]] || {
  echo "Encrypted secrets file not found: $SECRETS_FILE" >&2
  exit 1
}

umask 077
mkdir -p "$(dirname "$ENV_FILE")"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

sops --decrypt "$SECRETS_FILE" > "$tmp"

pin="$(
  python3 - "$tmp" <<'PY'
import sys
pin = None
for line in open(sys.argv[1]):
    stripped = line.strip()
    if not stripped or stripped.startswith('#'):
        continue
    if stripped.startswith('android_dev_pin:'):
        pin = stripped.split(':', 1)[1].strip().strip('"').strip("'")
        break
if not pin:
    raise SystemExit('Missing android_dev_pin in decrypted secret')
print(pin)
PY
)"

if [[ -z "$pin" ]]; then
  echo "android_dev_pin decrypted to an empty value" >&2
  exit 1
fi

printf 'ANDROID_DEV_PIN=%s\n' "$pin" > "$ENV_FILE"
chmod 600 "$ENV_FILE"
echo "Rendered Orchid Android env to $ENV_FILE"
