# documents backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:documents`
- Timer: `documents-restic-backup.timer`
- Schedule: 04:00 UTC + up to 5m jitter
- Runtime source: `/opt/daisy-apps/documents/generated`
- Latest verified snapshot recorded during promotion: `de98383e`
- Snapshot hostname: `lily`

- Machine-readable convergence: `config.yaml`

On a fresh CT, provide `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` to `just host-apply lily apply`. Existing password and rclone state are preserved by default; the apply path installs Restic, converges the pinned rclone configuration from SOPS, and enables the declared timer.

Read-only snapshot listing and isolated extraction:

```bash
ssh root@lily 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --no-lock --repo rclone:gdrive_capsule:documents --host lily'
ssh root@lily 'rm -rf /tmp/documents-restore && mkdir -p /tmp/documents-restore && RESTIC_PASSWORD_FILE=/root/.config/restic/password restic restore latest --repo rclone:gdrive_capsule:documents --host lily --target /tmp/documents-restore'
# Validate /tmp/documents-restore/opt/daisy-apps/documents/generated before any production copy.
```

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check lily`. This repository-only promotion does not execute a backup or restore.
