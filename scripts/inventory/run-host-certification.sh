#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PLANNER="$ROOT/scripts/inventory/plan-fleet-certification.py"
CLEANUP="$ROOT/scripts/inventory/verify-test-cleanup.py"
POLICY="${CERTIFICATION_POLICY:-$ROOT/scripts/inventory/fleet-certification-policy.json}"
STATE_BASE="${XDG_STATE_HOME:-$HOME/.local/state}/infra/fleet-certification"

usage() {
  cat >&2 <<'EOF'
Usage:
  run-host-certification.sh HOST dry-run
  run-host-certification.sh HOST apply CONFIRMATION

There is intentionally no all-host or parallel mode.
EOF
}

HOST="${1:-}"
MODE="${2:-dry-run}"
CONFIRMATION="${3:-}"
[[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { usage; exit 2; }
case "$MODE" in dry-run|apply) ;; *) usage; exit 2 ;; esac

mkdir -p "$STATE_BASE"
chmod 0700 "$STATE_BASE"
plan_file="$(mktemp "$STATE_BASE/.${HOST}-plan.XXXXXX")"
trap 'rm -f "$plan_file"' EXIT
python3 "$PLANNER" --root "$ROOT" --policy "$POLICY" --host "$HOST" --output "$plan_file"

if [[ "$MODE" == dry-run ]]; then
  exit 0
fi

expected="$(jq -r '.confirmation' "$plan_file")"
[[ "$CONFIRMATION" == "$expected" ]] || {
  echo "certification apply refused: expected exact confirmation $expected" >&2
  exit 1
}
[[ "$(jq -r '.blocked_by_open_ledger' "$plan_file")" == false ]] || {
  echo "certification apply refused: another host owns the active cleanup ledger" >&2
  exit 1
}
result="$(jq -r '.row.result' "$plan_file")"
[[ "$result" == PENDING ]] || {
  echo "certification apply refused: matrix result is $result" >&2
  exit 1
}

adapter_relative="$(jq -r '.adapter.script // empty' "$plan_file")"
[[ "$adapter_relative" =~ ^scripts/inventory/certification-adapters/[a-z0-9-]+\.sh$ ]] || {
  echo "certification apply refused: no reviewed adapter policy for $HOST" >&2
  exit 1
}
adapter="$ROOT/$adapter_relative"
[[ -x "$adapter" ]] || {
  echo "certification apply refused: no reviewed executable adapter for $HOST" >&2
  exit 1
}

active="$STATE_BASE/active-ledger.json"
[[ ! -e "$active" ]] || {
  echo "certification apply refused: active ledger already exists: $active" >&2
  exit 1
}

python3 - "$plan_file" "$active" <<'PY'
import json, os, sys
from datetime import datetime, timezone
plan_path, ledger_path = sys.argv[1:]
plan = json.load(open(plan_path))
ledger = {
    "api_version": "infra.jeremiealcaraz.com/fleet-certification-ledger/v1",
    "host": plan["host"],
    "commit": plan["commit"],
    "plan_hash": plan["plan_hash"],
    "confirmation": plan["confirmation"],
    "status": "RUNNING",
    "started_at": datetime.now(timezone.utc).replace(microsecond=0).isoformat(),
    "production_object_id": plan["row"]["production_object_id"],
    "test_name": plan["test_name"],
    "baseline": {},
    "owned_resources": {category: [] for category in plan["cleanup_categories"]},
    "phases": {},
}
temporary = ledger_path + f".tmp-{os.getpid()}"
open(temporary, "w").write(json.dumps(ledger, indent=2, sort_keys=True) + "\n")
os.chmod(temporary, 0o600)
os.replace(temporary, ledger_path)
PY

observed="$STATE_BASE/observed-$HOST.json"
set +e
CERTIFICATION_PLAN="$plan_file" CERTIFICATION_LEDGER="$active" CERTIFICATION_OBSERVED="$observed" "$adapter" run
adapter_status=$?
set -e
if ((adapter_status != 0)); then
  python3 - "$active" "$adapter_status" <<'PY'
import json, os, sys
path, status = sys.argv[1:]
data = json.load(open(path))
data["status"] = "CLEANUP-BLOCKED"
data["adapter_exit"] = int(status)
tmp = path + f".tmp-{os.getpid()}"
open(tmp, "w").write(json.dumps(data, indent=2, sort_keys=True) + "\n")
os.chmod(tmp, 0o600)
os.replace(tmp, path)
PY
  echo "certification adapter failed; cleanup ledger remains open and blocks the matrix" >&2
  exit "$adapter_status"
fi

python3 "$CLEANUP" --host "$HOST" --ledger "$active" --observed-file "$observed" --mark-clean --state-dir "$STATE_BASE"
rm -f "$observed"
echo "certification row completed and cleaned: $HOST"
