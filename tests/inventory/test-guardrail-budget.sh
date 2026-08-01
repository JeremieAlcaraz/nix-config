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

if GUARDRAIL_RUNNER="$tmp/fake-runner" FAKE_DELAY=0.3 "$BUDGET_RUNNER" host 0.1 "$tmp/slow" freesia >/dev/null 2>&1; then
  echo 'budget runner accepted an over-budget host profile' >&2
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

test -s "$tmp/pass/run/results.jsonl"
test -s "$tmp/slow/run/results.jsonl"
test -s "$tmp/fail/run/results.jsonl"

echo 'Guardrail budget tests passed'
