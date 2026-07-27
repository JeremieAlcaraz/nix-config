# MimiFit PocketBase backup and restore

Issue: MimiFit `#147`

## Contract

Anemone creates an application-consistent copy of the complete PocketBase data directory and sends it to a dedicated encrypted Restic repository:

```text
rclone:gdrive_capsule:mimifit
```

PocketBase's official production documentation requires the application to be stopped when `pb_data` is copied manually. The preparation helper therefore:

1. verifies that `mimifit-pocketbase.service` is healthy;
2. stops it for the shortest possible copy window;
3. checkpoints and validates SQLite;
4. copies `/var/lib/mimifit/pb_data` into a fresh staging tree;
5. writes a content-addressed `manifest.json`;
6. atomically replaces `/var/lib/mimifit-backup/source`;
7. restarts PocketBase and verifies `/api/health`.

A trap restarts PocketBase if preparation fails after the stop. Restic uploads the immutable staging tree only after PocketBase is back online.

## Schedule and retention

- service: `mimifit-restic-backup.service`;
- timer: `mimifit-restic-backup.timer`;
- schedule: daily at `02:20`, with up to 10 minutes of jitter;
- retention: 7 daily and 4 weekly snapshots;
- Restic host: `anemone`;
- tags: `mimifit`, `pocketbase`, `daisy`.

## Secrets

- rclone OAuth runtime configuration: `/root/.config/rclone/rclone.conf`;
- repository password: `/root/.config/restic/mimifit-password`;
- encrypted source: `../secrets/mimifit.yaml`;
- shared Daisy OAuth source: `hosts/daisy/secrets/daisy.yaml`.

Both runtime files use mode `0600`. Setup decrypts secrets only into a private temporary directory, installs them atomically, and removes plaintext automatically. Never print or commit decrypted values.

## Commands

Repository-only plans do not open SSH or decrypt secrets:

```bash
just anemone-backup-setup
just anemone-restore-smoke
```

Converge packages, credentials and units without starting the first backup or changing the timer's active state:

```bash
just anemone-backup-setup apply anemone
```

Run and verify the first snapshot explicitly:

```bash
just anemone-backup-now anemone
```

Rehearse a restore into an isolated temporary directory:

```bash
just anemone-restore-smoke apply anemone
```

Activate the daily schedule only after both operations succeed:

```bash
tailscale ssh root@anemone 'systemctl start mimifit-restic-backup.timer'
just anemone-check
```

## Isolated restore behavior

`restore-smoke.sh` restores the latest snapshot beneath a fresh `/var/tmp/mimifit-restore-smoke.*` directory. It validates every file size and SHA-256, SQLite integrity, table and record counts, migrations, and release metadata. It then starts the restored PocketBase as user `mimifit` on `127.0.0.1:18090`, checks HTTP health, stops it, and removes the plaintext tree.

The production service PID, active release, database inode and listener are checked before and after. The smoke test never writes to `/var/lib/mimifit/pb_data` and never publishes a service.

## Upgrade gate

A release change with existing PocketBase state starts `mimifit-restic-backup.service` before candidate installation or migration. Deployment refuses to continue unless a fresh snapshot ID is recorded successfully. A candidate or migration failure still rolls back the active release as documented in the Anemone runbook.

## Validation evidence

Validated on 2026-07-27 under MimiFit #147:

- first encrypted snapshot: `5d80a8a1`, including 3 PocketBase data files and the generated manifest;
- second idempotence snapshot: `06373acd`;
- `restic check --read-data-subset=100%`: all snapshots, indexes and both data packs valid;
- retention dry-run: policy recognized as 7 daily and 4 weekly snapshots;
- isolated restore: snapshot `5d80a8a1` restored and validated in 20 seconds;
- restored SQLite integrity `ok`, 11 tables, 9 migrations, 6 collections, one sealed placeholder superuser and zero application users;
- temporary PocketBase health succeeded on `127.0.0.1:18090`;
- production PID, active release and database inode remained unchanged during restore;
- timer remained enabled and active across a CT reboot and a repeated setup apply;
- no `/var/tmp/mimifit-restore-smoke.*` plaintext tree remained after the rehearsal;
- the abandoned test repository was removed before the verified repository was promoted to the canonical `gdrive_capsule:mimifit` path;
- post-promotion snapshot `1da503f1` and a second isolated restore in 19 seconds confirmed the canonical path; the temporary `anemone-mimifit` path and old debug artifact are absent.

## Production recovery

Replacing production data is intentionally not automated. It requires a separate maintenance decision and explicit approval:

1. identify and verify the exact Restic snapshot;
2. restore it into an isolated directory;
3. run the validator and temporary PocketBase health check;
4. stop production PocketBase;
5. preserve the current `pb_data` for rollback;
6. atomically replace it with the validated restore;
7. restore ownership `mimifit:mimifit` and mode `0700`;
8. start PocketBase and run `just anemone-check`.

Never replace or delete production `pb_data` as part of a smoke test.
