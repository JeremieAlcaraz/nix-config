# Runbook — Larkspur

Larkspur is Crocus LXC 115 and owns the production Matrix core workload under `services/matrix-core/`.

## Read-only check

```bash
just host-check larkspur
```

The check confirms the Proxmox container boundary only. Runtime configuration remains external.

## Operations and recovery

No repository apply entrypoint is declared. Preserve data and credentials by default. Reconstruction or service mutation requires a separate reviewed plan, followed by read-only Matrix health verification.
