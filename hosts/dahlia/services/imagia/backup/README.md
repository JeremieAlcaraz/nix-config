# imagia backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:imagia`
- Timer: `imagia-restic-backup.timer`
- Schedule: 03:05 UTC + up to 5m jitter
- Original restore reference: snapshot `9bfb269d` from `2026-07-05T01:09:34Z`
- Runtime source: `/opt/daisy-apps/imagia/.local`
- Latest verified snapshot recorded during promotion: `f60cdcbc`
- Snapshot hostname: `dahlia`

- Machine-readable convergence: `config.yaml`

On a fresh CT, provide `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` to `just host-apply dahlia apply`. Existing password and rclone state are preserved by default; the apply path installs Restic, converges the pinned rclone configuration from SOPS, and enables the declared timer.

Read-only snapshot listing and isolated extraction:

```bash
ssh root@dahlia 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --no-lock --repo rclone:gdrive_capsule:imagia --host dahlia'
ssh root@dahlia 'rm -rf /tmp/imagia-restore && mkdir -p /tmp/imagia-restore && RESTIC_PASSWORD_FILE=/root/.config/restic/password restic restore latest --repo rclone:gdrive_capsule:imagia --host dahlia --target /tmp/imagia-restore'
# Validate /tmp/imagia-restore/opt/daisy-apps/imagia/.local before any production copy.
```

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check dahlia`. This repository-only promotion does not execute a backup or restore.
