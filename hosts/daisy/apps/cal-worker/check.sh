#!/usr/bin/env bash
set -euo pipefail

SERVICE=cal-worker.service
BINARY=/usr/local/bin/cal-worker
RELEASE=/opt/daisy-apps/cal-worker/release.conf
STATE=/var/lib/cal-worker/cal-worker.sqlite3

systemctl is-active --quiet "${SERVICE}" || {
  echo "${SERVICE} is not active" >&2
  systemctl status "${SERVICE}" --no-pager -l >&2 || true
  exit 1
}

[[ -x "${BINARY}" ]] || { echo "missing executable ${BINARY}" >&2; exit 1; }
[[ -r "${RELEASE}" ]] || { echo "missing release contract ${RELEASE}" >&2; exit 1; }
# shellcheck disable=SC1090
source "${RELEASE}"
printf '%s  %s\n' "${CAL_WORKER_BINARY_SHA256}" "${BINARY}" | sha256sum --check --status || {
  echo "cal-worker binary checksum does not match release.conf" >&2
  exit 1
}

pid="$(systemctl show --property MainPID --value "${SERVICE}")"
[[ "${pid}" =~ ^[1-9][0-9]*$ ]] || { echo "invalid MainPID: ${pid}" >&2; exit 1; }
expected_uid="$(id -u cal-worker)"
actual_uid="$(awk '/^Uid:/ {print $2}' "/proc/${pid}/status")"
[[ "${actual_uid}" == "${expected_uid}" ]] || {
  echo "cal-worker runs as uid ${actual_uid}, expected ${expected_uid}" >&2
  exit 1
}

for runtime in docker podman nerdctl; do
  if command -v "${runtime}" >/dev/null 2>&1; then
    echo "unexpected container runtime installed: ${runtime}" >&2
    exit 1
  fi
done

[[ -f "${STATE}" ]] || { echo "missing SQLite state ${STATE}" >&2; exit 1; }
updated="$(sqlite3 "${STATE}" "SELECT updated_at FROM calendar_sync_state WHERE calendar_id='primary';")"
[[ -n "${updated}" ]] || { echo "missing primary calendar sync state" >&2; exit 1; }
updated_epoch="$(date -u -d "${updated}" +%s)"
now_epoch="$(date -u +%s)"
age=$((now_epoch - updated_epoch))
if (( age < 0 || age > 600 )); then
  echo "calendar sync state is stale: ${age}s" >&2
  exit 1
fi

for table in scheduled_deliveries scheduled_job_runs; do
  sqlite3 "${STATE}" "SELECT 1 FROM ${table} LIMIT 1;" >/dev/null || {
    echo "missing or unreadable SQLite table: ${table}" >&2
    exit 1
  }
done

recent_logs="$(journalctl -u "${SERVICE}" --since '-10 minutes' --no-pager)"
if grep -q 'cal-worker poll failed' <<<"${recent_logs}"; then
  echo "recent Calendar poll failure found in journal" >&2
  exit 1
fi
if grep -q 'daily reminder job failed' <<<"${recent_logs}"; then
  echo "recent daily reminder failure found in journal" >&2
  exit 1
fi

echo "OK: native cal-worker active, checksum valid, state fresh (${age}s), scheduled-job schema ready, no OCI runtime"
