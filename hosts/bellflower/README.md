# bellflower

CT 116 on `crocus`: Matrix Google Messages bridge. Former hostname: `tmp-gmessages-bridge`.

## Runtime state

Bellflower runs `mautrix-gmessages` v26.05 through nerdctl against the shared Matrix core on Larkspur. Its durable SQLite, appservice registration and login paths under `/opt/matrix` are declared in `inventory.yaml`; Bellflower no longer owns homeserver RocksDB/media or TLS proxy state.

The reviewed runtime source is the `matrix` repository at commit `9272d6da5d69d180f30f0986ca482339d3c7ec7d`. Fleet certification binds that commit plus SHA-256 checks for its container-runtime setup and isolated synthetic-stack scripts. Restored production sessions are validated offline and are never started during certification; runtime liveness is proved with separate synthetic state under `/opt/matrix-cert`.

## Backup

The active repository is `rclone:gdrive_crocus:bellflower-matrix-gmessages`, with 7 daily recovery points. The corrected snapshot `ca6ded5a` passed a full Restic check and isolated RocksDB/SQLite/config/session restore; idempotency snapshot `830dd290` completed with a 0.299-second pause. The daily timer is active and `backup.configured` is now truthfully `true` under #630.
