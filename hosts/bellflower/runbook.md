# Runbook — Bellflower

Bellflower is Crocus LXC 116 and owns the Matrix Google Messages bridge declared under `services/matrix-gmessages/`.

## Read-only check

```bash
just host-check bellflower
```

The runtime is externally managed. Bellflower now runs the `mautrix-gmessages` bridge on `29336` against the shared Matrix core on Larkspur; it no longer owns a local Tuwunel homeserver.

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

The staging operation pauses only `matrix-gmessages` for a bounded copy, unpauses it before upload, creates a coherent SQLite copy and excludes the Larkspur-owned homeserver, stateless transport proxies, logs and WAL/SHM files. `backup.configured` is `true` after corrected snapshot `ca6ded5a`, full repository check, isolated restore, idempotency snapshot `830dd290` and timer activation. Observed pauses remained below half a second.

## Operations and recovery

Do not infer runtime values from production container inspection or expose container environment values. The reviewed runtime implementation is pinned by fleet policy to Matrix commit `9272d6da5d69d180f30f0986ca482339d3c7ec7d`; its `bridges/gmessages/ct/apply-to-ct.sh` installs the runtime and syncs versioned files while preserving generated data. Recreate the CT from Seedling only under an explicitly approved reconstruction, restore and validate the verified `bellflower-matrix-gmessages` snapshot in isolation, then apply the pinned runtime and verify listeners without exposing credentials.

Fleet certification never starts restored Google Messages sessions. It validates production data offline, then proves runtime liveness with a separate synthetic stack under `/opt/matrix-cert`. A production restore remains a maintenance operation requiring a service outage and rollback copy. Backup setup is separate from application deployment and never recreates containers.

## Proxmox lifecycle policy

Bellflower uses `onboot: true` and `protection: true`. Its bridge containers depend on network/Tailscale availability and the Matrix core hosted by Larkspur. Proxmox does not encode that service ordering here, so the bridge runtime must retry until Matrix is reachable. Lifecycle convergence changes only the two Proxmox flags and never restarts the CT or containers.
