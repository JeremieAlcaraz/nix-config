#!/usr/bin/env bash
# Story #651 (epic #650): validate that the guardrail instrumentation
# library correctly reports duration/status/exit_code/log for a passing
# step, a failing step, and an artificially hung step killed by timeout,
# and that it never leaks secret values into its reports.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="$ROOT/scripts/inventory/guardrail-runner-lib.sh"

fail() {
  echo "guardrail instrumentation test failed: $*" >&2
  exit 1
}

if [[ "${BASH_VERSINFO[0]:-0}" -lt 5 ]]; then
  fail "this test requires bash >= 5 (found ${BASH_VERSION:-unknown})"
fi

test -f "$LIB" || fail "missing $LIB"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# shellcheck source=../../scripts/inventory/guardrail-runner-lib.sh
source "$LIB"

GUARDRAIL_STEP_TIMEOUT_SECONDS=2
guardrail_init_run "$tmp/run"

secret_value="do-not-leak-this-secret-9f31"

set +e
guardrail_run "fixture-pass" bash -c 'echo hello from pass'
pass_status=$?
guardrail_run "fixture-fail" bash -c 'echo boom stderr >&2; exit 7'
fail_status=$?
GUARDRAIL_STEP_TIMEOUT_SECONDS=1
guardrail_run "fixture-timeout" bash -c 'sleep 30'
timeout_status=$?
guardrail_run "fixture-secret" bash -c "echo token=$secret_value"
secret_status=$?
set -e

report="$GUARDRAIL_RESULTS_FILE"
test -s "$report" || fail "results file is empty: $report"

read_field() {
  local name="$1" field="$2"
  jq -s -r --arg name "$name" --arg field "$field" \
    'map(select(.name == $name)) | .[0][$field]' "$report"
}

# --- passing step ---
[[ "$pass_status" -eq 0 ]] || fail "fixture-pass exit status expected 0, got $pass_status"
[[ "$(read_field fixture-pass status)" == "PASS" ]] || fail "fixture-pass status not PASS"
[[ "$(read_field fixture-pass exit_code)" == "0" ]] || fail "fixture-pass exit_code not 0"
pass_duration="$(read_field fixture-pass duration_seconds)"
awk -v d="$pass_duration" 'BEGIN{ if (d < 0) exit 1 }' || fail "fixture-pass duration_seconds not >= 0: $pass_duration"
pass_log="$(read_field fixture-pass log)"
test -f "$pass_log" || fail "fixture-pass log missing: $pass_log"
grep -q "hello from pass" "$pass_log" || fail "fixture-pass log missing expected output"

# --- failing step ---
[[ "$fail_status" -eq 7 ]] || fail "fixture-fail exit status expected 7, got $fail_status"
[[ "$(read_field fixture-fail status)" == "FAIL" ]] || fail "fixture-fail status not FAIL"
[[ "$(read_field fixture-fail exit_code)" == "7" ]] || fail "fixture-fail exit_code not 7"
fail_log="$(read_field fixture-fail log)"
test -f "$fail_log" || fail "fixture-fail log missing: $fail_log"
grep -q "boom stderr" "$fail_log" || fail "fixture-fail log missing expected output"

# --- timed-out (hung) step ---
[[ "$timeout_status" -eq 124 ]] || fail "fixture-timeout exit status expected 124, got $timeout_status"
[[ "$(read_field fixture-timeout status)" == "TIMEOUT" ]] || fail "fixture-timeout status not TIMEOUT"
timeout_duration="$(read_field fixture-timeout duration_seconds)"
awk -v d="$timeout_duration" 'BEGIN{ if (d > 10) exit 1 }' || fail "fixture-timeout took too long to be killed: ${timeout_duration}s"
timeout_log="$(read_field fixture-timeout log)"
test -f "$timeout_log" || fail "fixture-timeout log missing: $timeout_log"

# --- no secret leakage into the machine-readable report ---
if grep -q "$secret_value" "$report"; then
  fail "results.jsonl leaked a secret-like value"
fi
[[ "$(read_field fixture-secret status)" == "PASS" ]] || fail "fixture-secret status not PASS"

# --- fail-fast is preserved under set -e ---
set_e_output="$tmp/set-e.out"
if bash -c "
set -euo pipefail
source '$LIB'
guardrail_init_run '$tmp/run-erroff'
guardrail_run 'erroff-fail' bash -c 'exit 5'
echo 'unreachable'
" >"$set_e_output" 2>&1; then
  fail "guardrail_run failure did not stop a caller running under set -e"
fi
grep -q "unreachable" "$set_e_output" && fail "caller continued past a failing step under set -e"

printf 'guardrail instrumentation tests passed\n'
