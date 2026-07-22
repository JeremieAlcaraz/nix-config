# Runbook — Bellflower

Bellflower is Crocus LXC 116 and owns the Matrix Google Messages bridge declared under `services/matrix-gmessages/`.

## Read-only check

```bash
just host-check bellflower
```

The generic host check queries Proxmox only. The runtime is externally managed; it historically includes Tuwunel, `mautrix-gmessages`, and listeners `127.0.0.1:8008`, `29336`, `8443`, `8444`, and `8448`.

## Operations and recovery

Do not infer an apply procedure from this repository. Review the external runtime and host secrets before any service intervention. Recreate the CT from Seedling only under an explicitly approved reconstruction, then restore the external configuration and verify the listeners without exposing credentials.

## Proxmox lifecycle policy

Bellflower uses `onboot: true` and `protection: true`. Its bridge containers depend on network/Tailscale availability and the Matrix core hosted by Larkspur. Proxmox does not encode that service ordering here, so the bridge runtime must retry until Matrix is reachable. Lifecycle convergence changes only the two Proxmox flags and never restarts the CT or containers.
