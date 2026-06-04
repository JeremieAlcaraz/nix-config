#!/usr/bin/env bash
set -euo pipefail

CTID="${ASTER_CTID:-112}"
CROCUS_HOST="${ASTER_CROCUS_HOST:-crocus}"
SERVICE_NAME="oss-observatory-github-stars.service"
TIMER_NAME="oss-observatory-github-stars.timer"
REMOTE_RUNNER="/usr/local/bin/oss-observatory-github-stars-weekly.sh"
RUNNER_SRC="hosts/aster/scripts/github-stars-weekly-runner.sh"
RUN_ID="${OSS_OBSERVATORY_GITHUB_STARS_RUN_ID:-github-stars-20260526-160627}"
ON_CALENDAR="${OSS_OBSERVATORY_ASTER_ON_CALENDAR:-Sun *-*-* 02:00:00 UTC}"
DRY_RUN=0
UNINSTALL=0
STATUS=0

log() { printf '[aster-github-stars-weekly] %s\n' "$*"; }
fail() { printf '[aster-github-stars-weekly] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<USAGE
Usage:
  hosts/aster/scripts/install-github-stars-weekly.sh [--dry-run]
  hosts/aster/scripts/install-github-stars-weekly.sh --status
  hosts/aster/scripts/install-github-stars-weekly.sh --uninstall [--dry-run]

Environment:
  ASTER_CTID=${CTID}
  ASTER_CROCUS_HOST=${CROCUS_HOST}
  OSS_OBSERVATORY_GITHUB_STARS_RUN_ID=${RUN_ID}
  OSS_OBSERVATORY_ASTER_ON_CALENDAR='${ON_CALENDAR}'
USAGE
}

while (($#)); do
  case "$1" in
    --dry-run) DRY_RUN=1; shift ;;
    --uninstall) UNINSTALL=1; shift ;;
    --status) STATUS=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) fail "unknown argument: $1" ;;
  esac
done

pct_sh() {
  local script="$1"
  ssh "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc $(printf '%q' "${script}")"
}

require_files() {
  [[ -f "${RUNNER_SRC}" ]] || fail "missing runner source: ${RUNNER_SRC}"
}

service_unit() {
  cat <<UNIT
[Unit]
Description=OSS Observatory GitHub stars weekly refresh
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
Environment=OSS_OBSERVATORY_GITHUB_STARS_RUN_ID=${RUN_ID}
ExecStart=${REMOTE_RUNNER}
UNIT
}

timer_unit() {
  cat <<UNIT
[Unit]
Description=Weekly OSS Observatory GitHub stars refresh timer

[Timer]
OnCalendar=${ON_CALENDAR}
Persistent=true
Unit=${SERVICE_NAME}

[Install]
WantedBy=timers.target
UNIT
}

if [[ "${STATUS}" = 1 ]]; then
  pct_sh "systemctl status ${TIMER_NAME} --no-pager || true; echo '---'; systemctl list-timers --all --no-pager | grep oss-observatory || true; echo '--- recent logs ---'; tail -n 80 /var/log/oss-observatory/github-stars-weekly.log 2>/dev/null || true"
  exit 0
fi

if [[ "${UNINSTALL}" = 1 ]]; then
  if [[ "${DRY_RUN}" = 1 ]]; then
    log "dry-run uninstall would disable ${TIMER_NAME}, remove units and ${REMOTE_RUNNER}"
    exit 0
  fi
  pct_sh "set -e; systemctl disable --now ${TIMER_NAME} 2>/dev/null || true; rm -f /etc/systemd/system/${SERVICE_NAME} /etc/systemd/system/${TIMER_NAME} ${REMOTE_RUNNER}; systemctl daemon-reload"
  log "uninstalled ${TIMER_NAME}"
  exit 0
fi

require_files

if [[ "${DRY_RUN}" = 1 ]]; then
  log "dry-run install for CT ${CTID} via ${CROCUS_HOST}"
  log "would install runner to ${REMOTE_RUNNER}"
  printf '\n--- %s ---\n' "${SERVICE_NAME}"
  service_unit
  printf '\n--- %s ---\n' "${TIMER_NAME}"
  timer_unit
  exit 0
fi

log "checking CT ${CTID} is running"
ssh "${CROCUS_HOST}" "pct status ${CTID} | grep -q 'status: running'"

log "installing runner"
tar -C "$(dirname "${RUNNER_SRC}")" -czf - "$(basename "${RUNNER_SRC}")" | ssh "${CROCUS_HOST}" \
  "pct exec ${CTID} -- sh -lc 'set -e; tmp=\$(mktemp -d); tar -xzf - -C \"\$tmp\" 2>/dev/null; install -m 0755 \"\$tmp/$(basename "${RUNNER_SRC}")\" \"${REMOTE_RUNNER}\"; rm -rf \"\$tmp\"'"

log "installing systemd units"
service_unit | ssh "${CROCUS_HOST}" "pct exec ${CTID} -- tee /etc/systemd/system/${SERVICE_NAME} >/dev/null"
timer_unit | ssh "${CROCUS_HOST}" "pct exec ${CTID} -- tee /etc/systemd/system/${TIMER_NAME} >/dev/null"
pct_sh "set -e; systemctl daemon-reload; systemctl enable --now ${TIMER_NAME}; systemctl status ${TIMER_NAME} --no-pager"

log "installed ${TIMER_NAME}"
