#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
BUDGET_RUNNER="$ROOT/scripts/inventory/run-guardrail-budget.sh"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

cat >"$tmp/fake-runner" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p "$GUARDRAIL_RUN_DIR"
printf '{"name":"fixture","status":"%s"}\n' "${FAKE_STATUS_LABEL:-PASS}" >"$GUARDRAIL_RUN_DIR/results.jsonl"
/bin/sleep "${FAKE_DELAY:-0}"
exit "${FAKE_EXIT:-0}"
EOF
chmod +x "$tmp/fake-runner"

GUARDRAIL_RUNNER="$tmp/fake-runner" FAKE_DELAY=0.05 "$BUDGET_RUNNER" quick 2 "$tmp/pass" >/dev/null
jq -e '.profile == "quick" and .host == null and .status == "PASS" and .within_budget == true and .budget_seconds == 2' "$tmp/pass/budget.json" >/dev/null

if GUARDRAIL_RUNNER="$tmp/fake-runner" FAKE_DELAY=0.3 "$BUDGET_RUNNER" host 0.1 "$tmp/slow" freesia >"$tmp/slow.log" 2>&1; then
  echo 'budget runner accepted an over-budget host profile' >&2
  jq '{duration_seconds, budget_seconds, within_budget, exit_code}' "$tmp/slow/budget.json" >&2
  tail -5 "$tmp/slow.log" >&2
  exit 1
else
  [[ "$?" -eq 3 ]]
fi
jq -e '.profile == "host" and .host == "freesia" and .status == "PASS" and .within_budget == false' "$tmp/slow/budget.json" >/dev/null

if GUARDRAIL_RUNNER="$tmp/fake-runner" FAKE_EXIT=7 FAKE_STATUS_LABEL=FAIL "$BUDGET_RUNNER" full 10 "$tmp/fail" >/dev/null 2>&1; then
  echo 'budget runner hid the wrapped guardrail failure' >&2
  exit 1
else
  [[ "$?" -eq 7 ]]
fi
jq -e '.profile == "full" and .status == "FAIL" and .exit_code == 7' "$tmp/fail/budget.json" >/dev/null

# Reproduce macOS Python < 3.10 even on Linux/recent Python: every fresh
# interpreter starts its public monotonic() clock at an unrelated origin.
# The shared kernel clock must still measure the wrapped sleep correctly.
real_python="$(command -v python3)"
mkdir -p "$tmp/bin"
cat >"$tmp/bin/python3" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
[[ "${FAKE_CLOCK_MODE:-}" != error ]] || exit 9
exec "$REAL_PYTHON" -c '
import os, pathlib, runpy, sys, time
time.monotonic = lambda: 0.01
if os.environ.get("FAKE_CLOCK_MODE") == "backwards":
    marker = pathlib.Path(os.environ["FAKE_CLOCK_MARKER"])
    value = 1.0 if marker.exists() else 2.0
    marker.touch()
    time.clock_gettime = lambda clock: value
args = sys.argv[1:]
if args[0] == "-c":
    sys.argv = ["-c", *args[2:]]
    exec(args[1])
else:
    sys.argv = args
    runpy.run_path(args[0], run_name="__main__")
' "$@"
EOF
chmod +x "$tmp/bin/python3"
if PATH="$tmp/bin:$PATH" REAL_PYTHON="$real_python" GUARDRAIL_RUNNER="$tmp/fake-runner" FAKE_DELAY=0.3 \
  "$BUDGET_RUNNER" host 0.1 "$tmp/local-origin" freesia >"$tmp/local-origin.log" 2>&1; then
  echo 'budget runner compared process-local clock origins' >&2
  exit 1
else
  [[ "$?" -eq 3 ]]
fi
jq -e '.duration_seconds >= 0.3 and .within_budget == false and .exit_code == 0' "$tmp/local-origin/budget.json" >/dev/null

# An invalid clock cannot turn into a passing budget (or hide a clock error).
if PATH="$tmp/bin:$PATH" REAL_PYTHON="$real_python" FAKE_CLOCK_MODE=backwards FAKE_CLOCK_MARKER="$tmp/clock-marker" \
  GUARDRAIL_RUNNER="$tmp/fake-runner" "$BUDGET_RUNNER" quick 2 "$tmp/backwards" >"$tmp/backwards.log" 2>&1; then
  echo 'budget runner accepted a negative duration' >&2
  exit 1
else
  [[ "$?" -eq 3 ]]
fi
jq -e '.duration_seconds == -1 and .within_budget == false' "$tmp/backwards/budget.json" >/dev/null
if PATH="$tmp/bin:$PATH" REAL_PYTHON="$real_python" FAKE_CLOCK_MODE=error \
  GUARDRAIL_RUNNER="$tmp/fake-runner" "$BUDGET_RUNNER" quick 2 "$tmp/clock-error" >"$tmp/clock-error.log" 2>&1; then
  echo 'budget runner ignored a failed clock sample' >&2
  exit 1
else
  [[ "$?" -eq 2 ]]
fi
test ! -e "$tmp/clock-error/budget.json"

test -s "$tmp/pass/run/results.jsonl"
test -s "$tmp/slow/run/results.jsonl"
test -s "$tmp/fail/run/results.jsonl"

echo 'Guardrail budget tests passed'
