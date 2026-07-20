# brand backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:brand`
- Timer: `brand-restic-backup.timer`
- Schedule: 03:15 UTC + up to 5m jitter
- Original restore reference: snapshot `aa12edfe` from `2026-07-06T09:53:57Z`
- Runtime source: `/opt/daisy-apps/brand`
- Latest verified snapshot recorded during promotion: `10460620`
- Snapshot hostname: `peony`

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check peony`. This repository-only promotion does not execute a backup or restore.
