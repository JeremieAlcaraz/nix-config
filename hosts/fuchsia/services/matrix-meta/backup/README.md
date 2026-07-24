# Fuchsia Matrix Meta backup and restore

Issue: `#631`

## Contract

Fuchsia sends an encrypted staging tree to:

```text
rclone:gdrive_crocus:fuchsia-matrix-meta
```

Protected state:

- Tuwunel RocksDB and media under `/opt/matrix/runtime/tuwunel-data`;
- Tuwunel appservice registrations;
- mautrix-meta SQLite database plus the active `data/config.yaml` and `data/registration.yaml` files;
- Matrix/Meta login JSON state.

Excluded state:

- bridge logs;
- SQLite WAL/SHM files after creating a coherent SQLite backup;
- container images, static web clients, caches and old ad-hoc archives.

## Consistency boundary

The current Tuwunel v1.8.0 runtime uses RocksDB but has no configured online backup path. The staging script therefore pauses only `matrix-meta` and `matrix-tuwunel`, copies and hashes the stable state, creates a SQLite online backup, and unpauses both containers in a `finally` path before Restic uploads anything.

The expected pause is a few seconds and is bounded to 30 seconds. A failure to unpause is fatal and must be treated as an operational incident. No container is stopped or recreated, and process/container identities are preserved.

The official Tuwunel source confirms that its built-in backup engine requires configured `database_backup_path` and `database_backups_to_keep`; the current external container has neither configured. This issue does not recreate that externally managed container merely to add those options.

## Schedule and retention

- timer: `matrix-meta-restic-backup.timer`;
- schedule: daily at `02:10`, with up to 10 minutes of jitter;
- retention: 7 daily snapshots;
- tags: `fuchsia`, `matrix-meta`, `crocus`;
- Restic host: `fuchsia`.

## Secrets

- shared OAuth remote: `rclone.gdrive_crocus` in encrypted `secrets/common.yaml`;
- repository password: encrypted `services/matrix-meta/secrets/matrix-meta.yaml`;
- runtime rclone config and Restic password are installed mode `0600`.

## Offline dry-runs

```bash
hosts/fuchsia/scripts/setup-backup.sh dry-run
hosts/fuchsia/scripts/restore-smoke.sh dry-run
```

Neither command opens SSH or decrypts secrets in dry-run mode.

## Runtime boundaries

Setup installs packages and units, enables the timer for future boots and leaves it inactive:

```bash
hosts/fuchsia/scripts/setup-backup.sh apply fuchsia
```

The first consistency pause and snapshot remain a separate reviewed operation:

```bash
tailscale ssh root@fuchsia 'systemctl start matrix-meta-restic-backup.service'
```

After snapshot verification and isolated restore proof:

```bash
tailscale ssh root@fuchsia 'systemctl start matrix-meta-restic-backup.timer'
```

## Isolated restore smoke

```bash
hosts/fuchsia/scripts/restore-smoke.sh apply fuchsia
```

The restore stays under `/var/tmp/fuchsia-restore-smoke.*`. It verifies every manifest hash, RocksDB file shape, SQLite integrity, login JSON, appservice/config/registration presence and exclusion rules. It never starts a restored homeserver or bridge and never writes under `/opt/matrix`.

## Production restore

## Validation evidence

Validated under #631 on 2026-07-24:

- certified snapshot: `4e669e75` (1,362 files, 22,571,133 bytes);
- full `restic check --read-data-subset=100%`: no errors;
- isolated restore: all hashes matched, RocksDB shape present, SQLite integrity `ok` with 39 tables, three login JSON files valid, and active config/registration present;
- restore validation uses SQLite immutable mode and leaves no WAL/SHM artifacts;
- temporary restore cleanup passed;
- containers retained PIDs `288` and `1102`;
- observed consistency pause: 0.762s;
- timer enabled and active, next run `2026-07-25 02:17:57 UTC`.

The first snapshot attempt failed closed before any pause because Fuchsia has no `/opt/matrix/runtime/tls-proxy` tree. TLS termination is not part of this workload's local persistent state, and the declared source list was corrected before certification.

Production restore remains a separate maintenance operation:

1. select and verify the exact snapshot;
2. restore into an isolated directory;
3. validate hashes, SQLite and RocksDB shape;
4. stop the bridge and homeserver containers;
5. preserve current state for rollback;
6. restore files with the recorded UID/GID/mode metadata;
7. start Tuwunel, then the bridge;
8. verify local listeners and bridge health without generating test traffic.
