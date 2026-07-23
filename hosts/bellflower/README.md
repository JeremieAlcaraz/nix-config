# bellflower

CT 116 on `crocus`: Matrix Google Messages bridge. Former hostname: `tmp-gmessages-bridge`.

## Runtime state

Bellflower runs Tuwunel v1.8.0 and `mautrix-gmessages` through nerdctl, with persistent state under `/opt/matrix`. The critical RocksDB, SQLite, appservice, registration, login and TLS paths are declared in `inventory.yaml`.

## Backup

The target repository is `rclone:gdrive_crocus:bellflower-matrix-gmessages`, with 7 daily snapshots. Because the current Tuwunel container has no online backup path configured, the backup pauses only the bridge and homeserver containers for a bounded staging copy, then unpauses them before upload. `backup.configured` remains `false` until a real snapshot, full Restic check, isolated restore and active timer are proved under #630.
