#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LIB="$ROOT/tests/inventory/lib/certification-fixture-mode.sh"
FIXTURE_SLEEP="$ROOT/tests/inventory/fixtures/bin/sleep"
LIVE_RUNNER="$ROOT/scripts/inventory/run-host-certification.sh"

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

# The no-op primitive fails closed unless the explicit two-part fixture gate is present.
if "$FIXTURE_SLEEP" 1 >"$tmp/ungated.out" 2>"$tmp/ungated.err"; then
  echo 'fixture sleep unexpectedly ran without the offline gate' >&2
  exit 1
fi
grep -Fq 'refused outside' "$tmp/ungated.err"

# Sourcing the fixture helper enables only the test process tree and removes delay.
# shellcheck disable=SC1090
source "$LIB"
certification_fixture_mode_enable
start="$(python3 -c 'import time; print(time.monotonic())')"
sleep 30
end="$(python3 -c 'import time; print(time.monotonic())')"
awk -v start="$start" -v end="$end" 'BEGIN { if (end - start >= 1) exit 1 }'

# Malformed waits are still rejected rather than silently accepted.
if sleep invalid >"$tmp/invalid.out" 2>"$tmp/invalid.err"; then
  echo 'fixture sleep accepted a malformed duration' >&2
  exit 1
fi
grep -Fq 'non-negative numeric duration' "$tmp/invalid.err"

# The live certification runner must never opt into the fixture gate or PATH.
if grep -Eq 'CERTIFICATION_FIXTURE_MODE|offline-test-only|fixtures/bin' "$LIVE_RUNNER"; then
  echo 'live certification runner references the offline fixture gate' >&2
  exit 1
fi

echo 'Certification fixture mode tests passed'
