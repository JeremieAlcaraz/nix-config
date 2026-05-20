#!/usr/bin/env bash
# Check admin.jeremiealcaraz.com TLS certificate expiry and notify before outage.
# Intended runtime: admin-j12zdotcom CT (Debian + Caddy), with only curl/openssl/date.
set -euo pipefail

HOSTNAME_TO_CHECK="${ADMIN_CERT_HOSTNAME:-admin.jeremiealcaraz.com}"
PORT="${ADMIN_CERT_PORT:-443}"
WARN_DAYS="${ADMIN_CERT_WARN_DAYS:-30}"
URGENT_DAYS="${ADMIN_CERT_URGENT_DAYS:-7}"
CRITICAL_DAYS="${ADMIN_CERT_CRITICAL_DAYS:-1}"
STATE_FILE="${ADMIN_CERT_STATE_FILE:-/var/lib/j12z-admin/cert-expiry-alert.state}"
RUNBOOK_URL="${ADMIN_CERT_RUNBOOK_URL:-_docs/infra/ADMIN-CERTIFICATE-ALERTING.md}"
NTFY_URL="${NTFY_URL:-https://ntfy.sh}"
NTFY_TOPIC="${NTFY_TOPIC:-${NTFY_TOPIC_PREFIX:-j12z-prod}-ops}"
NTFY_TOKEN="${NTFY_TOKEN:-}"
NTFY_EMAIL="${NTFY_EMAIL:-}"
TELEGRAM_BOT_TOKEN="${TELEGRAM_BOT_TOKEN:-}"
TELEGRAM_CHAT_ID="${TELEGRAM_CHAT_ID:-}"
DRY_RUN=0
FORCE=0
SIMULATE_DAYS_LEFT="${ADMIN_CERT_SIMULATE_DAYS_LEFT:-}"

usage() {
  cat <<'EOF'
Usage: admin-cert-expiry-check.sh [--dry-run] [--force] [--simulate-days-left N]

Environment:
  ADMIN_CERT_HOSTNAME          Hostname to probe (default: admin.jeremiealcaraz.com)
  ADMIN_CERT_WARN_DAYS         Warning threshold (default: 30)
  ADMIN_CERT_URGENT_DAYS       Urgent threshold (default: 7)
  ADMIN_CERT_CRITICAL_DAYS     Critical threshold (default: 1)
  ADMIN_CERT_STATE_FILE        Once-per-cert/bucket state file
  NTFY_URL                     ntfy server URL (default: https://ntfy.sh)
  NTFY_TOPIC or NTFY_TOPIC_PREFIX  ntfy topic, default j12z-prod-ops
  NTFY_TOKEN                   Optional ntfy bearer token
  NTFY_EMAIL                   Optional email routed by ntfy Email header
  TELEGRAM_BOT_TOKEN           Optional Telegram bot token
  TELEGRAM_CHAT_ID             Optional Telegram chat ID
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --force) FORCE=1 ;;
    --simulate-days-left) shift; SIMULATE_DAYS_LEFT="${1:-}" ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || { echo "missing required command: $1" >&2; exit 127; }
}

require_cmd openssl
require_cmd curl
require_cmd date

has_gnu_date=0
if date -u -d '@0' '+%s' >/dev/null 2>&1; then
  has_gnu_date=1
fi

epoch_to_iso() {
  if [ "$has_gnu_date" -eq 1 ]; then
    date -u -d "@$1" '+%Y-%m-%dT%H:%M:%SZ'
  else
    date -u -r "$1" '+%Y-%m-%dT%H:%M:%SZ'
  fi
}

parse_cert_date_epoch() {
  if [ "$has_gnu_date" -eq 1 ]; then
    date -u -d "$1" +%s
  else
    date -u -j -f '%b %e %T %Y %Z' "$1" +%s
  fi
}

now_epoch=$(date -u +%s)
cert_pem=""
fingerprint="simulated"
expires_epoch=""
expires_iso=""

if [ -n "$SIMULATE_DAYS_LEFT" ]; then
  case "$SIMULATE_DAYS_LEFT" in
    ''|*[!0-9-]*) echo "--simulate-days-left expects an integer" >&2; exit 2 ;;
  esac
  days_left="$SIMULATE_DAYS_LEFT"
  expires_epoch=$((now_epoch + (days_left * 86400)))
  expires_iso=$(epoch_to_iso "$expires_epoch")
  fingerprint="simulated-${days_left}d"
else
  cert_pem=$(echo | openssl s_client \
    -connect "${HOSTNAME_TO_CHECK}:${PORT}" \
    -servername "$HOSTNAME_TO_CHECK" \
    -showcerts 2>/dev/null \
    | openssl x509 -outform PEM)

  if [ -z "$cert_pem" ]; then
    echo "failed to read TLS certificate for ${HOSTNAME_TO_CHECK}:${PORT}" >&2
    exit 1
  fi

  not_after=$(printf '%s\n' "$cert_pem" | openssl x509 -noout -enddate | sed 's/^notAfter=//')
  expires_epoch=$(parse_cert_date_epoch "$not_after")
  expires_iso=$(epoch_to_iso "$expires_epoch")
  fingerprint=$(printf '%s\n' "$cert_pem" | openssl x509 -noout -fingerprint -sha256 | sed 's/^sha256 Fingerprint=//' | tr -d ':')
  seconds_left=$((expires_epoch - now_epoch))
  days_left=$((seconds_left / 86400))
  if [ "$seconds_left" -lt 0 ] && [ $((seconds_left % 86400)) -ne 0 ]; then
    days_left=$((days_left - 1))
  fi
fi

severity="ok"
priority=2
tags="white_check_mark"
if [ "$days_left" -lt 0 ]; then
  severity="expired"
  priority=5
  tags="x,rotating_light"
elif [ "$days_left" -le "$CRITICAL_DAYS" ]; then
  severity="critical"
  priority=5
  tags="x,warning"
elif [ "$days_left" -le "$URGENT_DAYS" ]; then
  severity="urgent"
  priority=4
  tags="warning"
elif [ "$days_left" -le "$WARN_DAYS" ]; then
  severity="warning"
  priority=3
  tags="warning"
fi

state_key="${fingerprint}:${severity}"
last_key=""
if [ -f "$STATE_FILE" ]; then
  last_key=$(cat "$STATE_FILE" 2>/dev/null || true)
fi

title="Admin TLS ${severity}: ${HOSTNAME_TO_CHECK} expires in ${days_left}d"
message=$(cat <<EOF
hostname=${HOSTNAME_TO_CHECK}
severity=${severity}
days_left=${days_left}
expires_at=${expires_iso}
runbook=${RUNBOOK_URL}
EOF
)

printf 'hostname=%s\nseverity=%s\ndays_left=%s\nexpires_at=%s\nfingerprint_sha256=%s\n' \
  "$HOSTNAME_TO_CHECK" "$severity" "$days_left" "$expires_iso" "$fingerprint"

if [ "$severity" = "ok" ] && [ "$FORCE" -ne 1 ] && [ "$DRY_RUN" -ne 1 ]; then
  echo "certificate outside alert thresholds; no notification sent"
  exit 0
fi

if [ "$state_key" = "$last_key" ] && [ "$FORCE" -ne 1 ] && [ "$DRY_RUN" -ne 1 ]; then
  echo "notification already sent for state ${state_key}; no duplicate sent"
  exit 0
fi

send_ntfy() {
  local headers=(-H "Title: ${title}" -H "Priority: ${priority}" -H "Tags: ${tags}" -H "Markdown: no")
  if [ -n "$NTFY_TOKEN" ]; then headers+=(-H "Authorization: Bearer ${NTFY_TOKEN}"); fi
  curl -fsS -X POST "${NTFY_URL%/}/${NTFY_TOPIC}" "${headers[@]}" --data-binary "$message" >/dev/null
}

send_email_via_ntfy() {
  [ -n "$NTFY_EMAIL" ] || return 2
  [ -n "$NTFY_TOKEN" ] || return 3

  local headers=(-H "Title: ${title}" -H "Priority: ${priority}" -H "Tags: ${tags}" -H "Markdown: no" -H "Email: ${NTFY_EMAIL}" -H "Authorization: Bearer ${NTFY_TOKEN}")
  curl -fsS -X POST "${NTFY_URL%/}/${NTFY_TOPIC}" "${headers[@]}" --data-binary "$message" >/dev/null
}

send_telegram() {
  [ -n "$TELEGRAM_BOT_TOKEN" ] && [ -n "$TELEGRAM_CHAT_ID" ] || return 2
  local text
  text="${title}

${message}"
  curl -fsS -X POST "https://api.telegram.org/bot${TELEGRAM_BOT_TOKEN}/sendMessage" \
    -d "chat_id=${TELEGRAM_CHAT_ID}" \
    --data-urlencode "text=${text}" >/dev/null
}

if [ "$DRY_RUN" -eq 1 ]; then
  echo "dry_run=1"
  echo "ntfy_topic=${NTFY_TOPIC}"
  if [ -n "$NTFY_EMAIL" ] && [ -n "$NTFY_TOKEN" ]; then echo "email=configured_via_ntfy"; elif [ -n "$NTFY_EMAIL" ]; then echo "email=requires_ntfy_token"; else echo "email=not_configured"; fi
  if [ -n "$TELEGRAM_BOT_TOKEN" ] && [ -n "$TELEGRAM_CHAT_ID" ]; then echo "telegram=configured"; else echo "telegram=not_configured"; fi
  printf 'title=%s\nmessage<<EOF\n%s\nEOF\n' "$title" "$message"
  exit 0
fi

send_ntfy
echo "ntfy=sent topic=${NTFY_TOPIC}"

email_status="not_configured"
if send_email_via_ntfy; then
  email_status="sent_via_ntfy"
else
  case "$?" in
    2) email_status="not_configured" ;;
    3) email_status="skipped_requires_ntfy_token" ;;
    *) email_status="failed" ;;
  esac
fi
echo "email=${email_status}"

if send_telegram; then
  echo "telegram=sent"
else
  echo "telegram=not_configured"
fi

mkdir -p "$(dirname "$STATE_FILE")"
printf '%s' "$state_key" > "$STATE_FILE"
