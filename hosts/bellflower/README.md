# bellflower

CT 116 on `crocus`: Matrix Google Messages bridge. Former hostname: `tmp-gmessages-bridge`.

## Runtime state

Bellflower runs Tuwunel v1.8.0 and `mautrix-gmessages` through nerdctl, with persistent state under `/opt/matrix`. The critical RocksDB, SQLite, appservice, registration, login and TLS paths are declared in `inventory.yaml`.

## Backup

The active repository is `rclone:gdrive_crocus:bellflower-matrix-gmessages`, with 7 daily recovery points. The corrected snapshot `ca6ded5a` passed a full Restic check and isolated RocksDB/SQLite/config/session restore; idempotency snapshot `830dd290` completed with a 0.299-second pause. The daily timer is active and `backup.configured` is now truthfully `true` under #630.
