# carnation

CT 119 on `crocus`: Matrix Instagram bridge. Former hostname: `tmp-instagram-bridge`.

## Runtime state

Carnation runs `mautrix-meta` v26.06 in Instagram mode through nerdctl. Its SQLite/config/registration tree and separate login session state live under `/opt/matrix` and are declared in `inventory.yaml`.

## Backup

The declared repository is `rclone:gdrive_crocus:carnation-matrix-instagram` under the canonical Google Drive Backups folder, with 7 daily recovery points. Staging pauses only the bridge container for a bounded copy and unpauses it before upload. The inventory declares `backup.configured: true`; the [backup runbook](services/matrix-instagram/backup/README.md) records a snapshot, full check and isolated restore validated under #632 on 2026-07-24. That historical evidence does not establish the current freshness of the backup.
