# Runbook — Carnation

Carnation is Crocus LXC 119 and owns the production Matrix Instagram bridge under `services/matrix-instagram/`.

## Read-only check

```bash
just host-check carnation
```

The check confirms the Proxmox container boundary only. Runtime configuration remains external.

## Encrypted backup

The declared contract lives in `services/matrix-instagram/backup/` and targets:

```text
rclone:gdrive_crocus:carnation-matrix-instagram
```

Offline plans:

```bash
just carnation-backup-setup
just carnation-backup-restore-smoke
```

The staging operation pauses only `matrix-meta-instagram`, unpauses it before upload, creates a coherent SQLite copy and excludes logs/WAL/SHM files. Setup, first pause/snapshot, isolated restore and timer activation remain separate approval boundaries.

## Operations and recovery

No full application apply entrypoint is declared. Preserve the host-local runtime and credentials by default. Backup setup is separate from application deployment and never recreates the bridge container. If reconstruction is approved, recreate from Seedling, restore the verified `carnation-matrix-instagram` snapshot, then verify Matrix connectivity read-only.

## Proxmox lifecycle policy

Carnation uses `onboot: true` and `protection: true`. The Instagram bridge may start before Tailscale, external providers or Larkspur's Matrix core; its container runtime must retry dependencies. Applying lifecycle flags never restarts CT 119 or its workload.
