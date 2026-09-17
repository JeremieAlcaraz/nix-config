# Runbook — Larkspur

Larkspur is Crocus LXC 118 and owns the production Matrix core workload under `services/matrix-core/`.

## Read-only check

```bash
just host-check larkspur
```

The check confirms the Proxmox container boundary only. Runtime configuration remains external.

## Encrypted backup

The declared contract lives in `services/matrix-core/backup/` and targets:

```text
rclone:gdrive_crocus:larkspur-matrix-core
```

Offline plans:

```bash
just larkspur-backup-setup
just larkspur-backup-restore-smoke
```

The staging operation pauses only `matrix-core-tuwunel`, unpauses it before upload and copies the RocksDB/media tree, appservice registrations, env/admin session and TLS material. Generated Element Web configuration is recreated from the protected `.env` and is not durable backup input. Setup, first pause/snapshot, isolated restore and timer activation remain separate approval boundaries.

## Operations and recovery

No full application apply entrypoint is declared. Preserve data and credentials by default. Backup setup is separate from application deployment and never recreates containers. Reconstruction or service mutation requires a separate reviewed plan: restore the verified `larkspur-matrix-core` snapshot (which preserves the server signing identity), then verify Matrix health read-only. Never run two live homeservers from the same restored identity simultaneously.

## Proxmox lifecycle policy

Larkspur uses `onboot: true` and `protection: true` because it hosts the Matrix core required by Bellflower, Fuchsia and Carnation. The dependent bridge CTs may boot in any Proxmox order and must retry until this core is healthy. Lifecycle convergence changes no service or container process.
