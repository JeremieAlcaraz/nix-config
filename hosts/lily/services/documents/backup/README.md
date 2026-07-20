# documents backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:documents`
- Timer: `documents-restic-backup.timer`
- Schedule: 04:00 UTC + up to 5m jitter
- Runtime source: `/opt/daisy-apps/documents/generated`
- Latest verified snapshot recorded during promotion: `de98383e`
- Snapshot hostname: `lily`

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check lily`. This repository-only promotion does not execute a backup or restore.
