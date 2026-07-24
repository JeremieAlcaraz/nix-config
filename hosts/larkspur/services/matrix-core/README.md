# Matrix core

Larkspur runs the production Matrix core service: Tuwunel v1.8.0, an nginx TLS proxy and Element Web through nerdctl. Runtime deployment remains external to Git, while the persistent-state inventory and encrypted restore contract are declared here.

See [`backup/README.md`](backup/README.md) for the bounded consistency pause, canonical Google Drive Restic repository and isolated restore checks.
