# memos backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:memos`
- Timer: `memos-restic-backup.timer`
- Schedule: 02:00 UTC + up to 5m jitter
- Original restore reference: snapshot `e4566f3f` from `2026-07-05T00:04:17Z`
- Runtime source: `/opt/daisy-apps/memos/data`
- Latest verified snapshot recorded during promotion: `26314197`
- Snapshot hostname: `violet`

- Machine-readable convergence: `config.yaml`

On a fresh CT, provide `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` to `just host-apply violet apply`. Existing password and rclone state are preserved by default; the apply path installs Restic, converges the pinned rclone configuration from SOPS, and enables the declared timer.

Read-only snapshot listing and isolated extraction:

```bash
ssh root@violet 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --no-lock --repo rclone:gdrive_capsule:memos --host violet'
ssh root@violet 'rm -rf /tmp/memos-restore && mkdir -p /tmp/memos-restore && RESTIC_PASSWORD_FILE=/root/.config/restic/password restic restore latest --repo rclone:gdrive_capsule:memos --host violet --target /tmp/memos-restore'
# Validate /tmp/memos-restore/opt/daisy-apps/memos/data before any production copy.
```

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check violet`. This repository-only promotion does not execute a backup or restore.
