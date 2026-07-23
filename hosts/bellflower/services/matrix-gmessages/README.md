# Matrix Google Messages bridge

Bellflower runs Tuwunel and `mautrix-gmessages` through nerdctl. Observed listeners are `127.0.0.1:8008`, `29336`, `8443`, `8444` and `8448`. Runtime deployment remains external to Git, while the persistent-state inventory and encrypted restore contract are declared here.

See [`backup/README.md`](backup/README.md) for the bounded consistency pause, encrypted Restic repository and isolated restore checks.
