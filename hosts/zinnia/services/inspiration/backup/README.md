# inspiration backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:inspiration`
- Timer: `inspiration-restic-backup.timer`
- Schedule: 02:50 UTC + up to 5m jitter
- Original restore reference: snapshot `e99e4ced` from `2026-07-05T00:52:51Z`
- Runtime source: `/opt/daisy-apps/inspiration`
- Latest verified snapshot recorded during promotion: `26657c75`
- Snapshot hostname: `zinnia`

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check zinnia`. This repository-only promotion does not execute a backup or restore.
