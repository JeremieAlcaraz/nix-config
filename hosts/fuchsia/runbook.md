# Runbook — Fuchsia

Fuchsia is Crocus LXC 117 and owns the production Matrix Meta bridge under `services/matrix-meta/`. The bridge depends on the Larkspur Matrix core through `matrix-meta-audit-proxy`; the local `matrix-tuwunel` (`poc.local`) is a residual proof of concept not used by the bridge (see [README](README.md)).

## Read-only check

```bash
just host-check fuchsia
```

The check confirms the Proxmox container boundary only. Runtime configuration remains external.

## Encrypted backup

The declared contract lives in `services/matrix-meta/backup/` and targets:

```text
rclone:gdrive_crocus:fuchsia-matrix-meta
```

Offline plans:

```bash
just fuchsia-backup-setup
just fuchsia-backup-restore-smoke
```

The staging operation pauses only `matrix-meta` and `matrix-tuwunel`, unpauses both before upload, creates a coherent SQLite copy and excludes logs/WAL/SHM files. Setup, first pause/snapshot, isolated restore and timer activation remain separate approval boundaries.

## Operations and recovery

No full application apply entrypoint is declared. Preserve host-local state and credentials. Backup setup is separate from application deployment and never recreates containers. Any reconstruction or service change requires an explicit reviewed operation; after recovery, restore the verified `fuchsia-matrix-meta` snapshot and verify Matrix connectivity without printing secrets.

## Proxmox lifecycle policy

Fuchsia uses `onboot: true` and `protection: true`. Its Meta bridge runtime depends on network/Tailscale and Matrix availability, so it must retry when Larkspur is not ready yet. The lifecycle helper changes only Proxmox flags and never restarts CT 117 or its containers.
