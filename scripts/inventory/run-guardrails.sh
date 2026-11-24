#!/usr/bin/env bash
# shellcheck disable=SC2031
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
cd "$ROOT"

# shellcheck disable=SC1091
source "$ROOT/scripts/inventory/guardrail-runner-lib.sh"
# shellcheck disable=SC1091
source "$ROOT/scripts/inventory/guardrail-parallel-lib.sh"

PROFILE="full"
HOST=""
LIST_ONLY=0
SELECTED_HOST_STEPS=0
GUARDRAIL_WORKERS="${GUARDRAIL_WORKERS:-4}"
PARALLEL_MANIFEST_DIR=""
PARALLEL_JOBS_DIR=""
PARALLEL_FULL_STEP_INDEX=0

usage() {
  cat >&2 <<'EOF'
Usage:
  run-guardrails.sh [--profile quick|host|full] [--host HOST] [--list]

Profiles:
  quick  Fast global repository invariants only.
  host   quick plus the offline validator/adapter fixtures owned by HOST.
  full   Every offline guardrail, sequentially (historical default).

Options:
  --host HOST  Required with --profile host; refused for quick/full.
  --list       Print the selected commands without executing them.
  -h, --help   Show this help.

The historical no-argument invocation remains equivalent to --profile full.
No profile runs a live fleet certification.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --profile)
      [[ $# -ge 2 ]] || { usage; exit 2; }
      PROFILE="$2"
      shift 2
      ;;
    --host)
      [[ $# -ge 2 ]] || { usage; exit 2; }
      HOST="$2"
      shift 2
      ;;
    --list)
      LIST_ONLY=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "inventory guardrails: unknown argument: $1" >&2
      usage
      exit 2
      ;;
  esac
done

case "$PROFILE" in
  quick|host|full) ;;
  *)
    echo "inventory guardrails: invalid profile: $PROFILE (expected quick, host or full)" >&2
    exit 2
    ;;
esac

if [[ "$PROFILE" == host ]]; then
  [[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || {
    echo "inventory guardrails: --profile host requires --host <known-host>" >&2
    exit 2
  }
  [[ -f "$ROOT/hosts/$HOST/inventory.yaml" ]] || {
    echo "inventory guardrails: unknown host: $HOST" >&2
    exit 2
  }
elif [[ -n "$HOST" ]]; then
  echo "inventory guardrails: --host is only valid with --profile host" >&2
  exit 2
fi

run() {
  guardrail_run "$*" "$@"
}

# step <scope> <owner> <command> [args...]
#
# scope=quick: an invariant required for every profile.
# scope=full: an offline fixture/contract kept for complete coverage only.
# scope=host: an offline validator/adapter owned by one host. The host profile
# runs only matching owner steps; full groups matching host steps in one worker.
# Full-only fixture steps each receive their own isolated worker job.
step() {
  local scope="$1" owner="$2"
  shift 2
  local selected=0 manifest_owner=""

  case "$PROFILE:$scope" in
    quick:quick|host:quick|full:quick|full:full|full:host)
      selected=1
      ;;
    host:host)
      if [[ "$owner" == "$HOST" ]]; then
        selected=1
        SELECTED_HOST_STEPS=$((SELECTED_HOST_STEPS + 1))
      fi
      ;;
  esac

  [[ "$selected" -eq 1 ]] || return 0
  if [[ "$LIST_ONLY" -eq 1 ]]; then
    printf '%s\t%s\t' "$scope" "$owner"
    printf '%q ' "$@"
    printf '\n'
  elif [[ "$PROFILE" == full && ( "$scope" == host || "$scope" == full ) ]]; then
    manifest_owner="$owner"
    if [[ "$scope" == full ]]; then
      PARALLEL_FULL_STEP_INDEX=$((PARALLEL_FULL_STEP_INDEX + 1))
      printf -v manifest_owner 'full-%03d' "$PARALLEL_FULL_STEP_INDEX"
    fi
    {
      printf '%q ' "$@"
      printf '\n'
    } >>"$PARALLEL_MANIFEST_DIR/$manifest_owner.commands"
  else
    run "$@"
  fi
}

if [[ "$LIST_ONLY" -eq 0 ]]; then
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
  if [[ "$PROFILE" == full ]]; then
    [[ "$GUARDRAIL_WORKERS" =~ ^[1-4]$ ]] || {
      echo "inventory guardrails: GUARDRAIL_WORKERS must be between 1 and 4" >&2
      exit 2
    }
    # CI may reuse an artifact root between dispatches. Never append this
    # run's schedule to a previous run's manifests or reuse worker logs.
    parallel_batch="$(mktemp -d "$GUARDRAIL_RUN_DIR/batch.XXXXXX")"
    PARALLEL_MANIFEST_DIR="$parallel_batch/manifests"
    PARALLEL_JOBS_DIR="$parallel_batch/jobs"
    mkdir -p "$PARALLEL_MANIFEST_DIR" "$PARALLEL_JOBS_DIR"
  fi
fi

# Keep this schedule in the historical execution order. A full profile must
# remain coverage-equivalent to the former no-argument monolithic runner.
step quick global python3 ./tests/repository/test-architecture.py
step full global ./scripts/inventory/check-schema-v1.sh
step full global python3 ./tests/inventory/test-validator.py
step full global python3 ./tests/inventory/test-service-dependencies.py
step quick global python3 ./scripts/inventory/validate-host-inventory.py --strict

step full global python3 ./tests/inventory/test-host-skeleton.py
step quick global python3 ./scripts/inventory/check-host-skeleton.py

step quick global python3 ./scripts/inventory/generate-fleet-index.py --check
step full global python3 ./tests/inventory/test-fleet-index-reconciliation.py
step full global python3 ./tests/inventory/test-notion-machines-reconciliation.py

secret_validation_mode="${INVENTORY_SECRET_VALIDATION_MODE:-decrypt}"
case "$secret_validation_mode" in decrypt|structural) ;; *)
  echo "inventory guardrails: invalid INVENTORY_SECRET_VALIDATION_MODE: $secret_validation_mode" >&2
  exit 1
esac
# quick/host validate encrypted shape and ownership without requiring an Age
# identity. Full preserves the historical configurable decrypt/structural mode.
if [[ "$PROFILE" != full ]]; then
  secret_validation_mode=structural
fi
if [[ "$secret_validation_mode" == decrypt ]]; then
  step quick global python3 ./scripts/secrets/check-secret-guardrails.py
else
  step quick global python3 ./scripts/secrets/check-secret-guardrails.py --skip-decrypt
fi
step full global ./tests/secrets/test-atomic-secret-write.sh

step host anemone ./tests/inventory/test-anemone-promotion.sh
step host anemone ./tests/inventory/test-anemone-oom-guardrails.sh
step quick global ./tests/inventory/test-live-mirror.sh
step quick global ./tests/inventory/test-content-sync.sh
step quick global ./tests/inventory/test-content-legacy-layout.sh
step quick global ./tests/inventory/test-mimirelation-sync.sh
step quick global python3 ./tests/inventory/test-workspace-cutover.py
step quick global python3 ./tests/inventory/test-mimirelation-remote-dev.py
step quick global python3 ./tests/inventory/test-jasmine-gitea-access.py
step quick global node --test ./tests/inventory/test-gitea-one-password.mjs
step quick global python3 ./tests/inventory/test-git-mirrors.py
step quick global python3 ./tests/inventory/test-dev-checkout-layout.py
step quick global python3 ./ops/remote-workspace/fleet.py validate
step quick global python3 ./ops/remote-workspace/fleet.py matrix-check
step quick global python3 ./tests/inventory/test-host-capabilities.py
step quick global python3 ./tests/inventory/test-agent-tools.py
step quick global python3 ./tests/inventory/test-hyacinth-integrations.py
step quick global python3 ./tests/inventory/test-pi-install.py
step quick global python3 ./tests/inventory/test-observed-convergence.py
step quick global python3 ./tests/inventory/test-remote-workspace-plan.py
step quick global python3 ./tests/inventory/test-remote-workspace-agent-contract.py
step quick global python3 ./tests/inventory/test-remote-workspace-runtime.py
step quick global ./tests/inventory/test-mimihome-sync.sh
step quick global ./tests/inventory/test-mimihome-live.sh
step quick global ./tests/inventory/test-mimijob-live.sh
step quick global ./tests/inventory/test-mimijob-data-migration.sh
step quick global ./tests/inventory/test-mimijob-backup.sh
step quick global ./tests/inventory/test-mimijob-publication.sh
step quick global ./tests/inventory/test-mimihome-backup.sh
step quick global ./tests/inventory/test-mimihome-publication.sh
step quick global ./tests/inventory/test-mimibook-sync.sh
step quick global ./tests/inventory/test-mimibook-live.sh
step quick global ./tests/inventory/test-mimibook-workspaces.sh
step host buttercup python3 ./tests/inventory/test-buttercup-mimibook-restore-validator.py
step quick global ./tests/inventory/test-bluebell-content.sh
step quick global ./tests/inventory/test-oss-live.sh
step quick global ./tests/inventory/test-azalea-content-release.sh
step quick global ./tests/inventory/test-azalea-code-release.sh
step full global ./tests/inventory/test-daisy-guest-index.sh
step full global ./tests/backups/test-daisy-restic-progress.sh
step full global ./tests/backups/test-daisy-restic-fleet-rollout.sh
step full global ./tests/backups/test-daisy-backup-status-metrics.sh
step full global ./tests/backups/test-daisy-backup-alerting.sh
step full global ./tests/inventory/test-daisy-simple-host-promotion.sh
step full global ./tests/inventory/test-daisy-stateful-host-promotion.sh
step quick global ./tests/inventory/test-social-media-factory-garage-storage.sh
step full global ./tests/inventory/test-lxc-host-reconstruction.sh
step full global ./tests/inventory/test-lxc-host-tooling.sh
step full global python3 ./tests/inventory/test-lxc-host-creation-workflow.py
step host lavender ./tests/inventory/test-lavender-android-builder.sh
step full global python3 ./tests/inventory/test-lxc-lifecycle-flags.py
step full global python3 ./tests/inventory/test-guest-onboot.py
step full global ./tests/inventory/test-nixos-template-pair.sh
step full global python3 ./tests/inventory/test-qemu-host-identity.py
step quick global python3 ./scripts/inventory/plan-fleet-certification.py --check-matrix
step quick global ./tests/inventory/test-certification-fixture-mode.sh
step full global python3 ./tests/inventory/test-fleet-certification-harness.py
step host edelweiss ./tests/inventory/test-edelweiss-certification-adapter.sh
step host verbena ./tests/inventory/test-verbena-certification-adapter.sh
step host seedling ./tests/inventory/test-seedling-certification-adapter.sh
step quick global python3 ./tests/inventory/test-ts-policy-sync.py
step quick global python3 ./tests/inventory/test-ts-allow-all-migration.py
step quick global python3 ./tests/inventory/test-ts-service-remove.py
step quick global ./tests/inventory/test-ts-allow-all-migration-cutover.sh
step quick global ./tests/inventory/test-mimiremind-service-declaration.sh
step quick global ./tests/inventory/test-mimiremind-consumers.sh
step quick global python3 ./tests/inventory/test-mimiremind-consumer-registry.py
step quick global python3 ./tests/inventory/test-mimiremind-consumer-workflow.py
step full global python3 ./tests/inventory/test-ts-device-find.py
step full global python3 ./tests/inventory/test-ts-device-delete.py
step host anemone ./tests/inventory/test-anemone-certification-adapter.sh
step host aster ./tests/inventory/test-aster-certification-adapter.sh
step full global python3 ./tests/inventory/test-ts-authkey-create.py
step full global python3 ./tests/inventory/test-ts-authkey-revoke.py
step host azalea ./tests/inventory/test-azalea-certification-adapter.sh
step host bellflower python3 ./tests/inventory/test-bellflower-restore-validator.py
step host bellflower ./tests/inventory/test-bellflower-certification-adapter.sh
step host calendula python3 ./tests/inventory/test-calendula-restore-validator.py
step host calendula ./tests/inventory/test-calendula-certification-adapter.sh
step host calendula ./tests/inventory/test-calendula-mimiremind-deployment.sh
step host camellia ./tests/inventory/test-camellia-reconstruction-contract.sh
step host carnation python3 ./tests/inventory/test-carnation-restore-validator.py
step host carnation ./tests/inventory/test-carnation-certification-adapter.sh
step host clover python3 ./tests/inventory/test-clover-restore-validator.py
step host clover ./tests/inventory/test-clover-certification-adapter.sh
step host cosmos ./tests/inventory/test-cosmos-runtime-deploy.sh
step host cosmos python3 ./tests/inventory/test-cosmos-restore-validator.py
step host cosmos ./tests/inventory/test-cosmos-certification-adapter.sh
step host dahlia python3 ./tests/inventory/test-dahlia-restore-validator.py
step host dahlia ./tests/inventory/test-dahlia-certification-adapter.sh
step host dandelion ./tests/inventory/test-dandelion-restore-validator.sh
step host dandelion ./tests/inventory/test-dandelion-certification-adapter.sh
step host freesia python3 ./tests/inventory/test-freesia-restore-validator.py
step host freesia ./tests/inventory/test-freesia-certification-adapter.sh
step host fuchsia python3 ./tests/inventory/test-fuchsia-restore-validator.py
step host fuchsia ./tests/inventory/test-fuchsia-certification-adapter.sh
step host gardenia python3 ./tests/inventory/test-gardenia-restore-validator.py
step host gardenia ./tests/inventory/test-gardenia-certification-adapter.sh
step host larkspur python3 ./tests/inventory/test-larkspur-restore-validator.py
step host larkspur ./tests/inventory/test-larkspur-certification-adapter.sh
step host mimosa ./tests/inventory/test-mimosa-surrealist-package.sh
step host mimosa ./tests/inventory/test-mimosa-surrealist-endpoint.sh
step host mimosa ./tests/inventory/test-mimosa-surrealist-editor.sh
step host mimosa ./tests/inventory/test-mimosa-surrealist-operations.sh
step host hyacinth python3 ./tests/inventory/test-hyacinth-restore-validator.py
step host hyacinth python3 ./tests/inventory/test-hyacinth-backup-source.py
step host hyacinth python3 ./tests/inventory/test-hyacinth-upgrade-rehearsal.py
step host hyacinth python3 ./tests/inventory/test-hyacinth-cutover-hermes-home.py
step host hyacinth ./tests/inventory/test-hyacinth-certification-adapter.sh
step full global ./tests/inventory/test-remaining-fleet-normalization.sh
step quick global python3 ./scripts/inventory/check-obsolete-paths.py
step quick global ./tests/inventory/test-cloudflare-dns-shared-secret.sh
step quick global ./tests/inventory/test-inventory-guardrails.sh
step full global ./tests/inventory/test-guardrail-instrumentation.sh
step full global ./tests/inventory/test-guardrail-profiles.sh
step full global ./tests/inventory/test-guardrail-parallel.sh
step full global ./tests/inventory/test-guardrail-ci-workflow.sh

if [[ "$PROFILE" == host && "$SELECTED_HOST_STEPS" -eq 0 ]]; then
  echo "inventory guardrails: no dedicated offline validator/adapter exists for $HOST yet; quick invariants were selected only" >&2
fi

if [[ "$LIST_ONLY" -eq 0 && "$PROFILE" == full ]]; then
  printf '\nRunning independent full and host-owned offline fixtures with %s isolated worker(s).\n' "$GUARDRAIL_WORKERS"
  git_state_before="$({ git rev-parse HEAD; git status --porcelain=v1 -z --untracked-files=all; git diff --binary HEAD; } | git hash-object --stdin)"
  parallel_status=0
  guardrail_run_parallel_manifests "$PARALLEL_MANIFEST_DIR" "$PARALLEL_JOBS_DIR" "$GUARDRAIL_RESULTS_FILE" "$GUARDRAIL_WORKERS" || parallel_status=$?
  git_state_after="$({ git rev-parse HEAD; git status --porcelain=v1 -z --untracked-files=all; git diff --binary HEAD; } | git hash-object --stdin)"
  if [[ "$git_state_before" != "$git_state_after" || -e "$ROOT/.git/index.lock" ]]; then
    echo "inventory guardrails: parallel fixtures modified shared Git state" >&2
    exit 1
  fi
  if [[ "$parallel_status" -ne 0 ]]; then
    echo "inventory guardrails: one or more host fixture jobs failed" >&2
    exit 1
  fi
fi

if [[ "$LIST_ONLY" -eq 0 ]]; then
  printf '\nInventory guardrails passed: profile=%s' "$PROFILE"
  [[ -n "$HOST" ]] && printf ' host=%s' "$HOST"
  printf ' (offline, no SSH/Notion/Nix mutation).\n'
fi
