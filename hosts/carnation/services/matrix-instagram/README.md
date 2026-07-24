# Matrix Instagram bridge

Carnation is the production Matrix Instagram bridge. `mautrix-meta` runs in Instagram mode through nerdctl. Runtime deployment remains external to Git, while the host inventory and runbook define placement, access and recovery boundaries.

See [`backup/README.md`](backup/README.md) for the bounded consistency pause, canonical Google Drive Restic repository and isolated restore checks.
