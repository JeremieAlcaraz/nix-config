#!/usr/bin/env bash
# Shared opt-in acceleration for offline certification fixtures.
# This file is sourced only by tests. Production adapters and the live
# certification runner never add the fixture bin directory to PATH.

certification_fixture_mode_enable() {
  local root
  root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
  export CERTIFICATION_FIXTURE_MODE=1
  export CERTIFICATION_FIXTURE_PROOF=offline-test-only
  export PATH="$root/tests/inventory/fixtures/bin:$PATH"
}
