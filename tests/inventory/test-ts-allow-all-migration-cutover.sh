#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
CUTOVER="$ROOT/scripts/tailscale/ts-allow-all-migration-cutover.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
LOG="$TMP/calls.log"
PLAN="$TMP/plan.json"
touch "$PLAN"

cat >"$TMP/migration" <<'SH'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$CALL_LOG"
SH
cat >"$TMP/smoke-ok" <<'SH'
#!/usr/bin/env bash
exit 0
SH
cat >"$TMP/smoke-fail" <<'SH'
#!/usr/bin/env bash
exit 1
SH
chmod +x "$TMP/migration" "$TMP/smoke-ok" "$TMP/smoke-fail"

if CALL_LOG="$LOG" TS_MIGRATION_TOOL="$TMP/migration" TS_MIGRATION_SMOKE_TOOL="$TMP/smoke-ok" \
  "$CUTOVER" "$PLAN" yes >/dev/null 2>&1; then
  echo 'cutover accepted an inexact confirmation' >&2
  exit 1
fi
[[ ! -e "$LOG" ]] || { echo 'cutover mutated policy after an inexact confirmation' >&2; exit 1; }

CALL_LOG="$LOG" TS_MIGRATION_TOOL="$TMP/migration" TS_MIGRATION_SMOKE_TOOL="$TMP/smoke-ok" \
  "$CUTOVER" "$PLAN" APPLY-TAILNET-ACL-MIGRATION >/dev/null
[[ "$(wc -l <"$LOG" | tr -d ' ')" == 1 ]]
grep -Fqx "apply --plan $PLAN --confirm APPLY-TAILNET-ACL-MIGRATION" "$LOG"

: >"$LOG"
if CALL_LOG="$LOG" TS_MIGRATION_TOOL="$TMP/migration" TS_MIGRATION_SMOKE_TOOL="$TMP/smoke-fail" \
  "$CUTOVER" "$PLAN" APPLY-TAILNET-ACL-MIGRATION >/dev/null 2>&1; then
  echo 'cutover reported success after a failed smoke' >&2
  exit 1
fi
[[ "$(wc -l <"$LOG" | tr -d ' ')" == 2 ]]
grep -Fqx "apply --plan $PLAN --confirm APPLY-TAILNET-ACL-MIGRATION" "$LOG"
grep -Fqx "rollback --plan $PLAN --confirm ROLLBACK-TAILNET-ACL-MIGRATION" "$LOG"

echo 'Tailscale allow-all cutover guard tests passed'
