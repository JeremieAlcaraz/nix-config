#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

# shellcheck source=./guardrail-runner-lib.sh
source "$ROOT/scripts/inventory/guardrail-runner-lib.sh"

run() {
  guardrail_run "$*" "$@"
}

for command in python3 yq jq rg uvx timeout; do
  command -v "$command" >/dev/null 2>&1 || {
    if [[ "$command" == timeout ]] && command -v gtimeout >/dev/null 2>&1; then
      continue
    fi
    echo "inventory guardrails: missing required command: $command" >&2
    exit 1
  }
done

guardrail_init_run
trap guardrail_print_summary EXIT

run python3 ./tests/repository/test-architecture.py
run ./scripts/inventory/check-schema-v1.sh
run python3 ./tests/inventory/test-validator.py
run python3 ./scripts/inventory/validate-host-inventory.py --strict

run python3 ./tests/inventory/test-host-skeleton.py
run python3 ./scripts/inventory/check-host-skeleton.py

run python3 ./scripts/inventory/generate-fleet-index.py --check
run python3 ./tests/inventory/test-fleet-index-reconciliation.py
run python3 ./tests/inventory/test-notion-machines-reconciliation.py

secret_validation_mode="${INVENTORY_SECRET_VALIDATION_MODE:-decrypt}"
case "$secret_validation_mode" in
  decrypt)
    run python3 ./scripts/secrets/check-secret-guardrails.py
    ;;
  structural)
    run python3 ./scripts/secrets/check-secret-guardrails.py --skip-decrypt
    ;;
  *)
    echo "inventory guardrails: invalid INVENTORY_SECRET_VALIDATION_MODE: $secret_validation_mode" >&2
    exit 1
    ;;
esac
run ./tests/secrets/test-atomic-secret-write.sh

run ./tests/inventory/test-anemone-promotion.sh
run ./tests/inventory/test-daisy-guest-index.sh
run ./tests/inventory/test-daisy-simple-host-promotion.sh
run ./tests/inventory/test-daisy-stateful-host-promotion.sh
run ./tests/inventory/test-lxc-host-reconstruction.sh
run ./tests/inventory/test-lxc-host-tooling.sh
run python3 ./tests/inventory/test-lxc-host-creation-workflow.py
run ./tests/inventory/test-lavender-android-builder.sh
run python3 ./tests/inventory/test-lxc-lifecycle-flags.py
run ./tests/inventory/test-nixos-template-pair.sh
run python3 ./tests/inventory/test-qemu-host-identity.py
run python3 ./scripts/inventory/plan-fleet-certification.py --check-matrix
run python3 ./tests/inventory/test-fleet-certification-harness.py
run ./tests/inventory/test-edelweiss-certification-adapter.sh
run ./tests/inventory/test-verbena-certification-adapter.sh
run ./tests/inventory/test-seedling-certification-adapter.sh
run python3 ./tests/inventory/test-ts-device-find.py
run python3 ./tests/inventory/test-ts-device-delete.py
run ./tests/inventory/test-anemone-certification-adapter.sh
run ./tests/inventory/test-aster-certification-adapter.sh
run python3 ./tests/inventory/test-ts-authkey-create.py
run python3 ./tests/inventory/test-ts-authkey-revoke.py
run ./tests/inventory/test-azalea-certification-adapter.sh
run python3 ./tests/inventory/test-bellflower-restore-validator.py
run ./tests/inventory/test-bellflower-certification-adapter.sh
run python3 ./tests/inventory/test-calendula-restore-validator.py
run ./tests/inventory/test-calendula-certification-adapter.sh
run ./tests/inventory/test-camellia-reconstruction-contract.sh
run python3 ./tests/inventory/test-carnation-restore-validator.py
run ./tests/inventory/test-carnation-certification-adapter.sh
run python3 ./tests/inventory/test-clover-restore-validator.py
run ./tests/inventory/test-clover-certification-adapter.sh
run python3 ./tests/inventory/test-cosmos-restore-validator.py
run ./tests/inventory/test-cosmos-certification-adapter.sh
run python3 ./tests/inventory/test-dahlia-restore-validator.py
run ./tests/inventory/test-dahlia-certification-adapter.sh
run ./tests/inventory/test-dandelion-restore-validator.sh
run ./tests/inventory/test-dandelion-certification-adapter.sh
run python3 ./tests/inventory/test-freesia-restore-validator.py
run ./tests/inventory/test-freesia-certification-adapter.sh
run ./tests/inventory/test-remaining-fleet-normalization.sh
run python3 ./scripts/inventory/check-obsolete-paths.py
run ./tests/inventory/test-inventory-guardrails.sh
run ./tests/inventory/test-guardrail-instrumentation.sh

printf '\nInventory guardrails passed (offline, no SSH/Notion/Nix mutation).\n'
