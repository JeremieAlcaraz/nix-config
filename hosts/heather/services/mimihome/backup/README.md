# Mimihome PocketBase backup, migration and restore

Issue: infra `#782`

## Contract

Heather preserves the complete PocketBase directory in a dedicated encrypted Restic repository:

```text
rclone:gdrive_capsule:mimihome
```

PocketBase's production documentation requires the application to be stopped before manually copying `pb_data`. The preparation helper therefore stops the complete `mimihome.service`, checkpoints and validates SQLite, creates a content-addressed staging tree, restarts the service, and validates all three loopback processes before Restic uploads the immutable staging copy.

Only `/var/lib/mimihome/pocketbase` is durable application data. `/srv/mimihome/repo`, `/var/cache/mimihome`, credentials, import rollback copies and temporary restores are excluded.

## Data import

The authoritative pre-Heather source remains `~/Downloads/mimihome/pb_data`. The reviewed import command:

1. refuses an open local writer;
2. checkpoints SQLite and verifies integrity;
3. creates a private retained archive and SHA-256 under `~/.local/state/infra/mimihome-data-import`;
4. validates every file checksum, schema count, record count and expected application migration;
5. validates the transferred copy before stopping Heather;
6. atomically promotes it under `/var/lib/mimihome/pocketbase`;
7. retains the previous Heather directory under `/var/lib/mimihome/import-rollbacks`;
8. rolls back automatically if post-promotion validation or runtime health fails.

Dry-run and exact apply:

```bash
just mimihome-data-import
just mimihome-data-import apply MIMIHOME-DATA-HEATHER
```

This is a data mutation and requires separate explicit approval. It never deletes the local source snapshot or the retained Heather rollback.

## Schedule and retention

- service: `mimihome-restic-backup.service`;
- timer: `mimihome-restic-backup.timer`;
- schedule: daily at `04:20 UTC`, with up to 10 minutes jitter;
- retention: 7 daily and 4 weekly snapshots;
- Restic host: `heather`;
- tags: `mimihome`, `pocketbase`, `daisy`.

The timer remains inactive until a real backup, full Restic check and isolated restore all succeed against the same snapshot.

## Credentials

The durable recovery source is 1Password. Git stores no secret value or item reference. Before approved setup, materialize these values in distinct temporary mode-`0600` files without printing them:

- the Restic repository password recovered from its durable 1Password item;
- the `gdrive_capsule` rclone configuration.

Pass only the temporary paths:

```bash
HEATHER_RESTIC_PASSWORD_SOURCE=/private/0600/restic-password \
HEATHER_RCLONE_CONFIG_SOURCE=/private/0600/rclone.conf \
  just mimihome-backup-setup apply MIMIHOME-BACKUP-HEATHER
```

Runtime destinations are `/root/.config/restic/mimihome-password` and `/root/.config/rclone/rclone.conf`, both mode `0600`. Setup preserves existing non-empty files and never starts a backup or activates the timer.

## Review-first commands

```bash
just mimihome-backup-setup
just mimihome-restore-smoke
```

Separately approved live phases:

```bash
just mimihome-backup-now MIMIHOME-BACKUP-NOW-HEATHER
just mimihome-restore-smoke apply MIMIHOME-RESTORE-SMOKE-HEATHER
just mimihome-backup-timer-activate MIMIHOME-BACKUP-TIMER-HEATHER
just mimihome-backup-check
```

## Isolated restore

The restore smoke selects the latest `heather`/`mimihome` snapshot, restores beneath a fresh `/var/tmp/mimihome-restore-smoke.*` path, validates every file and SQLite fact, and starts only the restored PocketBase on `127.0.0.1:18090` with an empty migrations directory. It proves that the production service PID, database inode and listener remain unchanged, then deletes the plaintext restore.

Replacing production data from Restic is intentionally not automated. It would require a future separate maintenance decision: identify an exact snapshot, validate it in isolation, stop production, retain the current directory for rollback, promote atomically, restore ownership, restart and run all checks.

## Certification gate

`spec.backup.configured` must remain `false` until all of these pass:

- imported data persists through a supervised restart;
- first encrypted snapshot succeeds;
- `restic check --read-data-subset=100%` succeeds;
- retention dry-run succeeds;
- isolated restore health succeeds;
- no temporary plaintext restore remains;
- timer activation and final backup/runtime checks succeed.

Repository-only changes do not authorize any credential read, data import, backup, restore, timer, Tailscale, Proxmox or Notion mutation.

## Live certification — 2026-09-15

- authoritative local data imported atomically; retained local archive checksum passed;
- SQLite integrity `ok`, 15 tables, 11 migrations, 1 user and 1 housing listing;
- pre-import Heather state retained under `/var/lib/mimihome/import-rollbacks/20260915T184535Z/pocketbase`;
- first encrypted snapshot `a0ef33a5bdf9` completed in `rclone:gdrive_capsule:mimihome`;
- all repository packs passed `restic check --read-data-subset=100%`;
- isolated restore of the same snapshot passed every checksum and database fact on `127.0.0.1:18090` while production PID and database inode remained unchanged;
- plaintext restore staging was removed;
- `mimihome-restic-backup.timer` is enabled and active, with its first scheduled run at 04:22 UTC after jitter;
- final backup and runtime checks passed, so `spec.backup.configured` is certified `true`.
