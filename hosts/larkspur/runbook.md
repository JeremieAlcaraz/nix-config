# Runbook — Larkspur

Larkspur is Crocus LXC 118 and owns the production Matrix core workload under `services/matrix-core/`.

## Read-only check

```bash
just host-check larkspur
```

The check confirms the Proxmox container boundary only. Runtime configuration remains external.

## Operations and recovery

No repository apply entrypoint is declared. Preserve data and credentials by default. Reconstruction or service mutation requires a separate reviewed plan, followed by read-only Matrix health verification.

## Proxmox lifecycle policy

Larkspur uses `onboot: true` and `protection: true` because it hosts the Matrix core required by Bellflower, Fuchsia and Carnation. The dependent bridge CTs may boot in any Proxmox order and must retry until this core is healthy. Lifecycle convergence changes no service or container process.
