# cal-worker backup and restore

Issue: `#638`

## Contract

Primrose sends a consistent SQLite copy to:

```text
rclone:gdrive_capsule:cal-worker
```

Protected state:

- `/var/lib/cal-worker/cal-worker.sqlite3` — Google Calendar sync tokens, decompress-block mappings and reminder delivery idempotency.

Excluded state:

- `/etc/cal-worker/cal-worker.env` (OAuth/Gmail secrets are re-rendered from SOPS via `cal-worker-render-secrets.sh`, never backed up);
- logs and the deployed binary (redeployable from `release.conf`).

## Consistency

The backup uses the standard Daisy app pattern with a transactional pre-step: `prepare-backup-source.sh` runs as `ExecStartPre`, creates an atomic SQLite `.backup` copy under `/opt/daisy-apps/cal-worker/backup-source/` and validates it with `PRAGMA quick_check`. Restic then snapshots the prepared copy. The live service is never paused or stopped.

## Schedule and retention

- timer: `cal-worker-restic-backup.timer`;
- schedule: daily at `04:10` + 5 minutes jitter — after the last Daisy app window (`documents` at 04:00);
- retention: 7 daily snapshots with prune in the same unit;
- Restic host: `primrose`; tags: `cal-worker`, `daisy`.

## Secrets

- shared Daisy OAuth remote `gdrive_capsule` (dedicated Google Cloud client) rendered from encrypted `hosts/daisy/secrets/daisy.yaml` by `restic-rclone-rollout.sh`;
- shared Daisy Restic repository password at `/root/.config/restic/password`, rendered from encrypted `hosts/poppy/secrets/poppy.yaml` (`apps.restic.password`), consistent with every other `gdrive_capsule` repository;
- runtime files are mode `0600`.

## Runtime boundaries

The shared rollout derives the source, repository, schedule and transactional pre-backup hook from inventory-owned configuration:

```bash
just daisy-restic-fleet-rollout audit primrose
just daisy-restic-fleet-rollout apply primrose cal-worker \
  ROLL-OUT-RESTIC-primrose-cal-worker
```

There is no global apply mode. The target apply refuses active jobs, package operations and repository locks.

First snapshot and isolated restore remain separately approved operations.

## Isolated restore smoke

```bash
tailscale ssh root@primrose 'set -euo pipefail
export RESTIC_PASSWORD_FILE=/root/.config/restic/password
RESTORE_DIR="$(mktemp -d /var/tmp/primrose-restore-smoke.XXXXXX)"
trap "rm -rf \"$RESTORE_DIR\"" EXIT
restic restore latest --repo rclone:gdrive_capsule:cal-worker --host primrose --target "$RESTORE_DIR"
db="$(find "$RESTORE_DIR" -name cal-worker.sqlite3 -type f | head -n1)"
test -n "$db"
sqlite3 "file:${db}?mode=ro&immutable=1" "PRAGMA integrity_check;" | grep -qx ok
sqlite3 "file:${db}?mode=ro&immutable=1" "SELECT count(*) FROM sqlite_master WHERE type=\"table\";"
echo "restore smoke OK"'
```

The restore stays under `/var/tmp/primrose-restore-smoke.*` and never touches `/var/lib/cal-worker`.

## Validation evidence

Validated under #668 on 2026-07-31 with shared cache/progress/status helpers:

- transactional `ExecStartPre` completed successfully;
- snapshot `dfe017f2` processed 2,244,608 bytes in 14.41 seconds;
- prune completed;
- final artifacts are mode `0600` and no lock/process remained.

Previously validated under #638 on 2026-07-24:

- repository initialized: `eb83779f40`;
- certified snapshot: `86bf3633` (744 KiB);
- full `restic check --read-data-subset=100%`: no errors;
- isolated restore under `/var/tmp/primrose-restore-smoke.*`: SQLite integrity `ok`, 4 tables restored;
- temporary restore cleanup passed;
- `cal-worker.service` never stopped or paused throughout setup, backup or restore;
- timer enabled and active, next run `04:13:05 UTC` + jitter.

## Production restore

1. select and verify the exact snapshot;
2. restore into an isolated directory and validate SQLite integrity;
3. `systemctl stop cal-worker.service`;
4. preserve the current database for rollback;
5. copy the restored `cal-worker.sqlite3` into `/var/lib/cal-worker/` with owner `cal-worker:cal-worker` mode `0640`;
6. start the service with the scenario disabled, verify health, then re-enable;
7. never run the Go worker and the retired n8n writer simultaneously.

A missing database without backup is recoverable at the cost of a baseline reset (documented in `../README.md`); restoring a known-good copy avoids that reset.
