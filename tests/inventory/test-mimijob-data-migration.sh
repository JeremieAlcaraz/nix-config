#!/usr/bin/env bash
# shellcheck disable=SC2016 # Static source assertions intentionally contain shell variables.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/jonquil/services/mimijob"
SNAPSHOT="${MIMIJOB_INITIAL_SNAPSHOT_PATH:-$HOME/.local/state/mimijob/pocketbase-snapshots/mimijob-pocketbase-20260917T164906Z.tar.gz}"
fail() { echo "mimijob data migration test failed: $*" >&2; exit 1; }

for file in initial-data.conf validate-initial-data.sh check-initial-data.sh apply-initial-data.sh import-initial-data.sh; do
  [[ -f "$SERVICE/$file" ]] || fail "missing migration declaration: $file"
done
for script in validate-initial-data.sh check-initial-data.sh apply-initial-data.sh import-initial-data.sh; do
  [[ -x "$SERVICE/$script" ]] || fail "$script is not executable"
done
# shellcheck disable=SC1091
source "$SERVICE/initial-data.conf"
[[ "$MIMIJOB_INITIAL_ARCHIVE_SHA256" == cea2e3bf3b83c228b81b0974fc5fb145c5d6da10007049fb20e8be8b68972146 ]] || fail "archive pin drift"
[[ "$MIMIJOB_INITIAL_MANIFEST_SHA256" == 59039abba352a9120cdf9f0c65912fa1d4c83f3b48b01bf8ba75a28d80afc33a ]] || fail "manifest pin drift"
[[ "$MIMIJOB_INITIAL_DATA_DB_SHA256" == 06d7c9adb30a07358d2dc9f055c26a5bad570fb372ebaf2583bd5aff336403c3 ]] || fail "data.db pin drift"
[[ "$MIMIJOB_EXPECTED_USERS:$MIMIJOB_EXPECTED_JOB_POSTS:$MIMIJOB_EXPECTED_PROFILE_SETTINGS:$MIMIJOB_EXPECTED_APPLICATION_PROFILES:$MIMIJOB_EXPECTED_JOB_FIT_ASSESSMENTS" == 1:5:1:1:1 ]] || fail "expected logical counts drift"

"$SERVICE/validate-initial-data.sh" "$SNAPSHOT" >/dev/null
"$SERVICE/import-initial-data.sh" dry-run '' "$SNAPSHOT" >/dev/null

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
for suffix in '' .manifest.json .sha256; do cp "$SNAPSHOT$suffix" "$TMP/$(basename "$SNAPSHOT")$suffix"; done
printf 'corruption' >>"$TMP/$(basename "$SNAPSHOT")"
if "$SERVICE/validate-initial-data.sh" "$TMP/$(basename "$SNAPSHOT")" >/dev/null 2>&1; then fail "corrupted archive was accepted"; fi
cp "$SNAPSHOT" "$TMP/$(basename "$SNAPSHOT")"
printf '\n' >>"$TMP/$(basename "$SNAPSHOT").manifest.json"
if "$SERVICE/validate-initial-data.sh" "$TMP/$(basename "$SNAPSHOT")" >/dev/null 2>&1; then fail "modified manifest was accepted"; fi

stop_line="$(grep -n 'systemctl stop "$SERVICE"' "$SERVICE/apply-initial-data.sh" | tail -1 | cut -d: -f1)"
move_line="$(grep -n 'mv "$TARGET" "$ROLLBACK_PATH/pocketbase"' "$SERVICE/apply-initial-data.sh" | cut -d: -f1)"
[[ "$stop_line" -lt "$move_line" ]] || fail "writer stop must precede canonical data movement"
grep -Fq 'port $port remains open after writer stop' "$SERVICE/apply-initial-data.sh" || fail "port stop guard missing"
grep -Fq 'mv "$PROMOTED_SOURCE" "$TARGET"' "$SERVICE/apply-initial-data.sh" || fail "atomic same-filesystem promotion missing"
grep -Fq 'mv "$ROLLBACK_PATH/pocketbase" "$TARGET"' "$SERVICE/apply-initial-data.sh" || fail "automatic rollback path missing"
grep -Fq 'systemctl restart "$SERVICE"' "$SERVICE/apply-initial-data.sh" || fail "persistence restart missing"
grep -Fq 'refusing to repeat it' "$SERVICE/apply-initial-data.sh" || fail "one-shot marker guard missing"
grep -Fq 'mode=ro' "$SERVICE/check-initial-data.sh" || fail "read-only SQLite certification missing"
grep -Fq -- "--exclude='*/._*'" "$SERVICE/validate-initial-data.sh" || fail "portable AppleDouble exclusion missing from validation"
grep -Fq -- "--exclude='*/._*'" "$SERVICE/apply-initial-data.sh" || fail "portable AppleDouble exclusion missing from promotion"
if grep -Eiq '^[[:space:]]*(restic|tailscale (serve|funnel)|pct |qm )|pb:migrate|pocketbase-migrate|superuser upsert' "$SERVICE"/{apply-initial-data.sh,import-initial-data.sh,check-initial-data.sh}; then
  fail "migration scripts cross an excluded operational boundary"
fi

for recipe in mimijob-data-plan mimijob-data-apply mimijob-data-check mimijob-data-test; do
  rg -q "^${recipe}" "$ROOT/justfile" || fail "missing just recipe: $recipe"
done
shellcheck "$SERVICE"/{validate-initial-data.sh,check-initial-data.sh,apply-initial-data.sh,import-initial-data.sh}
printf 'mimijob data migration tests: pinned artifacts, logical integrity, corruption rejection, writer stop, atomic promotion, rollback and boundaries passed\n'
