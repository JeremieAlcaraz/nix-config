# Matrix Meta bridge

Fuchsia is the production Matrix Meta bridge host. Tuwunel and `mautrix-meta` run through nerdctl. Runtime deployment remains external to Git, while the persistent-state inventory and encrypted restore contract are declared here.

See [`backup/README.md`](backup/README.md) for the bounded consistency pause, canonical Google Drive Restic repository and isolated restore checks.
