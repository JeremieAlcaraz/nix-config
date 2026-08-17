#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
MANIFEST="$ROOT/hosts/anemone/services/mimifit/secrets/mimifit.yaml"
LEGACY_CONFIG="${PI_TELEGRAM_LEGACY_CONFIG:-$HOME/.pi.backup-20260810-200300/agent/telegram.json}"
PI_AUTH="${PI_TELEGRAM_AUTH_SOURCE:-$HOME/c/agents/harness/pi/auth.json}"
HOST="${PI_TELEGRAM_HOST:-anemone}"
CONFIRM="MIMIFIT-PI-TELEGRAM-PROD"

case "$MODE" in
  dry-run)
    cat <<EOF
Pi Telegram production secret plan
  encrypted manifest: $MANIFEST
  source bot metadata: $LEGACY_CONFIG
  source Pi auth: $PI_AUTH
  target: root@$HOST
  runtime files: /etc/pi-telegram-channel/{telegram-token,mimifit.env}
  agent auth: /var/lib/pi-telegram-channel/isolated/mimifit/agent/auth.json
No secret was read or transferred.
EOF
    exit 0 ;;
  prepare|apply) [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "confirmation must be $CONFIRM" >&2; exit 2; } ;;
  *) echo "Usage: $0 [dry-run|prepare|apply] [confirmation]" >&2; exit 2 ;;
esac

[[ "$(stat -f '%Lp' "$LEGACY_CONFIG")" == 600 ]] || { echo "legacy bot source must be mode 0600" >&2; exit 1; }
[[ "$(stat -f '%Lp' "$PI_AUTH")" == 600 ]]
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT; chmod 700 "$tmp"
if [[ "$MODE" == prepare ]]; then
  jq -e '.botToken|type=="string" and length>20' "$LEGACY_CONFIG" >/dev/null
  jq -e '.["openai-codex"]|type=="object"' "$PI_AUTH" >/dev/null
  jq -n --slurpfile legacy "$LEGACY_CONFIG" --slurpfile auth "$PI_AUTH" \
    '{bot_token:$legacy[0].botToken,codex_auth:$auth[0]["openai-codex"]}' >"$tmp/value.json"
  sops set --value-file "$MANIFEST" '["pi_telegram_channel"]' "$tmp/value.json" >/dev/null
  sops -d "$MANIFEST" >/dev/null
  echo "Encrypted Pi Telegram secrets prepared."
  exit 0
fi
sops -d --output-type json "$MANIFEST" >"$tmp/secrets.json"
jq -er '.pi_telegram_channel.bot_token' "$tmp/secrets.json" >"$tmp/telegram-token"
jq -n --slurpfile s "$tmp/secrets.json" '{"openai-codex":$s[0].pi_telegram_channel.codex_auth}' >"$tmp/auth.json"
{
  printf 'MIMIFIT_POCKETBASE_IDENTITY=%s\n' "$(jq -er '.pocketbase.application_user.email' "$tmp/secrets.json")"
  printf 'MIMIFIT_POCKETBASE_PASSWORD=%s\n' "$(jq -er '.pocketbase.application_user.password' "$tmp/secrets.json")"
} >"$tmp/mimifit.env"
chmod 600 "$tmp"/*
tar -C "$tmp" -czf - telegram-token auth.json mimifit.env | tailscale ssh "root@$HOST" 'set -euo pipefail; tmp=$(mktemp -d); trap '\''rm -rf "$tmp"'\'' EXIT; tar -xzf - -C "$tmp"; install -d -o root -g pi-telegram-channel -m 0750 /etc/pi-telegram-channel; install -m 0600 -o root -g root "$tmp/telegram-token" /etc/pi-telegram-channel/telegram-token; id pi-telegram-channel >/dev/null; install -d -o pi-telegram-channel -g pi-telegram-channel -m 0700 /var/lib/pi-telegram-channel/isolated/mimifit/agent; install -m 0600 -o pi-telegram-channel -g pi-telegram-channel "$tmp/auth.json" /var/lib/pi-telegram-channel/isolated/mimifit/agent/auth.json; install -m 0640 -o root -g pi-telegram-channel "$tmp/mimifit.env" /etc/pi-telegram-channel/mimifit.env'
echo "Pi Telegram production secrets applied without restarting services."
