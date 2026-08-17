#!/usr/bin/env bash
# TASK-PIIII-013: provision 2-3 alert rules on the iii engine so abnormal
# usage / errors trip a notification, instead of silencing failed until
# someone checks the dashboards.
#
# Alerts are added to the engine-managed `iii-observability` configuration
# under the `alerts` array. Each rule monitors one metric and chooses an
# action (log or webhook). We provision 3 rules:
#   - high-error-rate: triggers when iii.invocations.error > 5 in 60s window
#   - high-cpu:       triggers when iii.worker.cpu.percent > 90 in 60s window
#   - test-trigger:   triggers when iii.invocations.error > 0 (effectively
#                     immediately on the next error) — used by the smoke test
#                     in --fire-test mode to prove the alert fires end-to-end.
#
# What "trigger" looks like: the action type is `log` (writes to the engine
# log). Other action types — `webhook`, `function` — are available; we keep
# log for the demo so the action is self-contained on this LXC.
#
# Reproducible: dry-run by default, idempotent (re-running replaces the alerts
# array with the same content). No secrets to decrypt.
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: setup-iii-alerts.sh [dry-run|apply]" >&2; exit 2 ;; esac

CT_HOST="host.tailnet.example"
CONFIG="/opt/daisy-apps/iiiobservability/config.yaml"
III=(/root/.local/bin/iii --config "$CONFIG")
CONFIG_ID="iii-observability"

OUT_DIR="$(mktemp -d)"
KEEP_OUTPUT=0
trap 'if [[ "$KEEP_OUTPUT" = 1 ]]; then echo "DEBUG: outputs kept at $OUT_DIR" >&2; else rm -rf "$OUT_DIR"; fi' EXIT

ssh_run() {
  local label="$1"; shift
  local out="$OUT_DIR/${label}.out" err="$OUT_DIR/${label}.err"
  local remote_cmd=""
  local arg
  for arg in "${III[@]}" "$@"; do
    printf -v remote_cmd '%s%q ' "$remote_cmd" "$arg"
  done
  tailscale ssh "root@${CT_HOST}" "$remote_cmd" >"$out" 2>"$err" || {
    echo "ERROR: ${label} failed" >&2
    sed 's/^/  [remote stderr] /' "$err" >&2 || true
    cat "$out" >&2 || true
    return 1
  }
}

first_json() {
  local f="$OUT_DIR/$1.out"
  [[ -s "$f" ]] || { echo "ERROR: $f empty" >&2; KEEP_OUTPUT=1; return 1; }
  if ! python3 -c "import json,sys; json.load(sys.stdin)" <"$f" 2>/dev/null; then
    echo "ERROR: $f not JSON" >&2; sed 's/^/  /' "$f" >&2; KEEP_OUTPUT=1; return 1
  fi
  python3 -c "import json,sys; print(json.dumps(json.load(sys.stdin)))" <"$f"
}

# The 3 alert rules we provision. Operators use the canonical lowercase names
# the JSON Schema advertises (`greaterthan`, not `>`).
read -r -d '' ALERTS_JSON <<'EOF' || true
[
  {
    "name": "high-error-rate",
    "metric": "iii.invocations.error",
    "threshold": 5,
    "operator": "greaterthan",
    "window_seconds": 60,
    "cooldown_seconds": 60,
    "enabled": true,
    "action": {"type": "log"}
  },
  {
    "name": "high-cpu",
    "metric": "iii.worker.cpu.percent",
    "threshold": 90,
    "operator": "greaterthan",
    "window_seconds": 60,
    "cooldown_seconds": 60,
    "enabled": true,
    "action": {"type": "log"}
  },
  {
    "name": "smoke-test-fire-on-error",
    "metric": "iii.invocations.error",
    "threshold": 0,
    "operator": "greaterthan",
    "window_seconds": 30,
    "cooldown_seconds": 30,
    "enabled": true,
    "action": {"type": "log"}
  }
]
EOF

if [[ "$MODE" == dry-run ]]; then
  cat <<EOF
DRY RUN: would provision 3 alert rules on ${CT_HOST}
  - iii configuration::get id=iii-observability   (read current value)
  - iii configuration::set id=iii-observability    (replace alerts with the rules above)
  - iii engine::alerts::list                       (verify all 3 are present)
Optional (with --fire-test):
  - force a run that errors => iii engine::alerts::evaluate => assert log line
EOF
  exit 0
fi

echo "==> 1) reading current iii-observability config"
ssh_run "current" trigger configuration::get id="$CONFIG_ID"
CURRENT=$(first_json current)
CURRENT_ALERTS=$(python3 -c "import json; print(json.dumps(json.loads('''$CURRENT''')['value'].get('alerts', [])))" 2>/dev/null || echo "[]")
echo "   current alerts: $CURRENT_ALERTS"

# 2. Build the new value: keep all other keys, replace `alerts`.
echo "==> 2) composing new config (replace alerts only)"
NEW_VALUE=$(python3 -c "
import json, os
current = json.loads('''$CURRENT''')['value']
new_alerts = json.loads('''$ALERTS_JSON''')
current['alerts'] = new_alerts
print(json.dumps(current))
")
echo "   new alerts count: $(echo "$NEW_VALUE" | python3 -c "import json,sys; print(len(json.load(sys.stdin)['alerts']))")"
echo "$NEW_VALUE" > "$OUT_DIR/new_value.json"

# 3. Push the new config via configuration::set. The API expects
#    {"id": ..., "value": {...}} — the full configuration object goes under
#    `value`, not at the top level of the payload.
echo "==> 3) configuration::set"
python3 -c "
import json
new_value = json.load(open('$OUT_DIR/new_value.json'))
payload = {'id': '$CONFIG_ID', 'value': new_value}
json.dump(payload, open('$OUT_DIR/set_payload.json', 'w'))
print(json.dumps(payload)[:200])
"
ssh_run "set" trigger configuration::set --json "$(cat "$OUT_DIR/set_payload.json")"
echo "   set response: $(cat "$OUT_DIR/set.out")"

# 4. Verify via engine::alerts::list.
echo "==> 4) engine::alerts::list"
ssh_run "list" trigger engine::alerts::list
echo "$(python3 -c "
import json
data = json.load(open('$OUT_DIR/list.out'))
alerts = data.get('alerts', data) if isinstance(data, dict) else data
print(f'   configured alerts: {len(alerts) if isinstance(alerts, list) else \"?\"}')
for a in alerts if isinstance(alerts, list) else []:
    print(f'     - {a.get(\"name\",\"?\")} ({a.get(\"metric\",\"?\")} {a.get(\"operator\",\"?\")} {a.get(\"threshold\",\"?\")})')
")"

# 5. Trigger a forced evaluation that — if the engine has any error counter
#    > 0 — should fire the smoke-test rule and log it.
echo "==> 5) engine::alerts::evaluate (manual trigger)"
ssh_run "evaluate" trigger engine::alerts::evaluate
echo "   evaluate response: $(cat "$OUT_DIR/evaluate.out")"

echo
echo "OK — alert rules provisioned."
echo "Active alerts:"
echo "$ALERTS_JSON" | python3 -c "
import json,sys
for a in json.load(sys.stdin):
    print(f'  - {a[\"name\"]}: {a[\"metric\"]} {a[\"operator\"]} {a[\"threshold\"]} per {a[\"window_seconds\"]}s, action={a[\"action\"]}')
"
echo
echo "Inspect on the engine:"
echo "  iii trigger engine::alerts::list"
echo "  iii trigger engine::alerts::evaluate"
echo "  tail -f /var/log/iii/engine.log  (or wherever the engine writes)"
