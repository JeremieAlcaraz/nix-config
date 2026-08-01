#!/usr/bin/env bash
# Four-worker orchestration for independent offline guardrail owner jobs.
# Live fleet certification never sources this library.

_guardrail_parallel_manifest_job() {
  local owner="$1" manifest="$2" job_dir="$3"
  (
    set -uo pipefail
    mkdir -p "$job_dir/tmp" "$job_dir/state"
    export TMPDIR="$job_dir/tmp"
    export XDG_STATE_HOME="$job_dir/state"
    # Globals consumed by guardrail_init_run/guardrail_run from the sourced
    # instrumentation library.
    # shellcheck disable=SC2034
    GUARDRAIL_RUN_DIR=""
    # shellcheck disable=SC2034
    GUARDRAIL_RESULTS_FILE=""
    guardrail_init_run "$job_dir/run"

    local line status=0
    local -a argv=()
    while IFS= read -r line || [[ -n "$line" ]]; do
      [[ -n "$line" ]] || continue
      # Manifests are generated internally with printf %q from static runner
      # arguments; no user-provided text is evaluated.
      eval "argv=($line)"
      guardrail_run "${argv[*]}" "${argv[@]}"
      status=$?
      [[ "$status" -eq 0 ]] || break
    done <"$manifest"
    printf 'owner=%s status=%s tmpdir=%s state=%s\n' "$owner" "$status" "$TMPDIR" "$XDG_STATE_HOME"
    exit "$status"
  ) >"$job_dir/console.log" 2>&1
}

# guardrail_run_parallel_manifests <manifest-dir> <jobs-dir> <parent-results> <workers>
# Each <manifest-dir>/<owner>.commands file contains one shell-quoted argv line
# per step. Owners run independently; steps remain sequential within one owner.
guardrail_run_parallel_manifests() {
  local manifest_dir="$1" jobs_dir="$2" parent_results="$3" workers="$4"
  [[ "$workers" =~ ^[1-9][0-9]*$ ]] || { echo "guardrail parallel: invalid worker count: $workers" >&2; return 2; }
  (( workers <= 4 )) || { echo "guardrail parallel: worker count exceeds safety cap 4" >&2; return 2; }
  mkdir -p "$jobs_dir"

  local overall=0 manifest owner job_dir pid next_index=0
  local -a job_pids=() job_owners=() job_dirs=()

  _collect_guardrail_job() {
    local i="$1" status
    if wait "${job_pids[$i]}"; then
      status=0
    else
      status=$?
    fi
    cat "${job_dirs[$i]}/console.log"
    if [[ -s "${job_dirs[$i]}/run/results.jsonl" ]]; then
      cat "${job_dirs[$i]}/run/results.jsonl" >>"$parent_results"
    fi
    if [[ "$status" -ne 0 ]]; then
      overall=1
      printf 'guardrail parallel: owner %s failed with status %s\n' "${job_owners[$i]}" "$status" >&2
    fi
    unset 'job_pids[i]' 'job_owners[i]' 'job_dirs[i]'
  }

  _wait_for_guardrail_slot() {
    local i
    while :; do
      for i in "${!job_pids[@]}"; do
        if ! kill -0 "${job_pids[$i]}" 2>/dev/null; then
          _collect_guardrail_job "$i"
          return 0
        fi
      done
      /bin/sleep 0.05
    done
  }

  shopt -s nullglob
  local -a manifests=("$manifest_dir"/*.commands)
  shopt -u nullglob
  for manifest in "${manifests[@]}"; do
    while (( ${#job_pids[@]} >= workers )); do
      _wait_for_guardrail_slot
    done
    owner="$(basename "$manifest" .commands)"
    job_dir="$jobs_dir/$owner"
    mkdir -p "$job_dir"
    _guardrail_parallel_manifest_job "$owner" "$manifest" "$job_dir" &
    pid=$!
    job_pids[next_index]="$pid"
    job_owners[next_index]="$owner"
    job_dirs[next_index]="$job_dir"
    next_index=$((next_index + 1))
  done
  for next_index in "${!job_pids[@]}"; do
    _collect_guardrail_job "$next_index"
  done
  return "$overall"
}
