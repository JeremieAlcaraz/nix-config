# carnation

CT 119 on `crocus`: Matrix Instagram bridge. Former hostname: `tmp-instagram-bridge`.

## Runtime state

Carnation runs `mautrix-meta` v26.06 in Instagram mode through nerdctl. Its SQLite/config/registration tree and separate login session state live under `/opt/matrix` and are declared in `inventory.yaml`.

## Backup

The target repository is `rclone:gdrive_crocus:carnation-matrix-instagram` under the canonical Google Drive Backups folder, with 7 daily recovery points. Staging pauses only the bridge container for a bounded copy and unpauses it before upload. `backup.configured` remains `false` until a real snapshot, full check, isolated restore and active timer are proved under #632.
