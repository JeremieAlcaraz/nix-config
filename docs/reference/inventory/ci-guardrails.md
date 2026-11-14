# Garde-fous CI de l’inventaire déclaratif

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

Sub-second timing uses Bash 5's `EPOCHREALTIME` when available, then a portable `date`/Python fallback. This keeps the same runner compatible with macOS `/bin/bash` 3.2 as resolved by the repository's login-shell `just` recipes and with current Linux CI shells.

A failing or timed-out step still stops the whole suite immediately (`set -e` fail-fast is preserved); the report only adds visibility, it does not change which steps run or their pass/fail semantics. `tests/inventory/test-guardrail-instrumentation.sh` exercises a passing step, a failing step, an artificially hung step and secret non-leakage against the library directly.

## Guardrail profiles (epic #650, story #652)

The runner exposes three deterministic offline profiles:

```bash
# Fast global invariants: inventory/schema relationships, host skeleton,
# generated fleet index, structural secret ownership, certification matrix,
# obsolete paths and guardrail self-tests.
just inventory-guardrails-quick

# quick plus the restore validator/certification adapter fixtures owned by one host.
just inventory-guardrails-host freesia

# Complete sequential offline coverage (historical behavior).
just inventory-guardrails-full
just inventory-guardrails  # compatibility alias for full
```

The equivalent direct interface is `run-guardrails.sh --profile quick|host|full [--host HOST]`. `--host` is required for `host` and refused for the other profiles. An unknown host fails before any test starts. `--list` prints the selected commands without executing them and exists for deterministic coverage tests and diagnostics.

`quick` and `host` always use structural secret validation (`--skip-decrypt`) so they do not depend on a local Age identity. `full` preserves the historical `INVENTORY_SECRET_VALIDATION_MODE=decrypt|structural` behavior. None of the profiles runs `run-host-certification.sh` or performs a live certification.

A known inventory host without a dedicated offline validator/adapter is accepted by the `host` profile, runs the quick invariants, and emits an explicit warning. This is the expected state for Fuchsia before its #627 adapter is authored; profile selection must not create or improvise that adapter.

Measured warm/local baselines on Marigold after #652:

- `quick`: 57.07s (budget `<60s` met);
- `host --host freesia`: 106.99s (budget `<180s` met; adapter 55.55s);
- `host --host bellflower`: 99.88s (budget `<180s` met; adapter 49.37s).

While #627 remains on hold pending completion of all #650 stories, these profiles are validation primitives only. The intended serial certification workflow is `quick` plus the current host profile for each result, with `full` reserved for milestones and cross-cutting guardrail changes. Stories #654 and #655 now provide the isolated four-worker milestone and the distributed CI execution described below.

## Fixture-only wait elimination (epic #650, story #653)

Offline certification tests source `tests/inventory/lib/certification-fixture-mode.sh`, which prepends a test-owned `sleep` primitive to `PATH`. The primitive removes wall-clock delay from simulated polling, shutdown and health loops while preserving numeric argument validation.

The gate is deliberately two-part: `CERTIFICATION_FIXTURE_MODE=1` and `CERTIFICATION_FIXTURE_PROOF=offline-test-only`. The fixture `sleep` refuses execution without both values. Production adapters are unchanged, remote command strings retain their real waits, and `scripts/inventory/run-host-certification.sh` contains no reference to the fixture mode or its PATH. Therefore an approved live certification continues to use normal runtime polling and shutdown delays.

All positive, collision, restore-failure, runtime-failure and cleanup-failure adapter scenarios remain fail-closed. `tests/inventory/test-certification-fixture-mode.sh` proves the gate is explicit, malformed durations remain rejected and the live runner cannot opt in. The fixture suite also exposed jq object-value expressions that were accepted by newer jq but rejected by the login-shell jq; Bellflower, Carnation and Calendula now parenthesize those array expressions portably.

Measured on Marigold during #653, `quick` completed in 19.97 seconds and a concurrent-load `host --host freesia` run completed in 129.47 seconds, below their `<60s` and `<180s` budgets. The complete sequential certification fixture recipe completed in 449.55 seconds (7m29s) with every positive and negative scenario green. Four-worker isolation, aggregate failure behavior and runner-side budget validation were subsequently completed by #654 and #655.

## Four-worker full profile (epic #650, story #654)

The `full` profile now keeps only `quick` invariants sequential. Every full-only fixture becomes an independent worker job, while a host's restore validator and certification adapter remain grouped sequentially in one owner job. `GUARDRAIL_WORKERS` defaults to `4` and refuses values above the safety cap.

Each job receives its own directories below the run artifact root:

- `TMPDIR=.../jobs/<owner>/tmp`;
- `XDG_STATE_HOME=.../jobs/<owner>/state`;
- per-step logs and `results.jsonl` below `.../jobs/<owner>/run`;
- one deterministic owner console log.

Failures are aggregated only after already-running jobs finish, so one failing adapter cannot hide completed evidence from another. The parent report merges every child JSONL result. Before and after the pool, the runner fingerprints `HEAD`, tracked diffs and untracked state; any persistent Git mutation or `.git/index.lock` fails the run.

`tests/inventory/test-guardrail-parallel.sh` proves one-worker and four-worker coverage, actual overlap, isolated temp/state roots, aggregation of one injected failure while sibling jobs finish, and refusal of a fifth worker. Live `run-host-certification.sh` is not involved and remains strictly serial.

A clean detached worktree validation on Marigold completed the entire four-worker full profile successfully in **229.67 seconds (3m50s)**, well below the `<8m` budget, with all fixture and negative-path results present in the merged report.

## Distributed Gitea Actions guardrails (epic #650, story #655)

`.gitea/workflows/inventory-guardrails.yml` runs a quick global job and a static, fail-fast-disabled matrix for the 16 hosts that own offline adapter or validator fixtures. Every row enforces its own budget through `run-guardrail-budget.sh`: quick `<60s`, host `<180s`. Logs, merged JSONL results and `budget.json` are uploaded as `inventory-quick` or `inventory-host-<host>` artifacts. A separate checkout verifies that generated inventory files remain clean.

`.gitea/workflows/inventory-guardrails-full.yml` is an explicit milestone workflow. It runs the full profile with four workers, structural secret validation and a `<480s` budget. Its artifacts live at `/tmp/inventory-full`, outside the checkout, so the strict shared-Git-state fingerprint still detects real fixture writes instead of the workflow's own logs. Gitea 1.26 requires `actions/upload-artifact@v3`; the workflows also install pinned uv `0.9.7` and Go `1.26.3` for the build-backed Calendula fixture.

### Horloge portable des budgets

Les deux mesures du budget et celles du test de parallélisme utilisent `scripts/inventory/monotonic-clock.py`, qui lit l'horloge noyau `CLOCK_MONOTONIC`, commune aux processus sur macOS/Linux. Ne pas soustraire deux appels `python3 -c '...time.monotonic()...'` : avant Python 3.10, macOS utilisait une origine propre à chaque interpréteur ([documentation Python](https://docs.python.org/3.10/library/time.html#time.monotonic)). Les recettes `just` lancent un shell de connexion qui peut sélectionner le Python système 3.9, même si le shell interactif utilise Python 3.13. Une durée nulle ou négative pouvait ainsi faire accepter un dépassement réel ; le parallélisme n'était pas la cause.

`tests/inventory/test-guardrail-budget.sh` conserve les seuils existants et simule cette origine locale pour vérifier le refus du dépassement, même sur Python récent/Linux. Il vérifie aussi qu'une durée négative ou un échec de lecture de l'horloge n'est jamais accepté. Le code de sortie du workload en échec reste conservé avec une mesure valide. Le test de parallélisme impose désormais des bornes inférieures correspondant aux attentes réelles de ses fixtures, sans relever les budgets quick/host/full.

Runner evidence on 2026-08-01:

- matrix run `6472`: quick **35s**, generated-state check green, 16/16 host rows green; slowest row Anemone **1m15s**, below `<180s`; 17 artifacts published;
- full milestone run `6488`: **110.993s**, below `<480s`, all fixtures green, shared Git state clean, `inventory-full` published.

The workflows remain offline: they do not call the live certification runner, SSH, Notion, Proxmox or Tailscale. Matrix failures are localized to the owning host while sibling rows continue and publish their evidence.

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

Production SOPS manifests are not decrypted in CI. The workflow sets `INVENTORY_SECRET_VALIDATION_MODE=structural`, so `check-secret-guardrails.py --skip-decrypt` validates ownership, paths, encrypted shape and examples without requiring an Age identity. Host-specific tests must honor the same mode rather than calling `sops --decrypt` unconditionally.

Anemone's promotion test delegates its workload manifest check to `scripts/secrets/validate-sops-manifest.sh`. In `structural` mode, the helper verifies SOPS metadata, at least one well-formed Age recipient/envelope, an encrypted SOPS MAC, and `ENC[...]` values for every declared Restic/PocketBase/Garage sensitive path. It never recovers plaintext. In `decrypt` mode (the authorized local default), it runs a real `sops --decrypt` and fails when no valid Age identity is available. `tests/secrets/test-sops-manifest-validation.sh` covers valid structure, missing metadata, plaintext rejection, invalid mode, successful/failed decrypt command behavior and missing Age identity.

The default mode remains `decrypt` and fails closed when SOPS or its identity is unavailable. `secret-atomic-write-test` uses a fake SOPS implementation to exercise failure, signal and permission handling.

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
