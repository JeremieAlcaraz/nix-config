# Calendula MimiRemind backup and restore

Issue: `#628`

## Contract

Calendula creates an application-consistent SQLite copy and sends it, encrypted by Restic, to the dedicated Google Drive repository. Repository names, paths, units and tags retain `reminderd` as a stable historical identity during the MimiRemind product migration; changing them belongs to Infra #770, not the functional deployment.

```text
rclone:gdrive_crocus:calendula-reminderd
```

The live database is never copied directly while it may be changing. `prepare-backup-source.py` uses Python's SQLite backup API and atomically replaces the staging copy under:

```text
/var/lib/calendula-backup/reminderd
```

The staging tree contains only:

- `reminders.sqlite` — consistent SQLite copy;
- `manifest.json` — timestamp, size, page count, table count and integrity result, with no reminder content.

## Schedule and retention

- timer: `reminderd-restic-backup.timer`;
- schedule: daily at `01:10`, with up to 10 minutes of jitter;
- retention: 7 daily snapshots;
- tags: `calendula`, `reminderd`, `crocus`;
- Restic host: `calendula`.

## Secrets

Runtime files are installed atomically with mode `0600`:

- `/root/.config/rclone/rclone.conf` containing the `gdrive_crocus` OAuth remote;
- `/root/.config/restic/calendula-reminderd-password` containing the Restic repository password.

The OAuth material is shared by the Crocus backup family under `rclone.gdrive_crocus` in encrypted `secrets/common.yaml`. The repository-specific Restic password is stored in encrypted `services/mimiremind/secrets/mimiremind.yaml`. Never commit rendered files or print their values.

`setup-backup.sh apply` decrypts both manifests into a private temporary directory, renders the two runtime files, installs them atomically and removes the plaintext directory automatically.

## Repository-only dry-runs

These commands do not open SSH connections or decrypt/transfer secrets:

```bash
hosts/calendula/scripts/setup-backup.sh dry-run
hosts/calendula/scripts/restore-smoke.sh dry-run
```

## Runtime apply boundary

Installing packages, credentials and units mutates Calendula and requires explicit approval of the exact command:

```bash
hosts/calendula/scripts/setup-backup.sh apply calendula
```

Setup installs the units and enables the timer for future boots, but deliberately leaves it inactive so `Persistent=true` cannot trigger an unreviewed first run. The first backup remains a separate reviewed operation:

```bash
tailscale ssh root@calendula 'systemctl start reminderd-restic-backup.service'
```

Inspect the service result and recent redacted journal without changing runtime state:

```bash
hosts/calendula/scripts/setup-backup.sh status
```

Only after that snapshot has been verified should the schedule be activated:

```bash
tailscale ssh root@calendula 'systemctl start reminderd-restic-backup.timer'
```

## Isolated restore smoke

After a verified snapshot exists:

```bash
hosts/calendula/scripts/restore-smoke.sh apply calendula
```

The script restores into a fresh `/var/tmp/calendula-restore-smoke.*` directory, validates SQLite integrity and manifest consistency, and removes the temporary tree. It never stops `reminderd` or writes under `/opt/reminderd`.

## Validation evidence

Validated under #628 on 2026-07-23:

- first snapshot: `6e095a07`;
- full `restic check --read-data-subset=100%`: no errors;
- isolated restore: SQLite integrity `ok`, one expected table and matching manifest;
- cleanup: no remaining `/var/tmp/calendula-restore-smoke.*` directory;
- production service PID unchanged throughout backup and restore;
- timer enabled and active, next run scheduled for 2026-07-24 around 01:10 UTC plus jitter.

## Production restore

A production restore is intentionally not automated by this issue. It requires a separate maintenance decision:

1. identify and verify the exact snapshot;
2. restore into an isolated directory;
3. validate SQLite integrity and expected schema;
4. stop `reminderd`;
5. preserve the current database for rollback;
6. atomically replace the database with matching ownership and permissions;
7. start `reminderd` and run `hosts/calendula/scripts/check.sh`.

Never run these production replacement steps as part of the restore smoke test.
