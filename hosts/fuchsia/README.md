# fuchsia

CT 117 on `crocus`: Matrix Meta bridge. Former hostname: `tmp-meta-bridge`.

## Runtime state

Fuchsia runs `mautrix-meta` and `matrix-meta-audit-proxy` through nerdctl, with persistent state under `/opt/matrix`. The bridge talks to the shared Matrix core on [Larkspur](../larkspur/README.md) through the local audit proxy (`127.0.0.1:18008` → `larkspur:8008`); its homeserver domain is `host.tailnet.example`.

A local `matrix-tuwunel` container (server name `poc.local`, `127.0.0.1:8008`) still runs and is still included in the backup, but the bridge does not use it (observed read-only on 2026-11-13). Treat it as a residual proof of concept; removing it or changing the backup sources requires a separate reviewed decision. The critical paths are declared in `inventory.yaml`.

## Backup

The declared repository is `rclone:gdrive_crocus:fuchsia-matrix-meta` under the canonical Google Drive Backups folder, with 7 daily recovery points. Staging pauses only the Meta bridge and Tuwunel containers for a bounded copy, then unpauses them before upload. The inventory declares `backup.configured: true`; the [backup runbook](services/matrix-meta/backup/README.md) records a snapshot, full check and isolated restore validated under #631 on 2026-07-24. That historical evidence does not establish the current freshness of the backup.
