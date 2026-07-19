#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: cal-worker-render-secrets.sh <ct-host> <true|false> [dry-run|apply]

Render the Calendar OAuth environment from Daisy's SOPS file. The scenario flag
is explicit so baseline synchronization can run with writes disabled first.
EOF
}

CT_HOST="${1:-}"
SCENARIO_ENABLED="${2:-}"
MODE="${3:-dry-run}"
[[ -n "${CT_HOST}" ]] || { usage >&2; exit 2; }
[[ "${SCENARIO_ENABLED}" == "true" || "${SCENARIO_ENABLED}" == "false" ]] || { usage >&2; exit 2; }
[[ "${MODE}" == "dry-run" || "${MODE}" == "apply" ]] || { usage >&2; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SECRETS_FILE="${DAISY_SECRETS_FILE:-${ROOT}/secrets/daisy/daisy.yaml}"

cat <<EOF
cal-worker secret deployment
  target:            root@${CT_HOST}
  source:            ${SECRETS_FILE} (SOPS encrypted)
  scenario enabled:  ${SCENARIO_ENABLED}
  destination:       /etc/cal-worker/cal-worker.env (0600)
  mode:              ${MODE}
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
python3 - "${tmp}/daisy.json" "${tmp}/cal-worker.env" "${SCENARIO_ENABLED}" <<'PY'
import json, shlex, sys
source, destination, enabled = sys.argv[1:]
data = json.load(open(source))['apps']['cal_worker']['google_calendar']
required = ['client_id', 'client_secret', 'refresh_token', 'token_url', 'scope']
for key in required:
    if not isinstance(data.get(key), str) or not data[key]:
        raise SystemExit(f'missing apps.cal_worker.google_calendar.{key}')
values = {
    'CAL_WORKER_MODE': 'live',
    'CAL_WORKER_SCENARIO_DECOMPRESS_ENABLED': enabled,
    'CAL_WORKER_CALENDAR_ID': 'primary',
    'CAL_WORKER_STATE_DSN': '/var/lib/cal-worker/cal-worker.sqlite3',
    'CAL_WORKER_POLL_INTERVAL': '1m',
    'CAL_WORKER_RETRY_INITIAL': '5s',
    'CAL_WORKER_RETRY_MAX': '1m',
    'GOOGLE_CLIENT_ID': data['client_id'],
    'GOOGLE_CLIENT_SECRET': data['client_secret'],
    'GOOGLE_REFRESH_TOKEN': data['refresh_token'],
    'GOOGLE_CALENDAR_SCOPE': data['scope'],
}
with open(destination, 'w') as output:
    for key, value in values.items():
        output.write(f'{key}={shlex.quote(value)}\n')
PY
chmod 600 "${tmp}/cal-worker.env"
scp -q -p "${tmp}/cal-worker.env" "root@${CT_HOST}:/tmp/cal-worker.env.staged"
ssh -o BatchMode=yes "root@${CT_HOST}" 'set -euo pipefail; install -d -m 0750 -o root -g cal-worker /etc/cal-worker; install -m 0600 -o root -g root /tmp/cal-worker.env.staged /etc/cal-worker/cal-worker.env; rm -f /tmp/cal-worker.env.staged; if systemctl cat cal-worker.service >/dev/null 2>&1; then systemctl restart cal-worker.service; fi'

echo "OK: encrypted Calendar configuration rendered to ${CT_HOST}; no value was printed"
