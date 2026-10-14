#!/usr/bin/env bash
set -uo pipefail

usage() {
  echo 'Usage: run-guardrail-budget.sh quick|full|host <budget-seconds> <artifact-dir> [host]' >&2
}

PROFILE="${1:-}"
BUDGET="${2:-}"
ARTIFACT_DIR="${3:-}"
HOST="${4:-}"
case "$PROFILE" in quick|full) [[ -z "$HOST" ]] || { usage; exit 2; } ;; host) [[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { usage; exit 2; } ;; *) usage; exit 2 ;; esac
[[ "$BUDGET" =~ ^[0-9]+([.][0-9]+)?$ ]] || { usage; exit 2; }
[[ -n "$ARTIFACT_DIR" ]] || { usage; exit 2; }

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RUNNER="${GUARDRAIL_RUNNER:-$ROOT/scripts/inventory/run-guardrails.sh}"
mkdir -p "$ARTIFACT_DIR"
ARTIFACT_DIR="$(cd "$ARTIFACT_DIR" && pwd)"
export GUARDRAIL_RUN_DIR="$ARTIFACT_DIR/run"

command=("$RUNNER" --profile "$PROFILE")
[[ "$PROFILE" != host ]] || command+=(--host "$HOST")
# Both samples must share an origin, including macOS's system Python 3.9.
start="$(python3 "$ROOT/scripts/inventory/monotonic-clock.py")" || exit 2
status=0
"${command[@]}" || status=$?
end="$(python3 "$ROOT/scripts/inventory/monotonic-clock.py")" || exit 2
duration="$(awk -v a="$start" -v b="$end" 'BEGIN {printf "%.3f", b-a}')"
within_budget="$(awk -v duration="$duration" -v budget="$BUDGET" 'BEGIN {print (duration >= 0 && duration < budget) ? "true" : "false"}')"

jq -n \
  --arg profile "$PROFILE" \
  --arg host "${HOST:-}" \
  --arg status "$([[ "$status" -eq 0 ]] && echo PASS || echo FAIL)" \
  --argjson exit_code "$status" \
  --argjson duration_seconds "$duration" \
  --argjson budget_seconds "$BUDGET" \
  --argjson within_budget "$within_budget" \
  --arg results_file "$GUARDRAIL_RUN_DIR/results.jsonl" \
  '{profile:$profile, host:(if $host == "" then null else $host end), status:$status, exit_code:$exit_code, duration_seconds:$duration_seconds, budget_seconds:$budget_seconds, within_budget:$within_budget, results_file:$results_file}' \
  >"$ARTIFACT_DIR/budget.json"

printf 'guardrail budget: profile=%s' "$PROFILE"
[[ -z "$HOST" ]] || printf ' host=%s' "$HOST"
printf ' duration=%ss budget=<%ss status=%s\n' "$duration" "$BUDGET" "$status"

[[ "$status" -eq 0 ]] || exit "$status"
[[ "$within_budget" == true ]] || { echo 'guardrail performance budget exceeded' >&2; exit 3; }
