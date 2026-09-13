#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-plan}"
CONFIRMATION="${2:-}"
CTID="${CALENDULA_CTID:-110}"
CROCUS_HOST="${CALENDULA_CROCUS_HOST:-crocus}"
DASHBOARD_USER="${MIMIREMIND_DASHBOARD_USER:you@example.com}"
ENVIRONMENT_FILE=/opt/reminderd/.env

[[ "$MODE" == plan || "$MODE" == apply ]] || { echo "usage: $0 [plan|apply] [confirmation]" >&2; exit 2; }
[[ "$DASHBOARD_USER" =~ ^[^[:space:],@]+@[^[:space:],@]+$ ]] || { echo "invalid Tailscale dashboard login" >&2; exit 2; }

cat <<EOF
Calendula MimiRemind dashboard identity plan
  mode:       $MODE
  CT:         $CROCUS_HOST/$CTID
  login:      $DASHBOARD_USER
  env file:   $ENVIRONMENT_FILE (preserve all existing values)
  restart:    none (the reviewed binary deployment applies the setting)
  Tailscale:  no policy or Serve mutation
EOF

[[ "$MODE" == plan ]] && { echo "DRY RUN: no SSH or environment mutation performed."; exit 0; }
expected="dashboard-user:$DASHBOARD_USER"
[[ "$CONFIRMATION" == "$expected" ]] || { echo "exact confirmation required: $expected" >&2; exit 2; }

ssh "$CROCUS_HOST" "pct exec '$CTID' -- bash -s -- '$ENVIRONMENT_FILE' '$DASHBOARD_USER'" <<'REMOTE'
set -euo pipefail
environment_file="$1"
dashboard_user="$2"
[[ -f "$environment_file" ]]
[[ "$(stat -c '%U:%G:%a' "$environment_file")" == root:root:600 ]]
temporary="$(mktemp "${environment_file}.dashboard.XXXXXX")"
trap 'rm -f "$temporary"' EXIT
awk '!/^MIMIREMIND_DASHBOARD_USERS=/' "$environment_file" >"$temporary"
printf '\nMIMIREMIND_DASHBOARD_USERS=%s\n' "$dashboard_user" >>"$temporary"
install -m 0600 -o root -g root "$temporary" "$environment_file"
grep -Fxq "MIMIREMIND_DASHBOARD_USERS=$dashboard_user" "$environment_file"
REMOTE

echo "MimiRemind dashboard identity allowlist installed without restarting the service"
