# Clover CLIProxyAPI backup and restore

Issue: `#629`

## Contract

Clover stages its sensitive CLIProxyAPI configuration and provider authentication state, then sends the staging tree encrypted by Restic to:

```text
rclone:gdrive_crocus:clover-cliproxyapi
```

Live sources:

```text
/etc/cliproxyapi/config.yaml
/var/lib/cliproxyapi/auth/
```

`auth/logs/` is explicitly excluded. The executable, ordinary logs, packages and Tailscale Serve state are reconstructed from declarations rather than backed up.

`prepare-backup-source.py` copies only regular files, refuses symlinks and special files, retries if a source changes during copying, validates every JSON auth file and writes a checksum manifest. It never prints file names, configuration values or auth contents.

Staging path:

```text
/var/lib/clover-backup/cliproxyapi
```

## Schedule and retention

- timer: `cliproxyapi-restic-backup.timer`;
- schedule: daily at `01:30`, with up to 10 minutes of jitter;
- retention: 7 daily snapshots;
- tags: `clover`, `cliproxyapi`, `crocus`;
- Restic host: `clover`.

## Secrets

- shared OAuth remote: `rclone.gdrive_crocus` in encrypted `secrets/common.yaml`;
- repository password: encrypted `services/cliproxyapi/secrets/cliproxyapi.yaml`;
- runtime rclone config: `/root/.config/rclone/rclone.conf`, mode `0600`;
- runtime Restic password: `/root/.config/restic/clover-cliproxyapi-password`, mode `0600`.

`setup-backup.sh apply` decrypts only into a private temporary directory, installs runtime files atomically and removes plaintext staging automatically.

## Offline dry-runs

```bash
hosts/clover/scripts/setup-backup.sh dry-run
hosts/clover/scripts/restore-smoke.sh dry-run
```

Neither command opens SSH or decrypts secrets in dry-run mode.

## Runtime setup boundary

```bash
hosts/clover/scripts/setup-backup.sh apply clover
```

Setup installs packages and units, enables the timer for future boots and deliberately leaves it inactive. It does not restart CLIProxyAPI or start a backup.

## First snapshot and schedule activation

The first snapshot is a separate reviewed operation:

```bash
tailscale ssh root@clover 'systemctl start cliproxyapi-restic-backup.service'
```

After snapshot verification and an isolated restore proof:

```bash
tailscale ssh root@clover 'systemctl start cliproxyapi-restic-backup.timer'
```

## Isolated restore smoke

```bash
hosts/clover/scripts/restore-smoke.sh apply clover
```

The script restores into `/var/tmp/clover-restore-smoke.*`, verifies every manifest hash, validates JSON auth state and config structure, confirms logs were excluded, then removes the temporary tree. It never writes under `/etc/cliproxyapi` or `/var/lib/cliproxyapi/auth` and never restarts the service.

## Validation evidence

Validated under #629 on 2026-07-23:

- first snapshot: `50b37b61`;
- second idempotency snapshot: `cb8ee13a`;
- full `restic check --read-data-subset=100%`: no errors;
- isolated restore: every manifest hash matched, config structure present and auth JSON valid;
- logs excluded and no temporary restore directory remained;
- production CLIProxyAPI PID remained `2998` throughout setup, backup and restore;
- second setup preserved both credentials and the active timer state;
- timer enabled and active, next run scheduled for 2026-07-24 around 01:30 UTC plus jitter.

## Production restore

A production restore remains manual and requires a separate maintenance decision:

1. select and verify the exact snapshot;
2. restore into an isolated directory;
3. validate manifest hashes and JSON auth files;
4. preserve current config/auth for rollback;
5. stop `cliproxyapi-codex.service`;
6. atomically restore config and auth with their original restrictive permissions;
7. start the service and run `just clover-check`.

Never perform these replacement steps during the restore smoke test.
