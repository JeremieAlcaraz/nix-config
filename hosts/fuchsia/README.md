# fuchsia

CT 117 on `crocus`: Matrix Meta bridge. Former hostname: `tmp-meta-bridge`.

## Runtime state

Fuchsia runs Tuwunel v1.8.0 and `mautrix-meta` through nerdctl, with persistent state under `/opt/matrix`. The critical RocksDB, SQLite, appservice, registration, login and TLS paths are declared in `inventory.yaml`.

## Backup

The target repository is `rclone:gdrive_crocus:fuchsia-matrix-meta` under the canonical Google Drive Backups folder, with 7 daily recovery points. Staging pauses only the Meta bridge and Tuwunel containers for a bounded copy, then unpauses them before upload. `backup.configured` remains `false` until a real snapshot, full check, isolated restore and active timer are proved under #631.
