# Carnation Matrix Instagram backup and restore

Issue: `#632`

## Contract

Carnation sends an encrypted staging tree to:

```text
rclone:gdrive_crocus:carnation-matrix-instagram
```

Protected state:

- mautrix-meta Instagram SQLite database;
- active `data/config.yaml` and `data/registration.yaml` files;
- bridge-local `.env` when present;
- repository documentation/configuration directories needed for reconstruction;
- Matrix/Instagram login JSON state.

Excluded state:

- bridge logs;
- SQLite WAL/SHM files after creating a coherent SQLite backup;
- container images, caches and old ad-hoc archives.

## Consistency boundary

Carnation runs one `matrix-meta-instagram` container. The staging script pauses only that container, copies and hashes the stable config/session state, creates a SQLite online backup, and unpauses it in a `finally` path before Restic uploads anything.

The pause is bounded to 30 seconds. Failure to unpause is fatal and must be treated as an operational incident. The container is never stopped or recreated, and its process identity must remain unchanged.

## Schedule and retention

- timer: `matrix-instagram-restic-backup.timer`;
- schedule: daily at `02:30`, with up to 10 minutes of jitter;
- retention: 7 daily snapshots;
- tags: `carnation`, `matrix-instagram`, `crocus`;
- Restic host: `carnation`.

## Secrets

- shared OAuth remote: `rclone.gdrive_crocus` in encrypted `secrets/common.yaml`;
- repository password: encrypted `services/matrix-instagram/secrets/matrix-instagram.yaml`;
- runtime rclone config and Restic password are installed mode `0600`.

## Offline dry-runs

```bash
hosts/carnation/scripts/setup-backup.sh dry-run
hosts/carnation/scripts/restore-smoke.sh dry-run
```

Neither command opens SSH or decrypts secrets in dry-run mode.

## Runtime boundaries

Setup installs packages and units, enables the timer for future boots and leaves it inactive:

```bash
hosts/carnation/scripts/setup-backup.sh apply carnation
```

The first consistency pause and snapshot remain a separate reviewed operation:

```bash
tailscale ssh root@carnation 'systemctl start matrix-instagram-restic-backup.service'
```

After snapshot verification and isolated restore proof:

```bash
tailscale ssh root@carnation 'systemctl start matrix-instagram-restic-backup.timer'
```

## Isolated restore smoke

```bash
hosts/carnation/scripts/restore-smoke.sh apply carnation
```

The restore stays under `/var/tmp/carnation-restore-smoke.*`. It verifies every manifest hash, SQLite integrity, login JSON, config/registration presence and exclusion rules. It never starts a restored bridge and never writes under `/opt/matrix`.

## Validation evidence

Validated under #632 on 2026-07-24:

- certified snapshot: `96156bbb` (8 files, 842,696 bytes);
- full `restic check --read-data-subset=100%`: no errors;
- isolated restore: all hashes matched, SQLite integrity `ok` with 39 tables, two login/session JSON files valid, and active config/registration present;
- restore validation uses SQLite immutable mode and leaves no WAL/SHM artifacts;
- temporary restore cleanup passed;
- container retained PID `1596` and listener `29320`;
- observed consistency pause: 0.143s;
- timer enabled and active, next run `2026-07-25 02:30:53 UTC`.

## Production restore

Production restore remains a separate maintenance operation:

1. select and verify the exact snapshot;
2. restore into an isolated directory;
3. validate hashes and SQLite integrity;
4. stop the bridge container;
5. preserve current state for rollback;
6. restore files with the recorded UID/GID/mode metadata;
7. start the bridge;
8. verify the listener and bridge health without generating test traffic.
