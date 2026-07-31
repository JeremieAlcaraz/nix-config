# Declarative inventory CI guardrails

Issue: #596

## Purpose

The host-centric inventory migration is enforced continuously by one offline command:

```bash
just inventory-guardrails
```

The same script runs in `.gitea/workflows/inventory-guardrails.yml` for relevant pull requests and pushes to `main`. It prevents repository drift without requiring SSH, Proxmox, Tailscale, Notion credentials, decrypted secrets or Nix evaluation.

## Enforced contract

The guardrail runner validates:

1. host inventory v1 JSON Schema and negative schema fixtures;
2. strict inventory relationships with `legacy=0`, `warn=0`, `fail=0`;
3. the kind-aware host skeleton and read-only check entrypoints;
4. deterministic `hosts/README.md` and `hosts/fleet.json` generation;
5. offline Proxmox/Tailscale reconciliation fixtures;
6. offline Notion schema, mapping, idempotence and no-delete fixtures;
7. secret ownership and atomic encrypted-write behavior without decrypting production secrets in CI;
8. Daisy promotion, compatibility aliases and app→host ownership;
9. LXC reconstruction, creation and lifecycle safety;
10. QEMU template and identity safety;
11. retired path and nested Daisy declaration rejection;
12. deliberate mutation fixtures for stale indexes and obsolete paths.

The workflow pins Mike Farah `yq` v4.48.2, `just` v1.40.0 and uv v0.9.7, and installs only `jq`, `ripgrep`, `curl` and CA certificates in addition to the runner's Python and shell environment. It does not rely on tools inherited from a particular runner image.

## Guardrail instrumentation (epic #650, story #651)

`scripts/inventory/run-guardrails.sh` sources `scripts/inventory/guardrail-runner-lib.sh` so every step is measured instead of silently taking as long as it takes. For each step the runner:

- captures combined stdout/stderr to a dedicated log file under a per-run artifact directory (`$TMPDIR/infra-guardrail-run.XXXXXX` by default, or `GUARDRAIL_RUN_DIR` if set);
- applies a per-step timeout (`GUARDRAIL_STEP_TIMEOUT_SECONDS`, default 600s) so a hung test is killed and clearly reported instead of hanging the whole suite;
- records `name`, `status` (`PASS`/`FAIL`/`TIMEOUT`), `duration_seconds`, `exit_code`, `log` path and `timeout_seconds` as one JSON line per step in `results.jsonl` inside that run directory;
- prints a slowest-first summary and the report path at the end of the run (via an `EXIT` trap, so it still prints even when the suite fails fast).

A failing or timed-out step still stops the whole suite immediately (`set -e` fail-fast is preserved); the report only adds visibility, it does not change which steps run or their pass/fail semantics. This is deliberately scoped to instrumentation only: selecting a subset of tests (`--profile quick|host|full`, #652), removing fixture waits (#653) and parallelizing independent adapters (#654) are separate stories. `tests/inventory/test-guardrail-instrumentation.sh` exercises a passing step, a failing step, an artificially hung step and secret non-leakage against the library directly.

## Offline versus live checks

The mandatory CI path is deliberately offline:

```bash
just inventory-guardrails
```

Live read-only reconciliation remains explicit:

```bash
just fleet-reconcile
just inventory-notion-check
```

These commands require infrastructure or Notion access and are not executed for untrusted pull requests. Their fixture equivalents are mandatory in CI.

Production SOPS manifests are not decrypted in CI. The workflow sets `INVENTORY_SECRET_VALIDATION_MODE=structural`, so `check-secret-guardrails.py --skip-decrypt` validates ownership, paths, encrypted shape and examples without requiring an Age identity. The default mode remains `decrypt` and fails closed when SOPS or its identity is unavailable. `secret-atomic-write-test` uses a fake SOPS implementation to exercise failure, signal and permission handling.

Full local decryption remains explicit and may use an authorized key file without printing it:

```bash
SOPS_AGE_KEY_FILE=/path/to/authorized/key.txt just inventory-guardrails
SOPS_AGE_KEY_FILE=/path/to/authorized/key.txt just secret-layout-test
```

Only `decrypt` and `structural` are accepted; an unknown mode is rejected.

## Generated files

`fleet-index-check` regenerates the expected index in memory and rejects any difference in:

- `hosts/README.md`;
- `hosts/fleet.json`.

The workflow also executes `git diff --exit-code` on both files after the complete suite so no test may leave generated drift behind.

## Obsolete path policy

`scripts/inventory/check-obsolete-paths.py` scans tracked files and rejects:

- named guest declarations recreated below `hosts/daisy/apps/`;
- nested Daisy inventories;
- pre-skeleton host paths retired during #612;
- active workflow filters pointing to removed nested workload paths.

Explicit migration tooling, compatibility documentation, tests and dated historical evidence are allow-listed in `scripts/inventory/obsolete-paths.json`. Adding an exception requires a reviewed reason; broad directory exclusions are not acceptable.

The guard caught and corrected stale Garage workflow filters from `hosts/daisy/apps/garage/README.md` to `hosts/lotus/services/garage/README.md` while #596 was implemented.

## Daisy compatibility window

These aliases remain supported through **2026-10-31**:

```text
daisy-app-new
daisy-app-check
daisy-app-apply
daisy-app-logs
daisy-app-restic-install
daisy-app-restic-status
```

They derive ownership from first-class inventories and fail before remote access when app/host resolution is inconsistent. They never recreate a named declaration under `hosts/daisy/apps/<app>`.

Removal after the window requires a separate issue proving:

1. no active external caller remains;
2. canonical host commands are documented everywhere;
3. two consecutive audits need no compatibility fallback;
4. rollback and downstream impact are reviewed.

#596 documents deprecation only; it does not remove an alias.

## Mutation tests

`tests/inventory/test-inventory-guardrails.sh` proves that the guardrails reject:

- an active reference to `hosts/daisy/apps/mimifit`;
- a recreated nested Daisy app directory;
- an inventory change without regenerated fleet output.

The host skeleton suite separately injects a mutating check script, and the validator suite injects legacy inventories, duplicate Notion IDs, invalid relationships and secret ownership violations.

## Rollback

This change is repository and CI only. Rollback is:

```bash
git revert <guardrail-commit>
```

No service, VM, CT, Tailscale identity, Notion page, application data or secret needs runtime rollback. Compatibility aliases exist before and after the revert.
