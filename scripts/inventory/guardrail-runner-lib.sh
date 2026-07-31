#!/usr/bin/env bash
# Shared instrumentation library for inventory guardrail runners.
#
# Purpose (story #651, epic #650): give every guardrail step a measured
# duration, a captured log, and a per-step timeout, so a slow or hung test
# is visible instead of being an unexplained 45+ minute wait.
#
# Contract:
# - Offline only. Never invokes ssh/pvesh/pct/qm/tailscale/ntn/nix.
# - Every step writes its own log file plus one append-only JSON-lines
#   report (metadata only: name/status/duration/exit_code/log path/timeout;
#   never raw command output) for later reuse by CI reporting (#655).
# - guardrail_run preserves the wrapped command's real exit status (or 124
#   on timeout) so a caller running under `set -e` keeps today's fail-fast
#   behavior. Continuing past a failed step, profile selection
#   (quick/host/full) and worker isolation belong to later stories
#   (#652-#654), not to this one.

GUARDRAIL_STEP_TIMEOUT_SECONDS="${GUARDRAIL_STEP_TIMEOUT_SECONDS:-600}"
GUARDRAIL_RUN_DIR="${GUARDRAIL_RUN_DIR:-}"
GUARDRAIL_RESULTS_FILE=""
GUARDRAIL_TIMEOUT_BIN=""

_guardrail_resolve_timeout_bin() {
  if [[ -n "$GUARDRAIL_TIMEOUT_BIN" ]]; then
    return 0
  fi
  if command -v timeout >/dev/null 2>&1; then
    GUARDRAIL_TIMEOUT_BIN="timeout"
  elif command -v gtimeout >/dev/null 2>&1; then
    GUARDRAIL_TIMEOUT_BIN="gtimeout"
  else
    echo "guardrail-runner-lib: missing required command: timeout (macOS: 'brew install coreutils')" >&2
    exit 1
  fi
}

# guardrail_init_run [run_dir]
# Prepares the run-scoped artifact directory and results file. Idempotent:
# safe to call more than once, and lazily invoked by guardrail_run if the
# caller did not call it explicitly first.
guardrail_init_run() {
  _guardrail_resolve_timeout_bin
  if [[ -n "${1:-}" ]]; then
    GUARDRAIL_RUN_DIR="$1"
  fi
  if [[ -z "$GUARDRAIL_RUN_DIR" ]]; then
    GUARDRAIL_RUN_DIR="$(mktemp -d "${TMPDIR:-/tmp}/infra-guardrail-run.XXXXXX")"
  fi
  mkdir -p "$GUARDRAIL_RUN_DIR"
  GUARDRAIL_RESULTS_FILE="$GUARDRAIL_RUN_DIR/results.jsonl"
  : > "$GUARDRAIL_RESULTS_FILE"
  printf 'guardrail run artifacts: %s\n' "$GUARDRAIL_RUN_DIR"
}

_guardrail_slug() {
  printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-' | cut -c1-120
}

_guardrail_now() {
  if [[ -n "${EPOCHREALTIME:-}" ]]; then
    printf '%s\n' "$EPOCHREALTIME"
    return 0
  fi
  local value
  value="$(date +%s.%N 2>/dev/null || true)"
  if [[ "$value" =~ ^[0-9]+\.[0-9]+$ ]]; then
    printf '%s\n' "$value"
    return 0
  fi
  # Python is already a required inventory-guardrail dependency. This
  # fallback keeps sub-second timing portable to macOS Bash 3.2 and older
  # date implementations without weakening timeout/status behavior.
  python3 -c 'import time; print(f"{time.time():.9f}")'
}

# guardrail_run <name> <command> [args...]
# Runs <command>, capturing combined stdout/stderr to a per-step log while
# still streaming it live, under a per-step timeout. Returns the wrapped
# command's exit status, or 124 if the timeout fired.
guardrail_run() {
  local name="$1"
  shift
  if [[ $# -eq 0 ]]; then
    echo "guardrail_run: missing command for step '$name'" >&2
    return 2
  fi
  if [[ -z "$GUARDRAIL_RESULTS_FILE" ]]; then
    guardrail_init_run
  fi

  local slug log start end duration status label
  slug="$(_guardrail_slug "$name")"
  log="$GUARDRAIL_RUN_DIR/${slug}.log"

  printf '\n==> %s\n' "$name"
  start="$(_guardrail_now)"
  local had_errexit=0
  case $- in *e*) had_errexit=1 ;; esac
  set +e
  "$GUARDRAIL_TIMEOUT_BIN" "${GUARDRAIL_STEP_TIMEOUT_SECONDS}s" "$@" 2>&1 | tee "$log"
  status="${PIPESTATUS[0]}"
  if [[ "$had_errexit" -eq 1 ]]; then
    set -e
  fi
  end="$(_guardrail_now)"
  duration="$(awk -v a="$start" -v b="$end" 'BEGIN{printf "%.3f", (b - a)}')"

  if [[ "$status" -eq 0 ]]; then
    label="PASS"
  elif [[ "$status" -eq 124 ]]; then
    label="TIMEOUT"
  else
    label="FAIL"
  fi

  jq -n \
    --arg name "$name" \
    --arg status "$label" \
    --argjson duration_seconds "$duration" \
    --argjson exit_code "$status" \
    --arg log "$log" \
    --argjson timeout_seconds "$GUARDRAIL_STEP_TIMEOUT_SECONDS" \
    '{name: $name, status: $status, duration_seconds: $duration_seconds, exit_code: $exit_code, log: $log, timeout_seconds: $timeout_seconds}' \
    >> "$GUARDRAIL_RESULTS_FILE"

  printf '<== %s %s (%ss)\n' "$name" "$label" "$duration"
  if [[ "$label" != "PASS" ]]; then
    printf '    log: %s\n' "$log" >&2
    printf '    last lines:\n' >&2
    tail -n 20 "$log" >&2 2>/dev/null || true
  fi

  return "$status"
}

# guardrail_print_summary
# Prints a slowest-first table of every step recorded so far and the path
# to the machine-readable report. Safe to call even if no step has run.
guardrail_print_summary() {
  if [[ -z "$GUARDRAIL_RESULTS_FILE" || ! -s "$GUARDRAIL_RESULTS_FILE" ]]; then
    return 0
  fi
  printf '\nGuardrail step summary (slowest first):\n'
  jq -s -r 'sort_by(-.duration_seconds)[] | "\(.status)\t\(.duration_seconds)s\t\(.name)"' "$GUARDRAIL_RESULTS_FILE" \
    | awk -F'\t' '{printf "  %-8s %8s  %s\n", $1, $2, $3}'
  printf 'Full report: %s\n' "$GUARDRAIL_RESULTS_FILE"
}
