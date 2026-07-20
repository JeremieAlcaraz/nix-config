# oss backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:oss`
- Timer: `oss-restic-backup.timer`
- Schedule: 03:40 UTC + up to 5m jitter
- Original restore reference: snapshot `b5518d8c` from `2026-07-06T09:55:00Z`
- Runtime source: `/opt/daisy-apps/oss/data`
- Latest verified snapshot recorded during promotion: `91d98b7e`
- Snapshot hostname: `cosmos`

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check cosmos`. This repository-only promotion does not execute a backup or restore.
