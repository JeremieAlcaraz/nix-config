#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: cal-worker-render-secrets.sh <ct-host> <decompress-enabled> [disabled|dry-run|apply] [dry-run|apply]

Render the Calendar and optional Gmail OAuth environment from Daisy's SOPS file.
The reminder job remains disabled unless its mode is explicitly dry-run or apply.
For backward compatibility, the third argument may be the deployment mode.
EOF
}

CT_HOST="${1:-}"
SCENARIO_ENABLED="${2:-}"
REMINDERS_MODE="${3:-disabled}"
MODE="${4:-dry-run}"
if [[ "${REMINDERS_MODE}" == "dry-run" || "${REMINDERS_MODE}" == "apply" ]] && [[ $# -eq 3 ]]; then
  MODE="${REMINDERS_MODE}"
  REMINDERS_MODE="disabled"
fi
[[ -n "${CT_HOST}" ]] || { usage >&2; exit 2; }
[[ "${SCENARIO_ENABLED}" == "true" || "${SCENARIO_ENABLED}" == "false" ]] || { usage >&2; exit 2; }
[[ "${REMINDERS_MODE}" == "disabled" || "${REMINDERS_MODE}" == "dry-run" || "${REMINDERS_MODE}" == "apply" ]] || { usage >&2; exit 2; }
[[ "${MODE}" == "dry-run" || "${MODE}" == "apply" ]] || { usage >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
"$ROOT/hosts/daisy/scripts/resolve-app-dir.sh" cal-worker "$CT_HOST" >/dev/null
SECRETS_FILE="${DAISY_SECRETS_FILE:-${ROOT}/hosts/daisy/secrets/daisy.yaml}"

cat <<EOF
cal-worker secret deployment
  target:                  root@${CT_HOST}
  source:                  ${SECRETS_FILE} (SOPS encrypted)
  decompress enabled:      ${SCENARIO_ENABLED}
  daily reminders mode:    ${REMINDERS_MODE}
  destination:             /etc/cal-worker/cal-worker.env (0600)
  deployment mode:         ${MODE}
EOF

if [[ "${MODE}" != "apply" ]]; then
  echo "DRY RUN: no secret was decrypted or transferred."
  exit 0
fi

command -v sops >/dev/null 2>&1 || { echo "sops is required" >&2; exit 1; }
[[ -f "${SECRETS_FILE}" ]] || { echo "missing encrypted secrets: ${SECRETS_FILE}" >&2; exit 1; }

tmp="$(mktemp -d)"
chmod 700 "${tmp}"
cleanup() {
  rm -rf "${tmp}"
  ssh -o BatchMode=yes "root@${CT_HOST}" 'rm -f /tmp/cal-worker.env.staged' >/dev/null 2>&1 || true
}
trap cleanup EXIT

sops --decrypt --output-type json "${SECRETS_FILE}" >"${tmp}/daisy.json"
chmod 600 "${tmp}/daisy.json"
python3 - "${tmp}/daisy.json" "${tmp}/cal-worker.env" "${SCENARIO_ENABLED}" "${REMINDERS_MODE}" <<'PY'
import json, shlex, sys
source, destination, decompress_enabled, reminders_mode = sys.argv[1:]
app = json.load(open(source))['apps']['cal_worker']
calendar = app['google_calendar']
required = ['client_id', 'client_secret', 'refresh_token', 'token_url', 'scope']
for key in required:
    if not isinstance(calendar.get(key), str) or not calendar[key]:
        raise SystemExit(f'missing apps.cal_worker.google_calendar.{key}')
values = {
    'CAL_WORKER_MODE': 'live',
    'CAL_WORKER_SCENARIO_DECOMPRESS_ENABLED': decompress_enabled,
    'CAL_WORKER_JOB_DAILY_REMINDERS_ENABLED': 'true' if reminders_mode != 'disabled' else 'false',
    'CAL_WORKER_JOB_DAILY_REMINDERS_DRY_RUN': 'true' if reminders_mode != 'apply' else 'false',
    'CAL_WORKER_JOB_DAILY_REMINDERS_TIME': '08:00',
    'CAL_WORKER_JOB_DAILY_REMINDERS_TIMEZONE': 'Europe/Paris',
    'CAL_WORKER_JOB_DAILY_REMINDERS_OWNER_EMAIL': 'you@example.com',
    'CAL_WORKER_CALENDAR_ID': 'primary',
    'CAL_WORKER_STATE_DSN': '/var/lib/cal-worker/cal-worker.sqlite3',
    'CAL_WORKER_POLL_INTERVAL': '1m',
    'CAL_WORKER_RETRY_INITIAL': '5s',
    'CAL_WORKER_RETRY_MAX': '1m',
    'GOOGLE_CLIENT_ID': calendar['client_id'],
    'GOOGLE_CLIENT_SECRET': calendar['client_secret'],
    'GOOGLE_REFRESH_TOKEN': calendar['refresh_token'],
    'GOOGLE_CALENDAR_SCOPE': calendar['scope'],
}
if reminders_mode == 'apply':
    gmail = app.get('google_gmail', {})
    for key in ['refresh_token', 'scope']:
        if not isinstance(gmail.get(key), str) or not gmail[key] or gmail[key] == 'REPLACE_AFTER_CONSENT':
            raise SystemExit(f'missing apps.cal_worker.google_gmail.{key}')
    values.update({
        'GMAIL_CLIENT_ID': calendar['client_id'],
        'GMAIL_CLIENT_SECRET': calendar['client_secret'],
        'GMAIL_REFRESH_TOKEN': gmail['refresh_token'],
        'GMAIL_SCOPE': gmail['scope'],
    })
with open(destination, 'w') as output:
    for key, value in values.items():
        output.write(f'{key}={shlex.quote(value)}\n')
PY
chmod 600 "${tmp}/cal-worker.env"
scp -q -p "${tmp}/cal-worker.env" "root@${CT_HOST}:/tmp/cal-worker.env.staged"
ssh -o BatchMode=yes "root@${CT_HOST}" 'set -euo pipefail; install -d -m 0750 -o root -g cal-worker /etc/cal-worker; install -m 0600 -o root -g root /tmp/cal-worker.env.staged /etc/cal-worker/cal-worker.env; rm -f /tmp/cal-worker.env.staged; if systemctl cat cal-worker.service >/dev/null 2>&1; then systemctl restart cal-worker.service; fi'

echo "OK: encrypted cal-worker configuration rendered to ${CT_HOST}; no value was printed"
