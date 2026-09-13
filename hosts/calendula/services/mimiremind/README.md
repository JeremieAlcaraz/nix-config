# MimiRemind

MimiRemind personal reminder service listening on port `8787`, with application state under `/opt/reminderd`. The runtime and historical paths retain the `reminderd` name during the progressive migration. `release.json` pins the canonical source commit, Go toolchain and reproducible Linux binary checksum. The systemd declaration, safe environment example and encrypted backup contract are owned by this workload. Deployment remains driven by the host scripts and runbook.

Its stable client identity is `https://host.tailnet.example`; Tailscale terminates HTTPS and proxies to the loopback backend. The direct `http://host.tailnet.example:8787` endpoint remains a temporary fallback. Publication, consumer cutover and application deployment are separate approval boundaries documented in [`../../runbook.md`](../../runbook.md).

The backup implementation is documented in [`backup/README.md`](backup/README.md). It creates a coherent SQLite copy and sends it through Restic to `rclone:gdrive_crocus:calendula-reminderd`.
