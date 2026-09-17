# bellflower

CT 116 on `crocus`: Matrix Google Messages bridge. Former hostname: `tmp-gmessages-bridge`.

## Runtime state

Bellflower runs `mautrix-gmessages` v26.05 through nerdctl against the shared Matrix core on Larkspur. Its durable SQLite, appservice registration and login paths under `/opt/matrix` are declared in `inventory.yaml`; Bellflower no longer owns homeserver RocksDB/media or TLS proxy state.

The reviewed runtime source is the `matrix` repository at commit `9272d6da5d69d180f30f0986ca482339d3c7ec7d`. Fleet certification binds that commit plus SHA-256 checks for its container-runtime setup and isolated synthetic-stack scripts. Restored production sessions are validated offline and are never started during certification; runtime liveness is proved with separate synthetic state under `/opt/matrix-cert`.

## Backup

The active repository is `rclone:gdrive_crocus:bellflower-matrix-gmessages`, with 7 daily recovery points. After the shared-core cutover, bridge-only snapshot `2d4f04b9` completed successfully and passed an isolated hash/SQLite/config/session restore under #784. The daily timer is active and monitored by Crocus.
