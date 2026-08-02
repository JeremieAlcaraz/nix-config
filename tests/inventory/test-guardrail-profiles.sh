#!/usr/bin/env bash
# Story #652 (epic #650): prove quick/host/full selection is deterministic,
# fail-closed and coverage-compatible without executing live infrastructure.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RUNNER="$ROOT/scripts/inventory/run-guardrails.sh"
JUSTFILE="$ROOT/justfile"

fail() {
  echo "guardrail profile test failed: $*" >&2
  exit 1
}

assert_contains() {
  local file="$1" needle="$2"
  grep -Fq -- "$needle" "$file" || fail "$file does not contain: $needle"
}

assert_not_contains() {
  local file="$1" needle="$2"
  if grep -Fq -- "$needle" "$file"; then
    fail "$file unexpectedly contains: $needle"
  fi
}

test -x "$RUNNER" || fail "runner is not executable: $RUNNER"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# Use structural secret validation so command selection is deterministic and
# never depends on a local SOPS identity.
export INVENTORY_SECRET_VALIDATION_MODE=structural

"$RUNNER" --profile quick --list >"$tmp/quick.out" 2>"$tmp/quick.err"
"$RUNNER" --profile host --host freesia --list >"$tmp/freesia.out" 2>"$tmp/freesia.err"
"$RUNNER" --profile host --host fuchsia --list >"$tmp/fuchsia.out" 2>"$tmp/fuchsia.err"
"$RUNNER" --profile host --host larkspur --list >"$tmp/larkspur.out" 2>"$tmp/larkspur.err"
"$RUNNER" --profile host --host lily --list >"$tmp/lily.out" 2>"$tmp/lily.err"
"$RUNNER" --profile full --list >"$tmp/full.out" 2>"$tmp/full.err"
"$RUNNER" --list >"$tmp/legacy.out" 2>"$tmp/legacy.err"

# quick: global invariants only, including the structural secret mode and the
# fleet matrix check, with no per-host adapter/restore fixture.
assert_contains "$tmp/quick.out" $'quick\tglobal\tpython3 ./scripts/inventory/validate-host-inventory.py --strict'
assert_contains "$tmp/quick.out" $'quick\tglobal\tpython3 ./scripts/secrets/check-secret-guardrails.py --skip-decrypt'
assert_contains "$tmp/quick.out" $'quick\tglobal\tpython3 ./scripts/inventory/plan-fleet-certification.py --check-matrix'
assert_not_contains "$tmp/quick.out" "certification-adapter"
assert_not_contains "$tmp/quick.out" "restore-validator"
assert_not_contains "$tmp/quick.out" $'host\t'

# host/freesia: quick plus exactly Freesia's restore validator and adapter;
# no other host-specific fixture is selected.
assert_contains "$tmp/freesia.out" $'host\tfreesia\tpython3 ./tests/inventory/test-freesia-restore-validator.py'
assert_contains "$tmp/freesia.out" $'host\tfreesia\t./tests/inventory/test-freesia-certification-adapter.sh'
[[ "$(grep -c $'^host\tfreesia\t' "$tmp/freesia.out")" -eq 2 ]] || fail "Freesia profile did not select exactly two owned steps"
assert_not_contains "$tmp/freesia.out" "dandelion-certification-adapter"
assert_not_contains "$tmp/freesia.out" "carnation-restore-validator"
test ! -s "$tmp/freesia.err" || fail "Freesia profile emitted an unexpected warning"

# Fuchsia now has a dedicated adapter/validator pair (#627); its profile must
# select exactly those two owned steps in addition to the quick invariants.
assert_contains "$tmp/fuchsia.out" $'host\tfuchsia\tpython3 ./tests/inventory/test-fuchsia-restore-validator.py'
assert_contains "$tmp/fuchsia.out" $'host\tfuchsia\t./tests/inventory/test-fuchsia-certification-adapter.sh'
[[ "$(grep -c $'^host\tfuchsia\t' "$tmp/fuchsia.out")" -eq 2 ]] || fail "Fuchsia profile did not select exactly two owned steps"
test ! -s "$tmp/fuchsia.err" || fail "Fuchsia profile emitted an unexpected warning"

# Larkspur now has a dedicated adapter/validator pair (#627); its profile
# must select exactly those two owned steps in addition to the quick
# invariants.
assert_contains "$tmp/larkspur.out" $'host\tlarkspur\tpython3 ./tests/inventory/test-larkspur-restore-validator.py'
assert_contains "$tmp/larkspur.out" $'host\tlarkspur\t./tests/inventory/test-larkspur-certification-adapter.sh'
[[ "$(grep -c $'^host\tlarkspur\t' "$tmp/larkspur.out")" -eq 2 ]] || fail "Larkspur profile did not select exactly two owned steps"
test ! -s "$tmp/larkspur.err" || fail "Larkspur profile emitted an unexpected warning"

# Lily is a known PENDING inventory row but deliberately has no adapter yet
# (creating it belongs to a future #627 row). Its profile remains selectable
# and safe: only quick invariants are selected and the missing dedicated
# fixture is explicit.
cmp -s "$tmp/quick.out" "$tmp/lily.out" || fail "Lily without an adapter must select exactly the quick invariants"
assert_contains "$tmp/lily.err" "no dedicated offline validator/adapter exists for lily yet"

# Unknown/malformed hosts and invalid argument combinations fail before any
# test executes or is listed.
if "$RUNNER" --profile host --host definitely-not-a-host --list >"$tmp/unknown.out" 2>"$tmp/unknown.err"; then
  fail "unknown host was accepted"
fi
assert_contains "$tmp/unknown.err" "unknown host: definitely-not-a-host"
test ! -s "$tmp/unknown.out" || fail "unknown host listed steps before failing"

if "$RUNNER" --profile host --list >"$tmp/missing.out" 2>"$tmp/missing.err"; then
  fail "host profile without --host was accepted"
fi
assert_contains "$tmp/missing.err" "requires --host"

if "$RUNNER" --profile quick --host freesia --list >"$tmp/wrong-combo.out" 2>"$tmp/wrong-combo.err"; then
  fail "--host was accepted for quick profile"
fi
assert_contains "$tmp/wrong-combo.err" "--host is only valid with --profile host"

if "$RUNNER" --profile turbo --list >"$tmp/invalid-profile.out" 2>"$tmp/invalid-profile.err"; then
  fail "unknown profile was accepted"
fi
assert_contains "$tmp/invalid-profile.err" "invalid profile: turbo"

# full must select every scheduled step, and the historical no-argument
# invocation must remain byte-for-byte equivalent to full selection.
# The source contains both decrypt and structural branches for the same
# secret guardrail; exactly one is selected at runtime.
scheduled_count="$(grep -Ec '^[[:space:]]*step (quick|full|host) ' "$RUNNER")"
expected_full_count=$((scheduled_count - 1))
full_count="$(wc -l < "$tmp/full.out" | tr -d ' ')"
[[ "$full_count" -eq "$expected_full_count" ]] || fail "full selected $full_count of $expected_full_count runtime steps"
cmp -s "$tmp/full.out" "$tmp/legacy.out" || fail "historical no-argument invocation is not equivalent to --profile full"
assert_contains "$tmp/full.out" "test-edelweiss-certification-adapter.sh"
assert_contains "$tmp/full.out" "test-freesia-certification-adapter.sh"
assert_contains "$tmp/full.out" "test-guardrail-instrumentation.sh"
assert_contains "$tmp/full.out" "test-guardrail-parallel.sh"
assert_contains "$tmp/full.out" "test-guardrail-ci-workflow.sh"

# Repository entrypoints expose all three profiles while preserving the
# historical inventory-guardrails recipe as full.
assert_contains "$JUSTFILE" "inventory-guardrails-quick:"
assert_contains "$JUSTFILE" "inventory-guardrails-host host:"
assert_contains "$JUSTFILE" "inventory-guardrails-full:"
assert_contains "$JUSTFILE" "./scripts/inventory/run-guardrails.sh --profile full"

printf 'guardrail profile selection tests passed\n'
