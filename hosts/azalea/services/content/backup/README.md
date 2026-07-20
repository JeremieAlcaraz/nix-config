# content backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:content`
- Timer: `content-restic-backup.timer`
- Schedule: 03:50 UTC + up to 5m jitter
- Runtime source: `/opt/daisy-apps/content/backup-source`
- Latest verified snapshot recorded during promotion: `36dbac5e`
- Snapshot hostname: `azalea`

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check azalea`. This repository-only promotion does not execute a backup or restore.
