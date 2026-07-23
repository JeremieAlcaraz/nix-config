# Runbook — Bellflower

Bellflower is Crocus LXC 116 and owns the Matrix Google Messages bridge declared under `services/matrix-gmessages/`.

## Read-only check

```bash
just host-check bellflower
```

The generic host check queries Proxmox only. The runtime is externally managed; it historically includes Tuwunel, `mautrix-gmessages`, and listeners `127.0.0.1:8008`, `29336`, `8443`, `8444`, and `8448`.

## Encrypted backup

The declared contract lives in `services/matrix-gmessages/backup/` and targets:

```text
rclone:gdrive_crocus:bellflower-matrix-gmessages
```

Offline plans:

```bash
just bellflower-backup-setup
just bellflower-backup-restore-smoke
```

The staging operation pauses only `matrix-gmessages` and `matrix-tuwunel` for a bounded copy, unpauses both before upload, creates a coherent SQLite copy and excludes logs/WAL/SHM files. `backup.configured` is `true` after corrected snapshot `ca6ded5a`, full repository check, isolated restore, idempotency snapshot `830dd290` and timer activation. Observed pauses remained below half a second.

## Operations and recovery

Do not infer a full application apply procedure from this repository. Review the external runtime and host secrets before service intervention. Recreate the CT from Seedling only under an explicitly approved reconstruction, restore the verified `bellflower-matrix-gmessages` snapshot, then verify the listeners without exposing credentials. Backup setup is separate from application deployment and never recreates containers.

## Proxmox lifecycle policy

Bellflower uses `onboot: true` and `protection: true`. Its bridge containers depend on network/Tailscale availability and the Matrix core hosted by Larkspur. Proxmox does not encode that service ordering here, so the bridge runtime must retry until Matrix is reachable. Lifecycle convergence changes only the two Proxmox flags and never restarts the CT or containers.
