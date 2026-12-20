#!/usr/bin/env bash
set -euo pipefail

RUN_ID="${OSS_OBSERVATORY_GITHUB_STARS_RUN_ID:-github-stars-20260526-160627}"
RUNS_DIR="${ASTER_RUNS_DIR:-/srv/pi-worker/runs}"
RUN_DIR="${RUNS_DIR}/${RUN_ID}"
SESSION="aster-${RUN_ID}"
LOG_DIR="${OSS_OBSERVATORY_LOG_DIR:-/var/log/oss-observatory}"
LOG_FILE="${LOG_DIR}/github-stars-weekly.log"
LOCK_FILE="${OSS_OBSERVATORY_LOCK_FILE:-/run/oss-observatory-github-stars.lock}"

mkdir -p "${LOG_DIR}"
touch "${LOG_FILE}"
exec >>"${LOG_FILE}" 2>&1

log() { printf '[oss-observatory-weekly] %s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
fail() { log "ERROR: $*"; exit 1; }

exec 9>"${LOCK_FILE}"
if ! flock -n 9; then
  log "another weekly runner is already active; exiting"
  exit 0
fi

log "starting weekly GitHub stars refresh for ${RUN_ID}"

test -d "${RUN_DIR}" || fail "run directory not found: ${RUN_DIR}"
test -d "${RUN_DIR}/work" || fail "work directory missing: ${RUN_DIR}/work"
test -f "${RUN_DIR}/.env" || fail "secret env missing: ${RUN_DIR}/.env"
test -x "${RUN_DIR}/run-worker.sh" || fail "worker script missing or not executable: ${RUN_DIR}/run-worker.sh"

if tmux has-session -t "${SESSION}" 2>/dev/null; then
  log "tmux session ${SESSION} is already running; skipping refresh/resume"
  exit 0
fi

cd "${RUN_DIR}/work"
set -a
# shellcheck disable=SC1091
. "${RUN_DIR}/.env"
set +a

export PATH="/usr/local/bin:/opt/node-v22.19.0-linux-x64/bin:${PATH}"
export PI_CODING_AGENT_DIR="/srv/pi-worker/runtime/agents/harness/pi"
export PI_CODING_AGENT_SESSION_DIR="${RUN_DIR}/work/.cache/star-enrichment/pi-sessions"

log "refreshing queue incrementally"
npm run enrich:init -- --incremental

log "status after refresh"
npm run enrich:status || true

log "resuming worker in tmux session ${SESSION}"
# On a cold tmux start, its server would otherwise stay inside the weekly
# oneshot unit's cgroup and be killed as soon as the refresh unit exits.
systemd-run --scope --collect --quiet --unit="oss-observatory-${SESSION}" \
  /usr/bin/tmux new-session -d -s "${SESSION}" "bash ${RUN_DIR}/run-worker.sh" 9>&-

log "weekly refresh/resume dispatched"
