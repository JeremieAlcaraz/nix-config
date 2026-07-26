# bellflower

CT 116 on `crocus`: Matrix Google Messages bridge. Former hostname: `tmp-gmessages-bridge`.

## Runtime state

Bellflower runs Tuwunel v1.8.0 and `mautrix-gmessages` v26.05 through nerdctl, with persistent state under `/opt/matrix`. The critical RocksDB, SQLite, appservice, registration, login and TLS paths are declared in `inventory.yaml`.

The reviewed runtime source is the `matrix` repository at commit `9b6cd34113f170b7ab24484fb1784a29b8a41b94`. Fleet certification binds that commit plus SHA-256 checks for its container-runtime setup and isolated synthetic-stack scripts. Restored production sessions are validated offline and are never started during certification; runtime liveness is proved with separate synthetic state under `/opt/matrix-cert`.

## Backup

The active repository is `rclone:gdrive_crocus:bellflower-matrix-gmessages`, with 7 daily recovery points. The corrected snapshot `ca6ded5a` passed a full Restic check and isolated RocksDB/SQLite/config/session restore; idempotency snapshot `830dd290` completed with a 0.299-second pause. The daily timer is active and `backup.configured` is now truthfully `true` under #630.
