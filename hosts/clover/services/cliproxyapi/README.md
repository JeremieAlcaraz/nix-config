# CLIProxyAPI

Clover runs CLIProxyAPI as a native systemd service. This directory owns the service unit, secret-free configuration example, encrypted backup contract and workload-scoped Restic secret. Durable provider credentials remain runtime-only and are captured only inside encrypted Restic snapshots.

See [`backup/README.md`](backup/README.md) for the backup and isolated restore contract.
