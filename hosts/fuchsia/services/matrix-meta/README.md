# Matrix Meta bridge

Fuchsia is the production Matrix Meta bridge host. `mautrix-meta` runs through nerdctl and reaches the Larkspur Matrix core via `matrix-meta-audit-proxy`; the local Tuwunel container is a residual `poc.local` proof of concept. Runtime deployment remains external to Git, while the persistent-state inventory and encrypted restore contract are declared here.

See [`backup/README.md`](backup/README.md) for the bounded consistency pause, canonical Google Drive Restic repository and isolated restore checks.
