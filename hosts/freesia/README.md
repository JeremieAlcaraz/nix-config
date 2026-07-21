# Freesia

First-class inventory owner for the Homarr dashboard, CT125 on Daisy. Homarr remains an explicit Podman exception aligned with its upstream deployment model.

- Inventory: `inventory.yaml`
- Workload: `services/dashboard/`
- Runbook: `runbook.md`

```bash
just host-provision freesia
just host-apply freesia
just host-check freesia
```

Commands default to offline dry-run except the read-only check. Runtime `.env` replacement and any apply require explicit operator input.
