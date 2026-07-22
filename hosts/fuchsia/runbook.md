# Runbook — Fuchsia

Fuchsia is Crocus LXC 117 and owns the production Matrix Meta bridge under `services/matrix-meta/`.

## Read-only check

```bash
just host-check fuchsia
```

The check confirms the Proxmox container boundary only. Runtime configuration remains external.

## Operations and recovery

No repository apply entrypoint is declared. Preserve host-local state and credentials. Any reconstruction or service change requires an explicit reviewed operation; after recovery, verify Matrix connectivity without printing secrets.

## Proxmox lifecycle policy

Fuchsia uses `onboot: true` and `protection: true`. Its Meta bridge runtime depends on network/Tailscale and Matrix availability, so it must retry when Larkspur is not ready yet. The lifecycle helper changes only Proxmox flags and never restarts CT 117 or its containers.
