# inspiration backup and restore

- Strategy: Restic via `rclone:gdrive_capsule:inspiration`
- Timer: `inspiration-restic-backup.timer`
- Schedule: 02:50 UTC + up to 5m jitter
- Original restore reference: snapshot `e99e4ced` from `2026-07-05T00:52:51Z`
- Runtime source: `/opt/daisy-apps/inspiration`
- Latest verified snapshot recorded during promotion: `26657c75`
- Snapshot hostname: `zinnia`

- Machine-readable convergence: `config.yaml`

On a fresh CT, provide `HOST_RESTIC_PASSWORD_FILE=/secure/restic-password` to `just host-apply zinnia apply`. Existing password and rclone state are preserved by default; the apply path installs Restic, converges the pinned rclone configuration from SOPS, and enables the declared timer.

Read-only snapshot listing and isolated extraction:

```bash
ssh root@zinnia 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --no-lock --repo rclone:gdrive_capsule:inspiration --host zinnia'
ssh root@zinnia 'rm -rf /tmp/inspiration-restore && mkdir -p /tmp/inspiration-restore && RESTIC_PASSWORD_FILE=/root/.config/restic/password restic restore latest --repo rclone:gdrive_capsule:inspiration --host zinnia --target /tmp/inspiration-restore'
# Validate /tmp/inspiration-restore/opt/daisy-apps/inspiration before any production copy.
```

Before any restore, stop the affected workload explicitly, restore into a temporary path when possible, validate ownership and application integrity, then run `just host-check zinnia`. This repository-only promotion does not execute a backup or restore.
