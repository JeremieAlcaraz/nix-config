# Daisy Restic shared-contract rollout — 2026-07-31

## Purpose

Issue #668 converges active Daisy application backups onto the cache, progress,
status, prune-result and guarded-lock contract validated on Garage/Lotus by #665.
Targets are derived from first-class inventories; this document records observed
classification and rollout evidence, not a second manually maintained inventory.

## Safety contract

- Audit may cover every target serially and is read-only.
- Apply accepts exactly one `<host>/<workload>` and an exact confirmation token.
- There is no `all apply` or parallel mode.
- Apply refuses active/activating services, Restic/rclone processes and repository locks.
- Paused and custom backup implementations are never applied by the shared rollout.
- Rollout installs units and helpers but does not start a backup.
- Repository unlock remains a separate, explicitly confirmed operation.

## Derived classification

| Host | Workload | State | Classification |
|---|---|---:|---|
| lotus | garage | active | shared, already validated |
| violet | memos | active | shared |
| zinnia | inspiration | active | shared |
| dahlia | imagia | active | shared |
| peony | brand | active | shared |
| freesia | dashboard | active | shared |
| cosmos | oss | active | shared |
| azalea | content | active | shared |
| lily | documents | active | shared |
| primrose | cal-worker | active | shared |
| gardenia | twenty | paused | excluded |
| anemone | mimifit | active | custom implementation, excluded |
| dandelion | gitea | active | custom NixOS implementation, excluded |

The table is reproduced from `scripts/inventory/derive-daisy-guest-index.py` and
source-layout classification. The script remains the executable source of truth.

## Initial read-only audit

The audit found all ten active shared services inactive with active/enabled
timers, zero Restic/rclone processes and zero repository locks. Cache directories
already existed as `root:root` mode `0700`.

Garage/Lotus was fully converged. The other nine shared workloads still lacked:

- `RestartPreventExitStatus=4`;
- progress and final-status artifacts;
- the current shared helper checksums;
- the progress, bounded-trigger and guarded-lock helpers.

This is the expected pre-rollout state. Runtime applications and post-rollout
validation are recorded below after repository-first commit and push.

## Commands

```bash
just daisy-restic-fleet-rollout plan
just daisy-restic-fleet-rollout audit
just daisy-restic-fleet-rollout apply <host> <workload> \
  ROLL-OUT-RESTIC-<host>-<workload>
```

## Rollout results

Repository-first implementation and safety fixes:

- `0c73fe3f`: inventory-derived serial plan/audit/single-target apply;
- `2d85e004`: package-manager processes added as preflight blockers after an interrupted Peony `jq` installation outlived the local SSH timeout;
- `a6673e34`: nested `consistency.pre_backup` declarations preserved for Cal Worker;
- `19f0ac60`: pre-backup hooks canonicalized through `99-daisy-restic-pre-backup.conf`, replacing Azalea's undeclared legacy `prepare.conf` drift.

All ten active shared workloads were applied serially after a clean per-target preflight. The first Peony attempt stopped during package installation before unit convergence; read-only audit later confirmed no package process, backup process or repository lock, and the exact target was retried successfully. No backup was duplicated and no repository was unlocked.

## Bounded live validation

Each active shared workload completed a bounded backup and prune under the new contract:

| Host | Workload | Snapshot | Processed bytes | Backup duration | Prune |
|---|---|---:|---:|---:|---|
| lotus | garage | `b35fda06` | 1,409,790,527 | 14.37 s | completed |
| violet | memos | `405658fa` | 5,446,492 | 13.08 s | completed |
| zinnia | inspiration | `62ecdcf0` | 895,852,065 | 18.03 s | completed |
| dahlia | imagia | `372a6674` | 1,858,693 | 9.36 s | completed |
| peony | brand | `e8640afd` | 294,921,219 | 17.06 s | completed |
| freesia | dashboard | `79aa549e` | 15,423,282 | 15.33 s | completed |
| cosmos | oss | `c3b0f024` | 107,064,390 | 14.43 s | completed |
| azalea | content | `f3437267` | 6,869,776 | 15.43 s | completed |
| lily | documents | `70e1e62b` | 0 | 9.27 s | completed |
| primrose | cal-worker | `dfe017f2` | 2,244,608 | 14.41 s | completed |

Content and Cal Worker both executed their declared transactional `ExecStartPre` hook successfully before snapshot creation.

## Final audit

The final serial audit verified for every active shared workload:

- service inactive with `Result=success`;
- timer active and enabled;
- `RestartPreventExitStatus=4`;
- canonical `99-daisy-restic-pre-backup.conf` only;
- zero Restic/rclone and apt/dpkg processes;
- zero repository locks;
- cache `root:root` mode `0700`;
- progress and final-status artifacts mode `0600`;
- all four installed helper checksums converged to Git.

Gardenia/Twenty remained paused and untouched. Anemone/MimiFit and Dandelion/Gitea remained explicitly classified as custom implementations and untouched by the shared rollout.
