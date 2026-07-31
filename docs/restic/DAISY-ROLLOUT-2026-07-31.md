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

Pending repository-first commit and serial runtime convergence.
