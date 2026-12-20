#!/usr/bin/env bash
set -euo pipefail

export COPYFILE_DISABLE=1

CTID="${ASTER_CTID:-112}"
CROCUS_HOST="${ASTER_CROCUS_HOST:-crocus}"
TRANSPORT="${ASTER_TASK_TRANSPORT:-pct}"
RUNS_DIR="${ASTER_RUNS_DIR:-/srv/pi-worker/runs}"
LOCAL_COLLECT_ROOT="${ASTER_LOCAL_COLLECT_ROOT:-/tmp/aster-runs}"
PROJECT_EXCLUDE_FILE="${ASTER_PROJECT_EXCLUDE_FILE:-hosts/aster/services/ai-worker/pi-task-project.exclude}"
DEFAULT_PROJECT="~/tries/2026-03-10-fetch-github-gold-stars"
MODEL_HELPER="${ASTER_MODEL_HELPER:-/usr/local/libexec/aster-model-catalog}"
TMP_TO_CLEAN=""

cleanup() {
  if [[ -n "${TMP_TO_CLEAN}" ]]; then
    rm -rf "${TMP_TO_CLEAN}"
  fi
  return 0
}
trap cleanup EXIT

log() { printf '[aster-task] %s\n' "$*"; }
fail() { printf '[aster-task] ERROR: %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<'EOF'
Usage:
  hosts/aster/scripts/pi-task-run.sh start [options]
  hosts/aster/scripts/pi-task-run.sh list
  hosts/aster/scripts/pi-task-run.sh status <run-id>
  hosts/aster/scripts/pi-task-run.sh logs <run-id> [--lines N]
  hosts/aster/scripts/pi-task-run.sh refresh <run-id>
  hosts/aster/scripts/pi-task-run.sh resume <run-id>
  hosts/aster/scripts/pi-task-run.sh models <run-id>
  hosts/aster/scripts/pi-task-run.sh get-model <run-id>
  hosts/aster/scripts/pi-task-run.sh set-model <run-id> <provider/model-id>
  hosts/aster/scripts/pi-task-run.sh review <run-id>
  hosts/aster/scripts/pi-task-run.sh collect <run-id> [--dest DIR]
  hosts/aster/scripts/pi-task-run.sh clean <run-id> [--force]

Start options:
  --project DIR              Project to copy (default: GitHub Gold Stars project)
  --name NAME                Run name prefix (default: github-stars)
  --batch N                  Batch size for enrich worker (default: 10)
  --max-batches N            Stop after N batches; omit for long/H24 runs
  --mock                     Use project worker mock mode, useful for smoke tests
  --repo-delay-ms N          Override worker repo delay
  --batch-delay-ms N         Override worker batch delay
  --github-min-remaining N   Override GitHub API minimum remaining limit

Examples:
  hosts/aster/scripts/pi-task-run.sh start --max-batches 1 --batch 1 --mock --github-min-remaining 0
  hosts/aster/scripts/pi-task-run.sh list
  hosts/aster/scripts/pi-task-run.sh status github-stars-20260526-152000
  hosts/aster/scripts/pi-task-run.sh collect github-stars-20260526-152000
EOF
}

# Shared command and stdin/stdout path for both transports (including tar).
# The legacy function name refers to the default transport only.
pct_sh() {
  local script="$1"
  local quoted
  quoted="'${script//\'/\'\\\'\'}'"
  if [[ "${TRANSPORT}" == direct ]]; then
    tailscale ssh root@aster "sh -lc ${quoted}"
  else
    ssh_cmd "${CROCUS_HOST}" "pct exec ${CTID} -- sh -lc ${quoted}"
  fi
}

require_run_id() {
  local run_id="${1:-}"
  [[ -n "${run_id}" ]] || fail "missing run id"
  [[ "${run_id}" =~ ^[A-Za-z0-9._-]+$ ]] || fail "invalid run id: ${run_id}"
  printf '%s' "${run_id}"
}

shell_quote() { printf '%q' "$1"; }

ssh_cmd() {
  if [[ "${ASTER_USE_TAILSCALE_SSH:-0}" = "1" ]]; then
    tailscale ssh "$@"
  else
    ssh "$@"
  fi
}

command_start() {
  local project="${DEFAULT_PROJECT}"
  local name="github-stars"
  local batch="10"
  local max_batches=""
  local mock="0"
  local repo_delay_ms=""
  local batch_delay_ms=""
  local github_min_remaining=""

  while (($#)); do
    case "$1" in
      --project) project="${2:?missing --project value}"; shift 2 ;;
      --name) name="${2:?missing --name value}"; shift 2 ;;
      --batch) batch="${2:?missing --batch value}"; shift 2 ;;
      --max-batches) max_batches="${2:?missing --max-batches value}"; shift 2 ;;
      --mock) mock="1"; shift ;;
      --repo-delay-ms) repo_delay_ms="${2:?missing --repo-delay-ms value}"; shift 2 ;;
      --batch-delay-ms) batch_delay_ms="${2:?missing --batch-delay-ms value}"; shift 2 ;;
      --github-min-remaining) github_min_remaining="${2:?missing --github-min-remaining value}"; shift 2 ;;
      -h|--help) usage; exit 0 ;;
      *) fail "unknown start argument: $1" ;;
    esac
  done

  [[ -d "${project}" ]] || fail "project not found: ${project}"
  [[ -f "${project}/package.json" ]] || fail "project package.json not found: ${project}/package.json"
  [[ -d "${project}/.cache/star-enrichment" ]] || fail "missing required progress cache: ${project}/.cache/star-enrichment"
  [[ -f "${PROJECT_EXCLUDE_FILE}" ]] || fail "missing project exclude file: ${PROJECT_EXCLUDE_FILE}"
  command -v gh >/dev/null || fail "gh is required on marigold to read the GitHub token"
  command -v tar >/dev/null || fail "tar is required on marigold"

  local token
  token="$(gh auth token)"
  [[ -n "${token}" ]] || fail "gh auth token returned an empty token"

  local safe_name
  safe_name="$(printf '%s' "${name}" | tr -cs 'A-Za-z0-9._-' '-' | sed 's/^-//; s/-$//')"
  [[ -n "${safe_name}" ]] || safe_name="github-stars"
  local run_id
  run_id="${safe_name}-$(date -u +%Y%m%d-%H%M%S)"
  local run_dir="${RUNS_DIR}/${run_id}"
  local session="aster-${run_id}"
  local tmp_dir
  tmp_dir="$(mktemp -d)"
  TMP_TO_CLEAN="${tmp_dir}"

  log "creating remote workspace ${run_dir}"
  if [[ "${TRANSPORT}" == pct ]]; then
    ssh_cmd "${CROCUS_HOST}" "pct status ${CTID} | grep -q 'status: running'"
  fi
  pct_sh "set -e; mkdir -p $(shell_quote "${run_dir}/input") $(shell_quote "${run_dir}/work") $(shell_quote "${run_dir}/artifacts") $(shell_quote "${run_dir}/logs")"

  log "copying project ${project} with progress cache"
  tar -C "${project}" --exclude-from "${PROJECT_EXCLUDE_FILE}" -czf - . | pct_sh \
    "set -e; tar -xzf - -C $(shell_quote "${run_dir}/work") 2>/dev/null; chown -R root:root $(shell_quote "${run_dir}/work")"

  cat >"${tmp_dir}/metadata.env" <<EOF_META
RUN_ID=${run_id}
RUN_NAME=${safe_name}
PROJECT_SOURCE=${project}
STARTED_AT=$(date -u +%Y-%m-%dT%H:%M:%SZ)
BATCH_SIZE=${batch}
MAX_BATCHES=${max_batches}
MOCK=${mock}
EOF_META

  cat >"${tmp_dir}/.env" <<EOF_ENV
GITHUB_CLASSIC_TOKEN=$(printf '%q' "${token}")
EOF_ENV

  cat >"${tmp_dir}/run-worker.sh" <<'EOF_WORKER'
#!/usr/bin/env bash
set -euo pipefail

RUN_DIR="__RUN_DIR__"
WORK_DIR="${RUN_DIR}/work"
LOG_FILE="${RUN_DIR}/logs/worker.log"
STATUS_LOG="${RUN_DIR}/logs/status.log"
BATCH_SIZE="__BATCH_SIZE__"
MAX_BATCHES="__MAX_BATCHES__"
MOCK="__MOCK__"
REPO_DELAY_MS="__REPO_DELAY_MS__"
BATCH_DELAY_MS="__BATCH_DELAY_MS__"
GITHUB_MIN_REMAINING="__GITHUB_MIN_REMAINING__"

mkdir -p "${RUN_DIR}/logs" "${RUN_DIR}/artifacts"
touch "${LOG_FILE}"
exec > >(tee -a "${LOG_FILE}") 2>&1

printf '[worker] started at %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf '[worker] run dir: %s\n' "${RUN_DIR}"
printf '[worker] work dir: %s\n' "${WORK_DIR}"

set -a
if [[ -f /etc/pi-worker/worker.env ]]; then
  # shellcheck disable=SC1091
  source /etc/pi-worker/worker.env
fi
if [[ -f /etc/pi-worker/mimiremind.env ]]; then
  # shellcheck disable=SC1091
  source /etc/pi-worker/mimiremind.env
fi
# shellcheck disable=SC1091
source "${RUN_DIR}/.env"
set +a

# Consumer identity is stable even if the workload moves to another host.
export MIMIREMIND_URL="https://host.tailnet.example"
export MIMIREMIND_SOURCE="pi-worker"
export PROXMOX_CONFIG_PATH="${PROXMOX_CONFIG_PATH:-/etc/pi-worker/proxmox.env}"
export PATH="/usr/local/bin:/opt/node-v22.19.0-linux-x64/bin:${PATH}"
RUNTIME_NODE_PATH="$(find /srv/pi-worker/runtime/agents/packages /srv/pi-worker/runtime/agents/harness/pi/packages /srv/pi-worker/runtime/agents/harness/pi/extensions -mindepth 2 -maxdepth 2 -type d -name node_modules 2>/dev/null | paste -sd: -)"
if [[ -n "${RUNTIME_NODE_PATH}" ]]; then
  export NODE_PATH="${RUNTIME_NODE_PATH}${NODE_PATH:+:${NODE_PATH}}"
fi
export PI_CODING_AGENT_DIR="/srv/pi-worker/runtime/agents/harness/pi"
export PI_CODING_AGENT_SESSION_DIR="${WORK_DIR}/.cache/star-enrichment/pi-sessions"

cd "${WORK_DIR}"

printf '[worker] installing dependencies with npm ci\n'
npm ci

printf '[worker] initial status\n'
npm run enrich:status | tee "${STATUS_LOG}"

args=(-- --batch-size "${BATCH_SIZE}" --resume)
if [[ -n "${MAX_BATCHES}" ]]; then args+=(--max-batches "${MAX_BATCHES}"); fi
if [[ "${MOCK}" = "1" ]]; then args+=(--mock); fi
if [[ -n "${REPO_DELAY_MS}" ]]; then args+=(--repo-delay-ms "${REPO_DELAY_MS}"); fi
if [[ -n "${BATCH_DELAY_MS}" ]]; then args+=(--batch-delay-ms "${BATCH_DELAY_MS}"); fi
if [[ -n "${GITHUB_MIN_REMAINING}" ]]; then args+=(--github-min-remaining "${GITHUB_MIN_REMAINING}"); fi

printf '[worker] running npm run enrich:run %s\n' "${args[*]}"
npm run enrich:run "${args[@]}"

printf '[worker] final status\n'
npm run enrich:status | tee "${STATUS_LOG}"

printf '[worker] exporting outputs\n'
npm run enrich:export || true

printf '[worker] finished at %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
EOF_WORKER

  python3 - "${tmp_dir}/run-worker.sh" "${run_dir}" "${batch}" "${max_batches}" "${mock}" "${repo_delay_ms}" "${batch_delay_ms}" "${github_min_remaining}" <<'PY'
import sys
from pathlib import Path
path = Path(sys.argv[1])
replacements = {
    "__RUN_DIR__": sys.argv[2],
    "__BATCH_SIZE__": sys.argv[3],
    "__MAX_BATCHES__": sys.argv[4],
    "__MOCK__": sys.argv[5],
    "__REPO_DELAY_MS__": sys.argv[6],
    "__BATCH_DELAY_MS__": sys.argv[7],
    "__GITHUB_MIN_REMAINING__": sys.argv[8],
}
text = path.read_text()
for old, new in replacements.items():
    text = text.replace(old, new)
path.write_text(text)
PY
  chmod +x "${tmp_dir}/run-worker.sh"

  log "installing run metadata and temporary secret env"
  tar -C "${tmp_dir}" -czf - metadata.env .env run-worker.sh | pct_sh \
    "set -e; tar -xzf - -C $(shell_quote "${run_dir}") 2>/dev/null; chown root:root $(shell_quote "${run_dir}/.env") $(shell_quote "${run_dir}/metadata.env") $(shell_quote "${run_dir}/run-worker.sh"); chmod 600 $(shell_quote "${run_dir}/.env"); chmod 755 $(shell_quote "${run_dir}/run-worker.sh")"

  log "starting tmux session ${session}"
  pct_sh "set -e; tmux new-session -d -s $(shell_quote "${session}") $(shell_quote "bash ${run_dir}/run-worker.sh")"

  log "started ${run_id}"
  printf '%s\n' "${run_id}"
}

command_list() {
  pct_sh "set -e
    printf '%-40s %-8s %s\\n' RUN_ID TMUX STARTED_AT
    for dir in ${RUNS_DIR}/*; do
      test -d \"\$dir\" || continue
      run_id=\"\${dir##*/}\"
      session=\"aster-\${run_id}\"
      if tmux has-session -t \"\$session\" 2>/dev/null; then state=running; else state=stopped; fi
      started_at='n/a'
      test -f \"\$dir/metadata.env\" && started_at=\"\$(grep '^STARTED_AT=' \"\$dir/metadata.env\" | cut -d= -f2- || true)\"
      printf '%-40s %-8s %s\\n' \"\$run_id\" \"\$state\" \"\${started_at:-n/a}\"
    done"
}

command_status() {
  local run_id; run_id="$(require_run_id "${1:-}")"
  local run_dir="${RUNS_DIR}/${run_id}"
  local session="aster-${run_id}"
  pct_sh "set -e
    test -d $(shell_quote "${run_dir}") || { echo 'run not found: ${run_id}'; exit 2; }
    if tmux has-session -t $(shell_quote "${session}") 2>/dev/null; then echo 'tmux: running'; else echo 'tmux: stopped'; fi
    echo 'run_dir: ${run_dir}'
    test -f $(shell_quote "${run_dir}/metadata.env") && { echo '--- metadata ---'; cat $(shell_quote "${run_dir}/metadata.env"); }
    model=\"\$(grep '^PI_ENRICH_MODEL=' $(shell_quote "${run_dir}/.env") 2>/dev/null | tail -n 1 | cut -d= -f2- || true)\"
    echo \"Model: \${model:-not configured}\"
    if test -d $(shell_quote "${run_dir}/work/.cache/star-enrichment"); then
      echo '--- app status ---'
      cd $(shell_quote "${run_dir}/work") && PATH='/usr/local/bin:/opt/node-v22.19.0-linux-x64/bin':\$PATH PI_CODING_AGENT_DIR=/srv/pi-worker/runtime/agents/harness/pi PI_CODING_AGENT_SESSION_DIR=$(shell_quote "${run_dir}/work/.cache/star-enrichment/pi-sessions") npm run enrich:status
    fi"
}

command_logs() {
  local run_id; run_id="$(require_run_id "${1:-}")"; shift || true
  local lines="120"
  while (($#)); do
    case "$1" in
      --lines) lines="${2:?missing --lines value}"; shift 2 ;;
      *) fail "unknown logs argument: $1" ;;
    esac
  done
  local run_dir="${RUNS_DIR}/${run_id}"
  pct_sh "set -e; test -f $(shell_quote "${run_dir}/logs/worker.log") && tail -n $(shell_quote "${lines}") $(shell_quote "${run_dir}/logs/worker.log") || echo 'no worker log yet'"
}

command_refresh() {
  local run_id; run_id="$(require_run_id "${1:-}")"
  local run_dir="${RUNS_DIR}/${run_id}"
  local session="aster-${run_id}"
  pct_sh "set -e
    test -d $(shell_quote "${run_dir}") || { echo 'run not found: ${run_id}' >&2; exit 2; }
    test -d $(shell_quote "${run_dir}/work") || { echo 'missing work directory for ${run_id}' >&2; exit 2; }
    test -f $(shell_quote "${run_dir}/.env") || { echo 'missing .env for ${run_id}' >&2; exit 2; }
    if tmux has-session -t $(shell_quote "${session}") 2>/dev/null; then echo 'run is still running: ${run_id}' >&2; exit 3; fi
    cd $(shell_quote "${run_dir}/work")
    set -a
    . $(shell_quote "${run_dir}/.env")
    set +a
    export PATH='/usr/local/bin:/opt/node-v22.19.0-linux-x64/bin':\$PATH
    export PI_CODING_AGENT_DIR=/srv/pi-worker/runtime/agents/harness/pi
    export PI_CODING_AGENT_SESSION_DIR=$(shell_quote "${run_dir}/work/.cache/star-enrichment/pi-sessions")
    npm run enrich:init -- --incremental
    npm run enrich:status"
}

command_resume() {
  local run_id; run_id="$(require_run_id "${1:-}")"
  local run_dir="${RUNS_DIR}/${run_id}"
  local session="aster-${run_id}"
  pct_sh "set -e
    test -d $(shell_quote "${run_dir}") || { echo 'run not found: ${run_id}' >&2; exit 2; }
    test -x $(shell_quote "${run_dir}/run-worker.sh") || { echo 'missing run-worker.sh for ${run_id}' >&2; exit 2; }
    if tmux has-session -t $(shell_quote "${session}") 2>/dev/null; then echo 'already running: ${run_id}'; exit 0; fi
    tmux new-session -d -s $(shell_quote "${session}") $(shell_quote "bash ${run_dir}/run-worker.sh")
    echo 'resumed: ${run_id}'"
}

command_models() {
  local run_id; run_id="$(require_run_id "${1:-}")"
  local run_dir="${RUNS_DIR}/${run_id}"
  pct_sh "set -e
    test -d $(shell_quote "${run_dir}") || { echo 'run not found: ${run_id}' >&2; exit 2; }
    test -x $(shell_quote "${MODEL_HELPER}") || { echo 'model helper missing' >&2; exit 2; }
    $(shell_quote "${MODEL_HELPER}") catalog --run-dir $(shell_quote "${run_dir}")"
}

command_get_model() {
  local run_id; run_id="$(require_run_id "${1:-}")"
  local run_dir="${RUNS_DIR}/${run_id}"
  pct_sh "set -e
    test -d $(shell_quote "${run_dir}") || { echo 'run not found: ${run_id}' >&2; exit 2; }
    $(shell_quote "${MODEL_HELPER}") get --run-dir $(shell_quote "${run_dir}")"
}

command_set_model() {
  local run_id; run_id="$(require_run_id "${1:-}")"; shift || true
  local selected="${1:-}"
  [[ -n "${selected}" ]] || fail "missing provider/model-id"
  [[ "${selected}" =~ ^clover/[A-Za-z0-9][A-Za-z0-9._:/-]{0,199}$ ]] || fail "invalid Clover model reference"
  local run_dir="${RUNS_DIR}/${run_id}"
  local session="aster-${run_id}"
  pct_sh "set -e
    test -d $(shell_quote "${run_dir}") || { echo 'run not found: ${run_id}' >&2; exit 2; }
    if tmux has-session -t $(shell_quote "${session}") 2>/dev/null; then echo 'worker is running; model applies only after it stops' >&2; exit 3; fi
    $(shell_quote "${MODEL_HELPER}") set --run-dir $(shell_quote "${run_dir}") --model $(shell_quote "${selected}")"
}

command_review() {
  local run_id; run_id="$(require_run_id "${1:-}")"
  local dest="${LOCAL_COLLECT_ROOT}/${run_id}"
  printf 'Run id: %s\n' "${run_id}"
  printf 'Expected local artifact path: %s\n' "${dest}"
  if [[ -d "${dest}" ]]; then
    printf 'Local artifact size: '
    du -sh "${dest}" | awk '{print $1}'
    printf 'Local artifact files: '
    find "${dest}" -type f | wc -l | tr -d ' '
    printf '\n'
  else
    printf 'Local artifact size: not collected yet\n'
  fi
  printf '\n== Remote status ==\n'
  command_status "${run_id}" || true
  printf '\n== Recent logs ==\n'
  command_logs "${run_id}" --lines 60 || true
  printf '\n== Review reminder ==\n'
  printf '1. Run: just aster-task-collect %s\n' "${run_id}"
  printf '2. Review: %s\n' "${dest}"
  printf '3. Only after review, run: just aster-task-clean %s\n' "${run_id}"
}

command_collect() {
  local run_id; run_id="$(require_run_id "${1:-}")"; shift || true
  local dest="${LOCAL_COLLECT_ROOT}/${run_id}"
  while (($#)); do
    case "$1" in
      --dest) dest="${2:?missing --dest value}"; shift 2 ;;
      *) fail "unknown collect argument: $1" ;;
    esac
  done
  local run_dir="${RUNS_DIR}/${run_id}"
  mkdir -p "${dest}"

  log "checking collect set for symlinks and obvious secrets"
  pct_sh "set -e
    cd $(shell_quote "${run_dir}")
    for path in logs artifacts work/.cache/star-enrichment/state.json work/.cache/star-enrichment/results.jsonl work/.cache/star-enrichment/errors.jsonl work/output; do
      test -e \"\$path\" || continue
      if find \"\$path\" -type l | grep -q .; then echo 'refusing to collect symlink under' \"\$path\" >&2; exit 3; fi
    done
    if command -v rg >/dev/null 2>&1; then
      rg -n --hidden --no-ignore '([A-Z0-9_]*(TOKEN|SECRET|PASSWORD|API_KEY)[A-Z0-9_]*=|sk-[A-Za-z0-9_-]{20,}|ghp_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{20,})' logs artifacts work/.cache/star-enrichment work/output >/tmp/aster-task-secret-scan 2>/dev/null && { cat /tmp/aster-task-secret-scan >&2; exit 4; } || true
    fi"

  log "collecting ${run_id} to ${dest}"
  local collect_script
  collect_script="set -e; cd $(shell_quote "${run_dir}"); paths=''; for path in logs artifacts work/.cache/star-enrichment/state.json work/.cache/star-enrichment/results.jsonl work/.cache/star-enrichment/errors.jsonl work/output; do test -e \"\$path\" && paths=\"\$paths \$path\"; done; test -n \"\$paths\"; tar -czf - \$paths 2>/dev/null"
  pct_sh "${collect_script}" | tar -xzf - -C "${dest}"
  log "collected to ${dest}"
}

command_clean() {
  local run_id; run_id="$(require_run_id "${1:-}")"; shift || true
  local force="0"
  while (($#)); do
    case "$1" in
      --force) force="1"; shift ;;
      *) fail "unknown clean argument: $1" ;;
    esac
  done
  local run_dir="${RUNS_DIR}/${run_id}"
  local session="aster-${run_id}"
  if [[ "${force}" != "1" ]]; then
    pct_sh "! tmux has-session -t $(shell_quote "${session}") 2>/dev/null" || fail "tmux session is still running; use --force to stop and clean"
  fi
  log "cleaning ${run_id}"
  pct_sh "tmux kill-session -t $(shell_quote "${session}") 2>/dev/null || true; rm -rf $(shell_quote "${run_dir}")"
  log "cleaned ${run_id}"
}

main() {
  case "${TRANSPORT}" in
    pct|direct) ;;
    *) fail 'ASTER_TASK_TRANSPORT must be pct or direct' ;;
  esac
  local command="${1:-}"
  case "${command}" in
    start) shift; command_start "$@" ;;
    list) shift; command_list "$@" ;;
    status) shift; command_status "$@" ;;
    logs) shift; command_logs "$@" ;;
    refresh) shift; command_refresh "$@" ;;
    resume) shift; command_resume "$@" ;;
    models) shift; command_models "$@" ;;
    get-model) shift; command_get_model "$@" ;;
    set-model) shift; command_set_model "$@" ;;
    review) shift; command_review "$@" ;;
    collect) shift; command_collect "$@" ;;
    clean) shift; command_clean "$@" ;;
    -h|--help|help) usage ;;
    *) usage; fail "missing or unknown command: ${command}" ;;
  esac
}

main "$@"
