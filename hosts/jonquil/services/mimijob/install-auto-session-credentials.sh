#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
RUNTIME_FILE="$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh"
EMAIL_SOURCE="${MIMIJOB_BOOTSTRAP_EMAIL_SOURCE:-}"
PASSWORD_SOURCE="${MIMIJOB_BOOTSTRAP_PASSWORD_SOURCE:-}"
HOST=jonquil

cat <<'PLAN'
Mimijob transparent auto-session credential plan
  authentication: PocketBase user token and owner scope remain required internally
  browser UX:     /api/dev-session authenticates the existing owner automatically
  runtime files:  /etc/mimijob/bootstrap-email and bootstrap-password (root:root 0600)
  systemd:        LoadCredential; values never enter Git, argv, runtime.env or logs
  recovery:       caller materializes reviewed values from 1Password into mode-0600 files
PLAN

case "$MODE" in
  dry-run)
    RUNTIME_FILE_SOURCE="$EMAIL_SOURCE" "$RUNTIME_FILE" --host "$HOST" --destination /etc/mimijob/bootstrap-email --mode 0600 dry-run
    RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" --host "$HOST" --destination /etc/mimijob/bootstrap-password --mode 0600 dry-run
    echo 'DRY RUN: no credential was read, authenticated, transferred or installed.'
    exit 0
    ;;
  apply) ;;
  *) echo "usage: $0 [dry-run|apply] [MIMIJOB-AUTOSESSION-JONQUIL]" >&2; exit 2 ;;
esac

[[ "$CONFIRMATION" == MIMIJOB-AUTOSESSION-JONQUIL ]] || {
  echo 'exact confirmation required: MIMIJOB-AUTOSESSION-JONQUIL' >&2
  exit 2
}
for source in "$EMAIL_SOURCE" "$PASSWORD_SOURCE"; do
  [[ -n "$source" && -s "$source" ]] || { echo 'both credential source files are required' >&2; exit 1; }
  [[ "$(stat -f %Lp "$source")" == 600 ]] || { echo 'credential source files must use mode 0600' >&2; exit 1; }
done
email_length="$(tr -d '\r\n' <"$EMAIL_SOURCE" | wc -c | tr -d ' ')"
password_length="$(tr -d '\r\n' <"$PASSWORD_SOURCE" | wc -c | tr -d ' ')"
grep -Eq '^[^[:space:]@]+@[^[:space:]@]+$' "$EMAIL_SOURCE" || { echo 'bootstrap email shape is invalid' >&2; exit 1; }
[[ "$email_length" -le 254 ]] || { echo 'bootstrap email is too long' >&2; exit 1; }
[[ "$password_length" -ge 24 ]] || { echo 'bootstrap password is too short' >&2; exit 1; }

payload="$(mktemp)"
response="$(mktemp)"
cleanup() { rm -f "$payload" "$response"; }
trap cleanup EXIT
chmod 0600 "$payload" "$response"
python3 - "$EMAIL_SOURCE" "$PASSWORD_SOURCE" "$payload" <<'PY'
import json
import sys
email_path, password_path, output_path = sys.argv[1:]
with open(email_path, encoding="utf-8") as handle:
    identity = handle.read().strip()
with open(password_path, encoding="utf-8") as handle:
    password = handle.read().strip()
with open(output_path, "w", encoding="utf-8") as handle:
    json.dump({"identity": identity, "password": password}, handle)
PY
curl -fsS --max-time 15 -H 'content-type: application/json' --data-binary "@$payload" \
  https://host.tailnet.example/api/collections/users/auth-with-password >"$response"
jq -e '.token | type == "string" and length > 20' "$response" >/dev/null
jq -e '.record.id | type == "string" and length > 0' "$response" >/dev/null
echo 'Existing PocketBase owner credentials authenticated without printing values.'

RUNTIME_FILE_SOURCE="$EMAIL_SOURCE" "$RUNTIME_FILE" --host "$HOST" --destination /etc/mimijob/bootstrap-email --mode 0600 apply
RUNTIME_FILE_SOURCE="$PASSWORD_SOURCE" "$RUNTIME_FILE" --host "$HOST" --destination /etc/mimijob/bootstrap-password --mode 0600 apply

echo 'Mimijob auto-session credentials installed; runtime was not restarted.'
