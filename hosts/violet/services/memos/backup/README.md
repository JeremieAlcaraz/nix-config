# memos backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:memos`
- Timer: `memos-restic-backup.timer`
- Schedule: 02:00 UTC + up to 5m jitter
- Original restore reference: snapshot `e4566f3f` from `2026-07-05T00:04:17Z`
- Runtime source: `/opt/daisy-apps/memos/data`
- Latest verified snapshot recorded during promotion: `26314197`
- Snapshot hostname: `violet`

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check violet`. This repository-only promotion does not execute a backup or restore.
