# imagia backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:imagia`
- Timer: `imagia-restic-backup.timer`
- Schedule: 03:05 UTC + up to 5m jitter
- Original restore reference: snapshot `9bfb269d` from `2026-07-05T01:09:34Z`
- Runtime source: `/opt/daisy-apps/imagia/.local`
- Latest verified snapshot recorded during promotion: `f60cdcbc`
- Snapshot hostname: `dahlia`

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check dahlia`. This repository-only promotion does not execute a backup or restore.
