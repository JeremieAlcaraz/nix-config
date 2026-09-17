# Larkspur Matrix core backup and restore

Issue: `#633`

## Contract

Larkspur sends an encrypted staging tree to:

```text
rclone:gdrive_crocus:larkspur-matrix-core
```

Protected state:

- Tuwunel RocksDB database (accounts, rooms, events, device keys, server signing identity) and uploaded media under `data/tuwunel`;
- the three appservice registrations that bind Bellflower, Fuchsia and Carnation to this core;
- the runtime `.env` (server name, registration token, admin credentials);
- the admin API session under `data/admin-session.json`;
- TLS proxy configuration, certificate and private key.

Excluded state:

- container images and their static web assets;
- generated Element Web configuration, which the versioned Matrix runtime deterministically recreates from `.env`;
- caches.

The Tuwunel server signing key lives inside the RocksDB tree, so backing up the database also preserves the federation identity.

## Consistency boundary

Tuwunel v1.8.0 stores everything in RocksDB and the running container has no configured online backup path. The staging script pauses only `matrix-core-tuwunel`, copies and hashes the quiesced database/media tree plus registration/TLS/config state, and unpauses it in a `finally` path before Restic uploads anything. Element Web configuration is deliberately excluded because `ct/run-core-stack.sh` recreates it from the protected `.env`; deployment sync may remove that generated directory while the existing bind-mounted container continues running.

The pause is bounded to 30 seconds. Failure to unpause is fatal and must be treated as an operational incident. The TLS proxy and Element Web containers keep serving during the pause; client requests briefly queue. No container is stopped or recreated, and process identities are preserved.

## Schedule and retention

- timer: `matrix-core-restic-backup.timer`;
- schedule: daily at `02:50`, with up to 10 minutes of jitter;
- retention: 7 daily snapshots;
- tags: `larkspur`, `matrix-core`, `crocus`;
- Restic host: `larkspur`.

The schedule sits after the bridge backups (01:50, 02:10, 02:30) so the shared Drive remote is not contended.

## Secrets

- shared OAuth remote: `rclone.gdrive_crocus` in encrypted `secrets/common.yaml`;
- repository password: encrypted `services/matrix-core/secrets/matrix-core.yaml`;
- runtime rclone config and Restic password are installed mode `0600`.

## Offline dry-runs

```bash
hosts/larkspur/scripts/setup-backup.sh dry-run
hosts/larkspur/scripts/restore-smoke.sh dry-run
```

Neither command opens SSH or decrypts secrets in dry-run mode.

## Runtime boundaries

Setup installs packages and units, enables the timer for future boots and leaves it inactive:

```bash
hosts/larkspur/scripts/setup-backup.sh apply larkspur
```

The first consistency pause and snapshot remain a separate reviewed operation:

```bash
tailscale ssh root@larkspur 'systemctl start matrix-core-restic-backup.service'
```

After snapshot verification and isolated restore proof:

```bash
tailscale ssh root@larkspur 'systemctl start matrix-core-restic-backup.timer'
```

## Isolated restore smoke

```bash
hosts/larkspur/scripts/restore-smoke.sh apply larkspur
```

The restore stays under `/var/tmp/larkspur-restore-smoke.*`. It verifies every manifest hash, RocksDB file shape, media presence, the three appservice registrations, admin session JSON, `.env` and TLS files. It never starts a restored homeserver, never federates and never writes under `/opt/matrix`.

## Validation evidence

Validated under #633 on 2026-07-24:

- certified snapshot: `d1ec3ed5` (1,827 files, 55,386,465 bytes, 53.165 MiB);
- full `restic check --read-data-subset=100%`: no errors;
- isolated restore: all hashes matched, RocksDB shape present, 144 media files restored, three appservice registrations present, admin session/env/TLS/Element files valid under the historical contract;
- temporary restore cleanup passed;
- containers retained PIDs `1283`, `1900`, `1780`; listeners `8008`/`8448` stayed up throughout;
- observed consistency pause: 0.978s;
- no restored homeserver was started and no federation traffic occurred;
- timer enabled and active, next run `2026-07-25 02:51:56 UTC`.

Revalidated under #784 on 2026-09-17 after generated Element config was excluded:

- snapshot `10af45c4` completed successfully with a 1.674-second Tuwunel pause;
- isolated restore matched every manifest hash across 2,289 files and 222.498 MiB;
- RocksDB/media, four appservice registrations, admin session, `.env` and TLS state validated;
- timer and Crocus collector remained active, with `crocus_backup_service_failed=0`.

## Production restore

Production restore remains a separate maintenance operation:

1. select and verify the exact snapshot;
2. restore into an isolated directory;
3. validate hashes and RocksDB shape;
4. stop the bridge containers on Bellflower, Fuchsia and Carnation, then the Larkspur stack;
5. preserve current state for rollback;
6. restore files with the recorded UID/GID/mode metadata;
7. start Tuwunel, then the TLS proxy and Element Web, then the bridges;
8. verify local listeners and federation health read-only without generating test traffic.

Restoring the RocksDB tree restores the same server signing key, so federation identity is preserved. Never run two live homeservers from the same restored identity simultaneously.
