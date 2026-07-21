# brand backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:brand`
- Timer: `brand-restic-backup.timer`
- Schedule: 03:15 UTC + up to 5m jitter
- Original restore reference: snapshot `aa12edfe` from `2026-07-06T09:53:57Z`
- Runtime source: `/opt/daisy-apps/brand`
- Latest verified snapshot recorded during promotion: `10460620`
- Snapshot hostname: `peony`

- Machine-readable convergence: `config.yaml`

On a fresh CT, provide `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` to `just host-apply peony apply`. Existing password and rclone state are preserved by default; the apply path installs Restic, converges the pinned rclone configuration from SOPS, and enables the declared timer.

Read-only snapshot listing and isolated extraction:

```bash
ssh root@peony 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --no-lock --repo rclone:gdrive_capsule:brand --host peony'
ssh root@peony 'rm -rf /tmp/brand-restore && mkdir -p /tmp/brand-restore && RESTIC_PASSWORD_FILE=/root/.config/restic/password restic restore latest --repo rclone:gdrive_capsule:brand --host peony --target /tmp/brand-restore'
# Validate /tmp/brand-restore/opt/daisy-apps/brand before any production copy.
```

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check peony`. This repository-only promotion does not execute a backup or restore.
