# Runbook — Carnation

Carnation is Crocus LXC 119 and owns the production Matrix Instagram bridge under `services/matrix-instagram/`.

## Read-only check

```bash
just host-check carnation
```

The check confirms the Proxmox container boundary only. Runtime configuration remains external.

## Operations and recovery

Any service change requires a separate reviewed procedure because this repository does not declare an apply entrypoint. Preserve the host-local runtime and credentials by default. If reconstruction is approved, recreate from Seedling, restore the external bridge configuration, then verify Matrix connectivity read-only.
